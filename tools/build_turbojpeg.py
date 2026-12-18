#!/usr/bin/env python3
"""Build/validate TurboJPEG static independently of KVM_STANDALONE.

Adapted from tranquilit/lazdesk build/build_standalone.py (MIT, commit e1e87da).
No downloads, optional built-in Windows DXGI bridge, no global -static.
"""
from __future__ import annotations

import argparse
import hashlib
import tempfile
import json
import os
from pathlib import Path
import platform
import re
import shlex
import shutil
import subprocess
import struct
import sys
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]

class BuildError(RuntimeError):
    pass

def run(argv: list[str | Path], *, capture: bool = False, cwd: Path | None = None,
        clean_windows_runtime: bool = False) -> str:
    args = [str(a) for a in argv]
    display = subprocess.list2cmdline(args) if os.name == 'nt' else shlex.join(args)
    print('+ ' + display, flush=True)
    env = os.environ.copy()
    env['LC_ALL'] = 'C'
    if clean_windows_runtime:
        # The probe must not accidentally find MinGW DLLs from the developer's
        # PATH.  Otherwise it passes locally but fails after being copied to a
        # machine with only Windows system DLLs installed.
        if os.name != 'nt':
            raise BuildError('The isolated Windows runtime probe requires Windows')
        windows = env.get('SystemRoot') or env.get('WINDIR')
        if not windows:
            raise BuildError('SystemRoot/WINDIR missing: isolated Windows probe unavailable')
        env['PATH'] = os.pathsep.join([str(Path(windows) / 'System32'), windows])
    p = subprocess.run(args, cwd=cwd or ROOT, text=True, errors='replace', env=env,
                       stdout=subprocess.PIPE if capture else None,
                       stderr=subprocess.STDOUT if capture else None)
    if p.returncode:
        raise BuildError(f'Command failed ({p.returncode}): {display}\n{p.stdout or ""}')
    return (p.stdout or '').strip()

def tool(name: str) -> str:
    p = shutil.which(name)
    if not p:
        raise BuildError(f'Tool not found: {name}. Install the build tools, not just the runtimes.')
    return str(Path(p).absolute())

def host_target(arch: str = 'native') -> tuple[str, str]:
    """Select the target, not the Python process bitness.

    Windows permits an explicit x86 build on an x64 host. This does not
    install a cross compiler or make a 64-bit GCC produce 32-bit objects.
    Non-Windows builds remain native to avoid changing their SDK policy.
    """
    if arch not in ('native', 'x86', 'x64'):
        raise BuildError('Unknown architecture: ' + arch)
    system = platform.system()
    machine = platform.machine().lower()
    if system == 'Windows':
        # A 32-bit Python process can run on a 64-bit Windows installation.
        machine = os.environ.get('PROCESSOR_ARCHITEW6432', machine).lower()
    host_cpu = {'amd64':'x86_64', 'x86_64':'x86_64', 'x86':'i386',
                'i386':'i386', 'i486':'i386', 'i586':'i386', 'i686':'i386',
                'arm64':'aarch64', 'aarch64':'aarch64'}.get(machine)
    cpu = {'x86':'i386', 'x64':'x86_64'}.get(arch, host_cpu)
    if system == 'Windows':
        if host_cpu not in ('i386', 'x86_64') or cpu not in ('i386', 'x86_64'):
            raise BuildError('Windows: only --arch x86 and --arch x64 targets are supported.')
        if host_cpu == 'i386' and cpu == 'x86_64':
            raise BuildError('x64 probes require 64-bit Windows; no native test will be skipped.')
        return cpu, 'win32' if cpu == 'i386' else 'win64'
    os_name = {'Linux':'linux', 'Darwin':'darwin'}.get(system)
    if not os_name or host_cpu not in ('x86_64', 'aarch64') or cpu != host_cpu:
        raise BuildError('Linux/macOS: native x86_64/aarch64 builds only. --arch x86 is for Windows.')
    return cpu, os_name


def is_windows(os_name: str) -> bool:
    return os_name in ('win32', 'win64')


def fpc_target_flags(cpu: str, os_name: str) -> list[str]:
    return ['-P' + cpu, '-T' + os_name]


def check_fpc_target(fpc: str, cpu: str, os_name: str) -> None:
    flags = fpc_target_flags(cpu, os_name)
    try:
        fc = run([fpc, *flags, '-iTP'], capture=True).splitlines()[-1].strip()
        fo = run([fpc, *flags, '-iTO'], capture=True).splitlines()[-1].strip()
    except (BuildError, IndexError) as exc:
        raise BuildError(
            f'FPC cannot target {cpu}-{os_name}. --arch does not install compilers. '
            'Install the compiler and units for this target, or select the appropriate fpc.exe '
            'with --fpc. Details: ' + str(exc)) from exc
    if (fc, fo) != (cpu, os_name):
        raise BuildError(f'FPC reports {fc}-{fo}; requested target is {cpu}-{os_name}. '
                         'Select the correct --fpc; the target will not change silently.')


def compiler_prefix(cc: str) -> str:
    # i686-w64-mingw32-gcc.exe -> i686-w64-mingw32- ; gcc.exe -> empty.
    stem = Path(cc).stem
    return stem[:-3] if stem.endswith('gcc') else ''


def select_c_tool(name: str, explicit: str | None, bin_dir: Path | None,
                  cc: str | None = None, *, cpu: str = '') -> str:
    """Prefer the selected SDK over an unrelated Strawberry/MSYS installation."""
    if explicit:
        return tool(explicit)
    directory = bin_dir.resolve() if bin_dir else (Path(cc).parent if cc else None)
    if directory:
        if not directory.is_dir():
            raise BuildError('Toolchain directory not found: ' + str(directory))
        prefix = compiler_prefix(cc) if cc else (
            'i686-w64-mingw32-' if cpu == 'i386' else 'x86_64-w64-mingw32-')
        for candidate in dict.fromkeys([prefix + name, name]):
            for suffix in ('.exe', ''):
                path = directory / (candidate + suffix)
                if path.is_file():
                    return tool(str(path))
        # For an explicit --toolchain-bin, never quietly fall back to PATH.
        if bin_dir:
            raise BuildError(f'{name} not found in {directory}. Select a complete MinGW toolchain.')
    if name == 'gcc' and cpu in ('i386', 'x86_64'):
        prefixed = ('i686' if cpu == 'i386' else 'x86_64') + '-w64-mingw32-gcc'
        if shutil.which(prefixed):
            return tool(prefixed)
    return tool(name)


def check_windows_linker(ld: str, cpu: str) -> None:
    """Check the DEFAULT PE output architecture, not the ld.exe file name.

    MSYS2 MINGW32 commonly ships a prefixed GCC but an unprefixed ld.exe.
    Both are valid when ld defaults to the same target as GCC/FPC.
    """
    output = run([ld, '--verbose'], capture=True)
    match = re.search(r'\bOUTPUT_FORMAT\s*\(\s*"?([a-zA-Z0-9_.+-]+)', output)
    fmt = match.group(1) if match else None
    expected = {'i386': 'pei-i386', 'x86_64': 'pei-x86-64'}[cpu]
    if fmt != expected:
        raise BuildError(
            f'Linker incompatible with {cpu}-Windows: {ld} '
            f'reports {fmt or "an unknown format"}; expected {expected}. '
            'Choose a --toolchain-bin for the correct architecture.')


def windows_linker_flags(cc: str, ld: str) -> list[str]:
    """Tell FPC to run the linker name that ACTUALLY exists in MinGW."""
    prefix = compiler_prefix(cc)
    ld_stem = Path(ld).stem
    if ld_stem == prefix + 'ld':
        chosen_prefix = prefix
    elif ld_stem == 'ld':
        chosen_prefix = ''
    else:
        raise BuildError('Linker name not supported by FPC: ' + ld)
    # -XP without an argument resets a cross prefix from fpc.cfg.
    # -FD points at the selected MinGW directory, not Strawberry/PATH.
    return ['-Xe', '-FD' + str(Path(ld).parent), '-XP' + chosen_prefix]


def option_text(options: list[str]) -> str:
    # Lazarus parses these options, not a POSIX shell. Keep Windows paths
    # containing spaces as a single option. Reject an embedded quote/newline.
    result = []
    for option in options:
        if any(c in option for c in ('"', '\n', '\r')):
            raise BuildError('Option cannot be represented in the Lazarus project: ' + repr(option))
        result.append('"' + option + '"' if any(c.isspace() for c in option) else option)
    return ' '.join(result)


def feature_include(cpu: str, os_name: str, defines: list[str]) -> str:
    cpu_macro = {'i386':'CPU386', 'x86_64':'CPUX86_64', 'aarch64':'CPUAARCH64'}[cpu]
    os_macro = {'linux':'LINUX', 'darwin':'DARWIN', 'win32':'WIN32', 'win64':'WIN64'}[os_name]
    return ('{ Generated for ' + cpu + '-' + os_name + '. Do not copy between architectures. }\n'
            '{$IFNDEF ' + cpu_macro + '}{$FATAL Wrong CPU for TurboJPEG archive}{$ENDIF}\n'
            '{$IFNDEF ' + os_macro + '}{$FATAL Wrong OS for TurboJPEG archive}{$ENDIF}\n' +
            ''.join('{$DEFINE ' + d + '}\n' for d in defines))


def check_pe_target(path: Path, cpu: str) -> None:
    """Check the PE machine without executing a possibly wrong-CPU file."""
    expected = {'i386':0x014c, 'x86_64':0x8664}[cpu]
    with path.open('rb') as f:
        head = f.read(64)
        if len(head) != 64 or head[:2] != b'MZ':
            raise BuildError('Invalid PE executable: ' + str(path))
        offset = struct.unpack_from('<I', head, 60)[0]
        if offset < 64 or offset > path.stat().st_size - 6:
            raise BuildError('PE header out of bounds: ' + str(path))
        f.seek(offset)
        pe = f.read(6)
    if pe[:4] != b'PE\x00\x00':
        raise BuildError('Invalid PE signature: ' + str(path))
    actual = struct.unpack_from('<H', pe, 4)[0]
    if actual != expected:
        raise BuildError(f'{path}: PE machine 0x{actual:04x}, expected {cpu} (0x{expected:04x})')


def check_windows_archive(path: Path, objdump: str, cpu: str) -> None:
    output = run([objdump, '-f', path], capture=True)
    formats = re.findall(r'file format\s+(\S+)', output)
    allowed = {'i386':{'pe-i386', 'pe-bigobj-i386'},
               'x86_64':{'pe-x86-64', 'pe-bigobj-x86-64'}}[cpu]
    if not formats or any(fmt not in allowed for fmt in formats):
        raise BuildError(f'{path}: object formats {sorted(set(formats))}, expected {cpu} Windows. '
                         'Provide or rebuild libturbojpeg.a for the selected target.')


def audit_binary(path: Path, cpu: str, os_name: str, objdump: str | None = None,
                 report: Path | None = None) -> None:
    options: list[str | Path] = []
    if is_windows(os_name):
        check_pe_target(path, cpu)
        if objdump:
            options += ['--objdump', objdump]
    if report:
        options += ['--report', report]
    run([sys.executable, ROOT/'tools/audit_turbojpeg.py', path, *options])

def write(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding='utf-8')

def symbols(nm: str, path: Path) -> str:
    # llvm-nm and GNU nm both support -g; declarations in an import archive
    # are not proof of static implementation. Check actual T/t definitions.
    return run([nm, '-g', path], capture=True)

def assert_archive(path: Path, nm: str, names: list[str]) -> None:
    if not path.is_file():
        raise BuildError(f'Static archive not found: {path}')
    with path.open('rb') as f:
        if f.read(8) != b'!<arch>\n':
            raise BuildError(f'{path}: a complete ar archive (.a) is required, not a DLL/.so or thin archive.')
    table = symbols(nm, path)
    for name in names:
        if not re.search(r'\b[Tt]\s+_?' + re.escape(name) + r'\s*$', table, re.M):
            raise BuildError(f'{path}: missing definition of {name} (wrong SDK or import library).')
    if any(re.search(r'\b_?__imp__?' + re.escape(name) + r'\s*$', table, re.M) for name in names):
        raise BuildError(f'{path}: DLL import archive, not a static implementation.')

def check_c_target(cc: str, cpu: str, os_name: str) -> None:
    triple = run([cc, '-dumpmachine'], capture=True).lower()
    arch_ok = ((cpu == 'i386' and re.match(r'i[3-6]86(?:-|$)', triple) is not None) or
               (cpu == 'x86_64' and triple.startswith(('x86_64-', 'amd64-'))) or
               (cpu == 'aarch64' and triple.startswith(('aarch64-', 'arm64-'))))
    os_ok = (('mingw' in triple or 'windows' in triple) if is_windows(os_name) else
             ('darwin' in triple or 'apple' in triple) if os_name == 'darwin' else
             'linux' in triple)
    if not arch_ok or not os_ok:
        raise BuildError(f'Incompatible C target: {cc} reports {triple}; requested {cpu}-{os_name}. '
                         'Choose --toolchain-bin (or --cc) for this architecture. '
                         'No implicit -m32/-m64 and no forced automatic Strawberry selection.')
    if is_windows(os_name) and 'mingw' not in triple:
        raise BuildError('Static Windows: use MinGW-w64 (matching architecture/CRT), not MSVC/clang-cl.')

def stage_runtime(cc: str, stage: Path, library: str, output_name: str,
                  *, optional: bool = False) -> str | None:
    name = 'lib' + library + '.a'
    path = Path(run([cc, '-print-file-name=' + name], capture=True))
    if not path.is_file():
        if optional:
            return None
        raise BuildError(f'Missing static runtime: {name} ({cc})')
    destination = stage / ('lib' + output_name + '.a')
    shutil.copy2(path, destination)
    return output_name

def merge_crt_archives(ar: str, path: Path, archives: list[Path]) -> None:
    """Merge MinGW support/import libraries into a REAL GNU ar archive.

    FPC's ld invocation includes its generated linkXXXX.res linker script. On
    some native Windows binutils versions, a separate GROUP linker script
    masquerading as libfoo.a triggers the duplicate-script detection bug.
    An ar archive has no scripts and its symbol index handles intra-archive
    references in a single search, including mingwex <-> libgcc <-> msvcrt.

    Import libraries for msvcrt and kernel32 remain imports of system DLLs.
    IMPORTANT: never merge libmingw32.a: it defines _tls_used already owned
    by the FPC RTL (sysinitpas.o).
    """
    if not archives:
        raise BuildError('No CRT archives to merge')
    path.parent.mkdir(parents=True, exist_ok=True)
    entries = []
    for archive in archives:
        if archive.parent.resolve() != path.parent.resolve():
            raise BuildError('CRT archive is outside the staging directory: ' + str(archive))
        if not archive.is_file():
            raise BuildError('Static ar archive missing: ' + str(archive))
        with archive.open('rb') as fp:
            magic = fp.read(8)
        if magic != b'!<arch>\n':
            raise BuildError('Invalid static ar archive: ' + str(archive))
        if not re.fullmatch(r'lib[A-Za-z0-9_+-]+\.a', archive.name):
            raise BuildError('Unsupported library name: ' + archive.name)
        if archive.name in ('libmingw32.a', 'libkvm_mingw32.a'):
            raise BuildError('MinGW startup would conflict with FPC TLS initialization')
        entries.append(archive.name)
    if path.name != 'libkvm_wincrt.a':
        raise BuildError('Unexpected CRT group name')
    path.unlink(missing_ok=True)  # discard stale text GROUP() only after validation
    # Use paths relative to cwd: Windows paths may contain spaces or accents.
    # MRI input is sent on stdin, not interpreted by cmd.exe or bash.
    commands = 'CREATE ' + path.name + '\n' + ''.join('ADDLIB ' + name + '\n' for name in entries) + 'SAVE\nEND\n'
    process = subprocess.run([str(ar), '-M'], input=commands, cwd=path.parent,
                             text=True, errors='replace', capture_output=True)
    if process.returncode != 0 or not path.is_file():
        raise BuildError('Failed to merge MinGW archives using GNU ar -M: ' +
                         (process.stderr or process.stdout or str(process.returncode)))
    with path.open('rb') as fp:
        magic = fp.read(8)
    if magic != b'!<arch>\n':
        raise BuildError('The merged CRT file is not a binary ar archive')
    # Force a current symbol index, checked again when compiling the real FPC
    # test_standalone_link.exe (not just a GCC native probe).
    run([ar, 's', path])
    members = run([ar, 't', path], capture=True)
    if not members.strip():
        raise BuildError('Merged CRT archive is empty')


def check_archive_target(path: Path, cpu: str, os_name: str, objdump: str | None) -> None:
    if is_windows(os_name):
        check_windows_archive(path, objdump, cpu)
    elif os_name == 'darwin':
        expected = 'arm64' if cpu == 'aarch64' else 'x86_64'
        actual = run([tool('lipo'), '-archs', path], capture=True).split()
        if actual != [expected]:
            raise BuildError(f'{path}: expected a single {expected} slice, got {actual}')
    else:
        text = run([objdump, '-f', path], capture=True)
        formats = re.findall(r'file format\s+(\S+)', text)
        expected = {'x86_64': 'elf64-x86-64', 'aarch64': 'elf64-littleaarch64'}[cpu]
        if not formats or any(fmt != expected for fmt in formats):
            raise BuildError(f'{path}: expected {expected}, found {sorted(set(formats))}')


def check_simd(path: Path, nm: str, cpu: str) -> None:
    """Check optimized implementations, not merely the jsimd dispatch stubs."""
    suffix = r'(?:sse2|ssse3|avx2|mmx|sse)' if cpu in ('i386', 'x86_64') else 'neon'
    table = symbols(nm, path)
    if not re.search(r'\b[Tt]\s+_?jsimd_\w+_' + suffix + r'\s*$', table, re.M | re.I):
        raise BuildError(f'{path}: no {cpu} SIMD implementation symbols; rebuild with REQUIRE_SIMD=ON')


def build_portal(cc, ar, stage):
    pkg = tool('pkg-config')
    packages = ['gio-2.0', 'gio-unix-2.0', 'libpipewire-0.3']
    flags = shlex.split(run([pkg, '--cflags', *packages], capture=True))
    libs = shlex.split(run([pkg, '--libs-only-l', *packages], capture=True))
    objects = []
    for source in ('linux/kvm_portal.c', 'session/kvm_session_linux.c'):
        obj = stage/(Path(source).stem + '.o')
        run([cc, '-O2', '-std=c11', '-fPIC', '-pthread', *flags, '-c',
             ROOT/'native'/source, '-o', obj])
        objects.append(obj)
    archive = stage/'libkvm_portal.a'
    archive.unlink(missing_ok=True)
    run([ar, 'rcs', archive, *objects])
    links = []
    for lib in libs + ['-lpthread', '-ldl', '-lc']:
        if not re.fullmatch(r'-l[a-zA-Z0-9._+-]+', lib):
            raise BuildError('Invalid pkg-config library ' + lib)
        links.append('{$LINKLIB ' + lib[2:] + '}')
    return links


def check_dxgi_symbols(table: str) -> None:
    # MinGW decorates C++ symbols with an additional underscore on i386.
    # Reject throwing allocation, RTTI, unwinding and other C++ runtime imports
    # before FPC attempts to read exception/weak-alias COFF objects.
    for line in table.splitlines():
        fields = line.split()
        if len(fields) < 2 or fields[-2] not in ('U', 'w', 'v'):
            continue
        name = fields[-1].removeprefix('__imp_').lstrip('_')
        if name.startswith(('Z', 'cxa_', 'gxx_', 'Unwind_', 'emutls_', 'pthread_',
                            'atexit', 'mingw_vsnprintf')):
            raise BuildError('DXGI requires an unexpected runtime symbol: ' + fields[-1])


def build_dxgi(cc, cxx, ar, objdump, cpu, stage, archives, nm):
    source = ROOT/'native/windows'
    obj = stage/'kvm_dxgi.o'
    bridge = stage/'libkvm_dxgi.a'
    run([cxx, '-std=c++17', '-O2', '-fno-exceptions', '-fno-rtti',
         '-D_WIN32_WINNT=0x0602', '-DKVM_STATIC_BUILD',
         '-DKVM_FPC_DXGI', '-c', source/'kvm_dxgi.cpp', '-o', obj])
    check_dxgi_symbols(run([nm, '-u', obj], capture=True))
    bridge.unlink(missing_ok=True)
    run([ar, 'rcs', bridge, obj])
    check_windows_archive(bridge, objdump, cpu)
    # Keep the CRT adapter for MinGW C helpers that call atexit.
    # No startup/TLS objects from libmingw32.a are allowed.
    adapter = stage/'kvm_fpc_atexit.o'
    run([cc, '-O2', '-c', source/'kvm_fpc_atexit.c', '-o', adapter])
    shim = stage/'libkvm_atexit.a'
    shim.unlink(missing_ok=True)
    run([ar, 'rcs', shim, adapter])
    archives.append(shim)
    for lib in ('gcc_eh', 'winpthread', 'user32', 'gdi32'):
        path = stage/('libkvm_' + lib + '.a')
        if path in archives:
            continue
        if stage_runtime(cxx, stage, lib, 'kvm_' + lib, optional=lib == 'winpthread'):
            check_windows_archive(path, objdump, cpu)
            archives.append(path)


def windows_link_includes(cpu: str, os_name: str, dxgi: bool) -> tuple[str, str]:
    # FPC can process each library only at its first occurrence. Whichever
    # Pascal wrapper is used first must list both clients before their CRT.
    # An unreferenced archive does not add code to the executable.
    crt = '{$LINKLIB kvm_wincrt}\n'
    turbo = feature_include(cpu, os_name, [])
    if not dxgi:
        return turbo + crt, ''
    bridge = feature_include(cpu, os_name, ['KVM_FPC_DXGI'])
    return (turbo + '{$LINKLIB kvm_dxgi}\n' + crt,
            bridge + '{$LINKLIB kvm_turbojpeg}\n' + crt)


def pascal_options(stage, cpu, os_name, linker_flags):
    return [*fpc_target_flags(cpu, os_name), '-dLAZDESK_TURBOJPEG_STATIC',
            '-Fi'+str(stage), '-Fl'+str(stage), *linker_flags,
            *(['-WM12.3'] if os_name == 'darwin' else [])]


def pascal_tests(fpc, stage, cpu, os_name, linker_flags, objdump):
    opts = pascal_options(stage, cpu, os_name, linker_flags)
    paths = sorted({ROOT/'packages', *(p.parent for p in (ROOT/'src').rglob('*.pas'))})
    for src in paths:
        opts += ['-Fu'+str(src), '-Fi'+str(src)]
    tests = ['test_static_turbojpeg', 'test_jpeg', 'test_jpeg_fallback']
    if '-dKVM_STATIC_PORTAL' in opts:
        tests.append('test_portal_link')
    if '-dKVM_STATIC_DXGI' in opts:
        tests.append('test_dxgi_link')
    for name in tests:
        units = stage/'pascal-tests'/name
        units.mkdir(parents=True, exist_ok=True)
        exe = units/(name+('.exe' if is_windows(os_name) else ''))
        exe.unlink(missing_ok=True)
        run([fpc, '-B', '-O2', *opts, '-FU'+str(units), '-o'+str(exe), ROOT/'tests'/f'{name}.lpr'])
        audit_binary(exe, cpu, os_name, objdump)
        with tempfile.TemporaryDirectory(prefix='lazdesk-pascal-link-') as clean:
            folder = Path(clean)
            isolated = folder/exe.name
            shutil.copy2(exe, isolated)
            extra = [ROOT/'tests/fixtures/turbo_5x3.jpg'] if name == 'test_jpeg_fallback' else []
            run([isolated, *extra], cwd=folder, clean_windows_runtime=is_windows(os_name))


def set_xml(root, path, value):
    for name in path.split('/'):
        child = root.find(name)
        if child is None:
            child = ET.SubElement(root, name)
        root = child
    root.set('Value', str(value))


def build_apps(args, fpc, stage, cpu, os_name, linker_flags, objdump):
    """Compile package AND project with the same profile, in an isolated tree."""
    if not args.mormot_dir:
        raise BuildError('--apps requires --mormot-dir /path/to/mORMot2')
    mormot = args.mormot_dir.resolve()/'packages/lazarus/mormot2.lpk'
    if not mormot.is_file():
        raise BuildError('mORMot2 package not found: '+str(mormot))
    laz = tool(args.lazbuild)
    target = cpu+'-'+os_name
    profile = ROOT/'build'/'turbojpeg-lazarus'/target
    if profile.exists():
        shutil.rmtree(profile)
    profile.mkdir(parents=True)
    for name in ('src', 'extensions', 'packages', 'applications', 'examples'):
        shutil.copytree(ROOT/name, profile/name,
                        ignore=shutil.ignore_patterns('lib', '*.ppu', '*.o', '*.compiled', '*.lps', '*.exe', 'backup'))
    config = profile/'config'
    config.mkdir()
    cmd = [laz, '--pcp='+str(config), '--compiler='+fpc,
           '--cpu='+cpu, '--os='+os_name]
    if args.widgetset or os_name == 'darwin':
        cmd += ['--widgetset='+ (args.widgetset or 'cocoa')]
    run(cmd+['--add-package-link', mormot])
    for name in ('Core','Native','Network','LCL','Extensions','Full'):
        path = profile/'packages'/f'LazDesk{name}.lpk'
        tree = ET.parse(path)
        # Core owns the wrappers. Setting only the .lpi flag leaves old dynamic
        # Core PPUs in use; set the flag at package level as well.
        if name == 'Core' or (name == 'Native' and (args.with_dxgi or args.with_portal)):
            opts = tree.getroot().find('Package/CompilerOptions')
            set_xml(opts, 'SearchPaths/IncludeFiles', stage)
            set_xml(opts, 'SearchPaths/Libraries', stage)
            set_xml(opts, 'Other/CustomOptions', option_text(pascal_options(stage,cpu,os_name,linker_flags)))
            tree.write(path, encoding='utf-8', xml_declaration=True)
        run(cmd+['--add-package-link',path])
    output = ROOT/'dist'/target/'turbojpeg-static'
    output.mkdir(parents=True, exist_ok=True)
    for role, name in [('server','LazDeskServer'), ('client','LazDeskClient')]:
        if args.only not in ('both',role):
            continue
        path = profile/'applications'/role/(name+'.lpi')
        tree = ET.parse(path)
        opts = tree.getroot().find('CompilerOptions')
        exe = output/(name+('.exe' if is_windows(os_name) else ''))
        exe.unlink(missing_ok=True)
        set_xml(opts, 'Target/Filename', exe)
        set_xml(opts, 'SearchPaths/Libraries', stage)
        set_xml(opts, 'Other/CustomOptions', option_text(pascal_options(stage,cpu,os_name,linker_flags)))
        tree.write(path, encoding='utf-8', xml_declaration=True)
        run(cmd+['--build-all', path])
        if not exe.is_file():
            raise BuildError('Executable not produced: '+str(exe))
        audit_binary(exe, cpu, os_name, objdump, output/(name+'-dependencies.txt'))


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--arch', choices=['native','x86','x64'], default='native')
    parser.add_argument('--toolchain-bin', type=Path)
    parser.add_argument('--with-portal', action='store_true', help='Embed Linux portal and session bridges')
    parser.add_argument('--with-dxgi', action='store_true', help='Embed the Windows capture bridge')
    parser.add_argument('--external-linker', action='store_true', help='Explicitly force MinGW ld on Windows')
    parser.add_argument('--check-toolchain', action='store_true')
    group = parser.add_mutually_exclusive_group()
    group.add_argument('--turbojpeg-source', type=Path)
    group.add_argument('--turbojpeg-archive', type=Path)
    parser.add_argument('--prepare-only', action='store_true', help='Native archive and C smoke test only (no FPC)')
    parser.add_argument('--apps', action='store_true', help='Also compile Lazarus applications')
    parser.add_argument('--only', choices=['both','server','client'], default='both')
    parser.add_argument('--fpc', default=os.environ.get('FPC','fpc'))
    parser.add_argument('--lazbuild', default=os.environ.get('LAZBUILD','lazbuild'))
    parser.add_argument('--mormot-dir', type=Path, default=os.environ.get('MORMOT2_DIR'))
    parser.add_argument('--widgetset')
    for name in ('cc','ar','nm','objdump'):
        parser.add_argument('--'+name)
    args = parser.parse_args(argv)
    if args.prepare_only and (args.apps or args.check_toolchain):
        parser.error('--prepare-only is incompatible with --apps and --check-toolchain')
    if not args.turbojpeg_source and not args.turbojpeg_archive and os.environ.get('TURBOJPEG_STATIC'):
        args.turbojpeg_archive = Path(os.environ['TURBOJPEG_STATIC'])
    cpu, os_name = host_target(args.arch)
    if args.with_portal and os_name != 'linux':
        parser.error('--with-portal requires a Linux target')
    if args.with_dxgi and not is_windows(os_name):
        parser.error('--with-dxgi requires a Windows target')
    if args.toolchain_bin:
        args.toolchain_bin = args.toolchain_bin.resolve()
        os.environ['PATH'] = str(args.toolchain_bin) + os.pathsep + os.environ.get('PATH', '')
    target = cpu+'-'+os_name
    print('Requested target: '+target, flush=True)
    def selected(value, variable):
        return value or (os.environ.get(variable) if not args.toolchain_bin else None)
    cc = select_c_tool('gcc' if is_windows(os_name) else 'cc', selected(args.cc,'CC'),
                       args.toolchain_bin, cpu=cpu)
    check_c_target(cc,cpu,os_name)
    ar = select_c_tool('ar',selected(args.ar,'AR'),args.toolchain_bin,cc,cpu=cpu)
    nm = select_c_tool('nm',selected(args.nm,'NM'),args.toolchain_bin,cc,cpu=cpu)
    objdump = None
    linker_flags = ['-dKVM_STATIC_PORTAL'] if args.with_portal else []
    if os_name != 'darwin':
        objdump = select_c_tool('objdump',selected(args.objdump,'OBJDUMP'),args.toolchain_bin,cc,cpu=cpu)
    if is_windows(os_name):
        ld = select_c_tool('ld', None,args.toolchain_bin,cc,cpu=cpu)
        check_windows_linker(ld,cpu)
        if args.external_linker:
            linker_flags = windows_linker_flags(cc,ld)
        if args.with_dxgi:
            cxx = select_c_tool('g++', selected(None,'CXX'), args.toolchain_bin, cc, cpu=cpu)
            check_c_target(cxx, cpu, os_name)
            linker_flags.append('-dKVM_STATIC_DXGI')
    fpc = None
    if not args.prepare_only:
        fpc = tool(args.fpc)
        check_fpc_target(fpc,cpu,os_name)
    if args.check_toolchain:
        print('PASS: selected C/FPC targets; no archive or executable linked')
        return 0
    stage = ROOT/'native/static'/target
    stage.mkdir(parents=True,exist_ok=True)
    (stage/'kvm_dxgi_link.inc').unlink(missing_ok=True)
    (stage/'kvm_portal_link.inc').unlink(missing_ok=True)
    (stage/'kvm_turbojpeg_link.inc').unlink(missing_ok=True)
    (stage/'build-manifest.json').unlink(missing_ok=True)
    cflags = ['-std=c11','-O2','-Wall','-Wextra']
    if not is_windows(os_name):
        cflags += ['-fPIC']
    if os_name == 'darwin':
        cflags += ['-arch','arm64' if cpu=='aarch64' else 'x86_64','-mmacosx-version-min=12.3']
    if args.turbojpeg_source:
        source = args.turbojpeg_source.resolve()
        if not (source/'CMakeLists.txt').is_file():
            raise BuildError('Incomplete libjpeg-turbo source')
        cmake = tool('cmake')
        build = ROOT / 'build' / 'turbojpeg-cmake' / target
        # Never reuse a CMake cache from another source or SDK.
        if build.exists():
            shutil.rmtree(build)
        flags = ['-DENABLE_SHARED=OFF','-DENABLE_STATIC=ON','-DWITH_TURBOJPEG=ON',
                 '-DWITH_JAVA=OFF','-DWITH_SIMD=ON','-DREQUIRE_SIMD=ON',
                 '-DWITH_SYSTEM_SPNG=OFF','-DWITH_SYSTEM_ZLIB=OFF','-DCMAKE_BUILD_TYPE=Release','-DCMAKE_POSITION_INDEPENDENT_CODE=ON',
                 '-DCMAKE_C_COMPILER=' + Path(cc).as_posix(), '-DCMAKE_AR=' + Path(ar).as_posix()]
        if cpu in ('i386', 'x86_64'):
            flags += ['-DCMAKE_ASM_NASM_COMPILER=' + Path(tool('nasm')).as_posix()]
        if is_windows(os_name):
            flags += ['-G','MinGW Makefiles',
                      '-DCMAKE_ASM_NASM_OBJECT_FORMAT=' + ('win32' if cpu == 'i386' else 'win64')]
            # Use the same SDK for resource compilation; absolute CMake paths
            # are normalized for Windows instead of interpreted as escapes.
            rc = select_c_tool('windres', None, args.toolchain_bin, cc, cpu=cpu)
            flags += ['-DCMAKE_RC_COMPILER=' + Path(rc).as_posix()]
            make = select_c_tool('mingw32-make', None, args.toolchain_bin, cc, cpu=cpu)
            flags += ['-DCMAKE_MAKE_PROGRAM=' + Path(make).as_posix()]
        elif os_name == 'darwin':
            flags += ['-DCMAKE_OSX_ARCHITECTURES=' + ('arm64' if cpu=='aarch64' else 'x86_64'),
                      '-DCMAKE_OSX_DEPLOYMENT_TARGET=12.3']
        run([cmake,'-S',source,'-B',build,*flags])
        run([cmake,'--build',build,'--config','Release','--target','turbojpeg-static','--parallel',str(min(os.cpu_count() or 2,8))])
        found = list(build.rglob('libturbojpeg.a'))
        if len(found) != 1:
            raise BuildError(f'Expected libturbojpeg.a, found: {found}')
        jpeg = found[0]
    elif args.turbojpeg_archive:
        jpeg = args.turbojpeg_archive.resolve()
    else:
        jpeg = Path(run([cc,'-print-file-name=libturbojpeg.a'],capture=True))
        if not jpeg.is_file() and shutil.which('pkg-config'):
            p = subprocess.run(['pkg-config','--variable=libdir','libturbojpeg'],
                               text=True, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
            candidate = Path(p.stdout.strip()) / 'libturbojpeg.a'
            if p.returncode==0 and candidate.is_file():
                jpeg=candidate
    assert_archive(jpeg,nm,['tjInitCompress','tjInitDecompress','tjCompress2',
                           'tjDecompress2','tjDecompressHeader3','tjBufSize','tjDestroy','tjGetErrorStr2'])
    check_archive_target(jpeg, cpu, os_name, objdump)
    check_simd(jpeg, nm, cpu)
    destination = stage / 'libkvm_turbojpeg.a'
    if jpeg.resolve() != destination.resolve():
        shutil.copy2(jpeg,destination)
    turbo_links = ['{$LINKLIB c}', '{$LINKLIB m}'] if not is_windows(os_name) else []
    if is_windows(os_name):
        # Discard a stale archive left by earlier versions of this builder.
        # Never link the MinGW executable CRT startup into the FPC program.
        (stage/'libkvm_mingw32.a').unlink(missing_ok=True)
        # The FPC Win32 RTL supplies the entry point and TLS slot (_tls_used).
        # Linking all of libmingw32.a pulls tlssup.o and conflicts with FPC.
        # TurboJPEG may still need mingwex, libgcc, C runtime and Win32 imports.
        # mingwex/msvcrt/libgcc refer to one another (notably __divdi3 in x86).
        # A genuine combined ar archive resolves the circular references without
        # introducing another linker script into the FPC linkXXXX.res.
        crt_archives: list[Path] = []
        for lib in ('mingwex', 'gcc', *(['gcc_eh'] if cpu == 'i386' else []),
                    'msvcrt', 'kernel32'):
            # Real .a archives, NOT GNU ld scripts: the FPC linkXXXX.res is
            # itself a script and Windows binutils may misdetect duplicates.
            name = stage_runtime(cc, stage, lib, 'kvm_' + lib)
            crt_archive = stage/('lib' + name + '.a')
            check_windows_archive(crt_archive, objdump, cpu)
            crt_archives.append(crt_archive)
        if args.with_dxgi:
            # Retired archive must not appear in the new manifest.
            (stage/'libkvm_stdc++.a').unlink(missing_ok=True)
            build_dxgi(cc, cxx, ar, objdump, cpu, stage, crt_archives, nm)
        merge_crt_archives(ar, stage/'libkvm_wincrt.a', crt_archives)
        # Never add libmingw32.a, and never request -static globally.
    # Publish the include only after the native probe has passed.
    # A real native executable catches wrong CPU/CRT and missing static
    # dependencies before the Pascal build. It runs from a clean directory.
    probe=stage/('probe_jpeg.exe' if is_windows(os_name) else 'probe_jpeg')
    native_link=['-static-libgcc', str(stage/'libkvm_wincrt.a')] if is_windows(os_name) else ['-lm']
    run([cc, *cflags, ROOT/'tests/test_static_turbojpeg.c', destination,
         *native_link, '-o', probe])
    audit_binary(probe, cpu, os_name, objdump)
    with tempfile.TemporaryDirectory(prefix='lazdesk-native-link-') as clean:
        clean_dir=Path(clean)
        isolated=clean_dir/probe.name
        shutil.copy2(probe,isolated)
        run([isolated], cwd=clean_dir,
            clean_windows_runtime=is_windows(os_name))
    if args.with_portal:
        portal_links = build_portal(cc, ar, stage)
        write(stage/'kvm_portal_link.inc', feature_include(cpu, os_name, []) +
              '\n'.join(portal_links)+'\n')
    if is_windows(os_name):
        jpeg_inc, dxgi_inc = windows_link_includes(cpu, os_name, args.with_dxgi)
        if dxgi_inc:
            write(stage/'kvm_dxgi_link.inc', dxgi_inc)
    else:
        jpeg_inc = feature_include(cpu, os_name, []) + '\n'.join(turbo_links)+'\n'
    write(stage/'kvm_turbojpeg_link.inc', jpeg_inc)
    manifest = {'target':target,'portal':args.with_portal,'dxgi':args.with_dxgi,'cc':cc,'ar':ar,'nm':nm,'fpc':fpc,
                'source_turbojpeg_archive':str(jpeg),'native_test':'passed',
                'pascal_tests':'not run','applications':'not built',
                'fpc_options':pascal_options(stage,cpu,os_name,linker_flags),
                'archives':{p.name:hashlib.sha256(p.read_bytes()).hexdigest()
                            for p in sorted(stage.glob('libkvm_*.a'))}}
    try:
        if not args.prepare_only:
            pascal_tests(fpc,stage,cpu,os_name,linker_flags,objdump)
            manifest['pascal_tests']='passed'
        if args.apps:
            build_apps(args,fpc,stage,cpu,os_name,linker_flags,objdump)
            manifest['applications']=args.only
    except (BuildError,OSError):
        (stage/'kvm_portal_link.inc').unlink(missing_ok=True)
        (stage/'kvm_dxgi_link.inc').unlink(missing_ok=True)
        (stage/'kvm_turbojpeg_link.inc').unlink(missing_ok=True)
        raise
    write(stage/'build-manifest.json',json.dumps(manifest,indent=2)+'\n')
    print('TurboJPEG static files: '+str(stage))
    print('FPC options: '+option_text(manifest['fpc_options']))
    print('Native test passed; Pascal tests: '+manifest['pascal_tests']+'; applications: '+manifest['applications'])
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (BuildError,OSError) as exc:
        print('ERROR: '+str(exc),file=sys.stderr)
        sys.exit(2)

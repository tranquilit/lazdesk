#!/usr/bin/env python3
"""Compile independent portable tests or Lazarus apps/projects. Missing tools are errors."""
import argparse
import os
from pathlib import Path
import shutil
import socket
import json
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def run(args, env=None):
    print('+', ' '.join(map(str,args)), flush=True)
    subprocess.run([str(x) for x in args],cwd=ROOT,check=True,env=env)


def executable(name):
    p = shutil.which(name)
    if not p:
        raise SystemExit(f'NOT RUN: {name} not found on PATH')
    return p


def compile_program(program, mormot=None, extra_flags=()):
    fpc=executable('fpc')
    out=ROOT/'build'/program.stem
    out.mkdir(parents=True,exist_ok=True)
    paths={p.parent for base in ('src','extensions') for p in (ROOT/base).rglob('*.pas')}
    paths.add(ROOT/'applications/common')
    if mormot:
        paths.update(p.parent for p in (mormot/'src').rglob('*.pas'))
    args=[fpc,'-Mobjfpc','-Sh','-O2','-B',f'-FU{out}',f'-FE{out}']
    for p in sorted(paths): args += [f'-Fu{p}',f'-Fi{p}']
    if mormot: args += [f'-Fi{mormot/"src"}']
    run(args+list(extra_flags)+[program])
    return out/(program.stem+('.exe' if os.name=='nt' else ''))


def native():
    # The portable tests do not reference the native adapters. Compile them for
    # the host platform so that a broken adapter cannot pass unnoticed.
    for name in ['applications/capturehelper/LazDeskCaptureHelper.lpr',
                 'examples/capture_engine.lpr','examples/native_sharing.lpr']:
        compile_program(ROOT/name)


def test_portal():
    if sys.platform != 'linux':
        raise SystemExit('Linux only')
    flags=subprocess.run([executable('pkg-config'),'--cflags','--libs','gio-2.0',
                          'gio-unix-2.0','libpipewire-0.3'],
                         check=True,capture_output=True,text=True).stdout.split()
    out=ROOT/'build/test_portal_cadence'; out.parent.mkdir(exist_ok=True)
    run([executable('cc'),'-std=c11','-O2','-Wall','-Wextra','tests/test_portal_cadence.c',
         '-o',out,*flags,'-pthread'])
    run([out])


def test_native_x11():
    if sys.platform != 'linux':
        raise SystemExit('Linux only')
    xvfb=executable('Xvfb')
    exe=compile_program(ROOT/'tests/test_native_x11.lpr')
    # A private server: never draw on, or inject into, the developer's desktop.
    read,write=os.pipe()
    server=subprocess.Popen([xvfb,'-displayfd',str(write),'-screen','0','1920x1080x24',
                             '-nolisten','tcp'],pass_fds=[write],stderr=subprocess.DEVNULL)
    try:
        os.close(write)
        with os.fdopen(read) as f: number=f.readline().strip()
        if not number: raise RuntimeError('Xvfb did not start')
        env=os.environ.copy()
        env['DISPLAY']=':'+number
        for name in ('XDG_SESSION_TYPE','WAYLAND_DISPLAY','XAUTHORITY'): env.pop(name,None)
        run([exe],env=env)
    finally:
        server.terminate()
        server.wait()


def test():
    native()
    run([compile_program(ROOT/'tests/test_bgrx_convert.lpr')])
    cli=compile_program(ROOT/'tests/test_cli.lpr')
    valid=['--host=127.0.0.1','--token=test=token','--no-tls']
    run([cli,*valid])
    for invalid in [valid+['--port=0'], valid+['--unknown=value'],
                    valid+['--no-tls'], valid+['--host=localhost'],
                    valid+['--port='], valid+['--no-tls=true'], valid[1:]]:
        result=subprocess.run([str(cli),*invalid],cwd=ROOT,capture_output=True,text=True)
        if result.returncode != 1:
            raise RuntimeError('Invalid command-line options accepted: '+repr(invalid))
    with tempfile.TemporaryDirectory() as d:
        folder=Path(d)
        run([compile_program(ROOT/'tests/test_minimal.lpr'),folder])
        logs=list(folder.glob('*.jsonl'))
        if len(logs)!=1: raise RuntimeError('Expected one per-peer audit log')
        for p in logs:
            data=p.read_text(encoding='utf-8')
            if 'private-test-text' in data or 'private-clipboard' in data or 'test-only-credential' in data:
                raise RuntimeError('Sensitive data in audit')
            run([sys.executable,ROOT/'tools/inspect_audit.py',p])
    with tempfile.TemporaryDirectory() as d:
        run([compile_program(ROOT/'tests/test_stream.lpr'),Path(d)])
    with tempfile.TemporaryDirectory() as d:
        run([compile_program(ROOT/'tests/test_network_metrics.lpr'),Path(d)])
    with tempfile.TemporaryDirectory() as d:
        run([compile_program(ROOT/'tests/test_flights.lpr'),Path(d)])
    with tempfile.TemporaryDirectory() as d:
        run([compile_program(ROOT/'tests/test_session_loop.lpr'),Path(d)])
    run([compile_program(ROOT/'tests/test_worker_guard.lpr')])
    run([compile_program(ROOT/'tests/test_capture_engine.lpr')])
    run([compile_program(ROOT/'tests/test_desktop_worker.lpr')])
    run([compile_program(ROOT/'tests/test_capture_config.lpr')])
    # The mock helper is copied ONLY to this regression's isolated output
    # directory; the real helper and installed hosts are never overwritten.
    helper = compile_program(ROOT/'tests/helper_fixture/mock_capture_helper.lpr')
    test_helper = compile_program(ROOT/'tests/test_capture_helper.lpr')
    local_helper = test_helper.parent / ('LazDeskCaptureHelper' + ('.exe' if os.name=='nt' else ''))
    shutil.copy2(helper, local_helper)
    run([test_helper])

    run([compile_program(ROOT/'tests/test_capture_cadence.lpr')])
    with tempfile.TemporaryDirectory() as d:
        run([compile_program(ROOT/'tests/test_multiscreen_delta.lpr'),Path(d)])
    run([compile_program(ROOT/'tests/test_tiles.lpr')])
    run([compile_program(ROOT/'tests/test_moves.lpr')])
    run([compile_program(ROOT/'tests/test_scroll.lpr')])
    run([compile_program(ROOT/'tests/test_fragments.lpr')])
    run([compile_program(ROOT/'tests/test_sharing_status.lpr')])
    run([compile_program(ROOT/'tests/test_keyboard_state.lpr')])
    run([compile_program(ROOT/'tests/test_display_layout.lpr')])
    run([compile_program(ROOT/'tests/test_jpeg.lpr')])
    run([compile_program(ROOT/'tests/test_jpeg_fallback.lpr'),ROOT/'tests/fixtures/turbo_5x3.jpg'])


def test_session_x11():
    if sys.platform != 'linux':
        raise SystemExit('Linux only')
    exe = compile_program(ROOT/'tests/test_session_x11.lpr',
                          extra_flags=('-Cr', '-Co', '-gl'))
    with tempfile.TemporaryDirectory(prefix='lazdesk-logind-test-') as d:
        folder = Path(d)
        library = folder/'libsystemd.so.0'
        cmd = [executable('cc'), '-std=c11', '-O2', '-Wall', '-Wextra', '-Werror',
               '-fPIC', '-shared', '-Wl,-soname,libsystemd.so.0', 'tests/mock_logind.c']
        run(cmd+['-o', library])
        # Only the test subprocess resolves the fake system library. No
        # runtime configuration or application artifact uses this override.
        env = os.environ.copy()
        env['LD_LIBRARY_PATH'] = str(folder)
        env.pop('LD_PRELOAD', None)
        env.pop('XDG_SESSION_ID', None)
        run([exe], env=env)
        env['XDG_SESSION_ID'] = 'rdp'
        run([exe, 'hint'], env=env)
        env['XDG_SESSION_ID'] = 'local'
        run([exe], env=env)
        env['XDG_SESSION_ID'] = 'stale'
        run([exe], env=env)
        # A partial/older API must fail closed instead of calling nil.
        run(cmd+['-DLD_MOCK_NO_PROPERTY', '-o', library])
        run([exe, 'missing-symbol'], env=env)


def ide(mormot, target):
    lazbuild=executable('lazbuild')
    if not mormot or not (mormot/'packages/lazarus/mormot2.lpk').is_file():
        raise SystemExit('Specify --mormot /path/to/mORMot2')
    # Use isolated Lazarus config to avoid modifying IDE registration.
    cfg=ROOT/'build/lazarus-config'; cfg.mkdir(parents=True,exist_ok=True)
    cmd=[lazbuild,f'--pcp={cfg}']
    run(cmd+['--add-package-link',mormot/'packages/lazarus/mormot2.lpk'])
    for name in ['Core','Native','Network','LCL','Extensions','Full']:
        run(cmd+['--add-package-link',ROOT/f'packages/LazDesk{name}.lpk'])
    paths=sorted((ROOT/('applications' if target=='apps' else 'examples')).rglob('*.lpi'))
    for p in paths: run(cmd+[p])


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('target',choices=['test','examples-smoke','apps','examples-ide','network','network-smoke','session','session-x11','capture-helper','native','portal','native-x11'])
    ap.add_argument('--mormot',type=lambda x:Path(x).resolve())
    args=ap.parse_args()
    if args.target=='capture-helper':
        compile_program(ROOT/'applications/capturehelper/LazDeskCaptureHelper.lpr')
    elif args.target=='native': native()
    elif args.target=='portal': test_portal()
    elif args.target=='native-x11': test_native_x11()
    elif args.target=='test': test()
    elif args.target=='examples-smoke':
        with tempfile.TemporaryDirectory() as d:
            for name in ['encoding','memory_session','advanced_sharing','video_file']:
                exe=compile_program(ROOT/f'examples/{name}.lpr')
                extra=[]
                if name in ('memory_session','advanced_sharing'): extra=[d]
                if name=='video_file': extra=[Path(d)/'video.ldrec']
                run([exe,*extra])
    elif args.target=='session-x11':
        test_session_x11()
    elif args.target=='session':
        if sys.platform!='linux': raise SystemExit('Linux only')
        out=ROOT/'build/test_session_linux'; out.parent.mkdir(exist_ok=True)
        run([executable('cc'),'-std=c11','-O2','-Wall','-Wextra','-Werror','tests/test_session_linux.c','-ldl','-o',out]);run([out])
    elif args.target=='network-smoke':
        if not args.mormot: raise SystemExit('Specify --mormot')
        exe=compile_program(ROOT/'tests/test_ws_cleartext.lpr',args.mormot)
        with tempfile.TemporaryDirectory() as d:
            # Ask the OS for an unused loopback port. There is a small bind race
            # between releasing it and starting the actual LazDesk listener.
            with socket.socket(socket.AF_INET,socket.SOCK_STREAM) as sock:
                sock.bind(('127.0.0.1',0))
                port=sock.getsockname()[1]
            run([exe,port,d])
            logs=list(Path(d).glob('*.jsonl'))
            if len(logs)!=2:
                raise RuntimeError('Expected exactly two admitted test sessions')
            outcomes=set()
            for path in logs:
                run([sys.executable,ROOT/'tools/inspect_audit.py',path])
                events=[json.loads(line) for line in path.read_text(encoding='utf-8').splitlines()]
                if not any(e['event']=='transport.unprotected' for e in events):
                    raise RuntimeError('Missing cleartext audit warning')
                outcomes.update(e['result'] for e in events if e['event']=='authentication')
            if outcomes != {'accepted','denied'}:
                raise RuntimeError('Missing expected authentication outcomes')
    elif args.target=='network':
        if not args.mormot: raise SystemExit('Specify --mormot')
        compile_program(ROOT/'examples/opendirect.lpr',args.mormot)
        compile_program(ROOT/'applications/relay/LazDeskRelay.lpr',args.mormot)
        compile_program(ROOT/'tests/test_ws_cleartext.lpr',args.mormot)
    else: ide(args.mormot,args.target)


if __name__=='__main__': main()

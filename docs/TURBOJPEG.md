# Static TurboJPEG (independent of Standalone)

The ordinary LazDeskCore package still loads TurboJPEG dynamically when available
and supports the existing Pascal JPEG encoder/decoder. To embed TurboJPEG
in a host or viewer executable, select the compile-time symbol
`LAZDESK_TURBOJPEG_STATIC`. Do **not** enable `KVM_STANDALONE` for this purpose.
The legacy symbol continues to select static JPEG when used by an existing
complete standalone setup. The builder can include the Windows capture bridge
or both Linux portal adapters on request. Optional codecs remain independent.

This affects linkage only. JPEG quality/subsampling, JPEG workers, tiles,
capture, protocol, transport, metrics and fallback policy are unchanged.
`jbAuto` selects TurboJPEG whenever initialization succeeds; `jbPascal` still
forces the FCL implementation. With the static profile, an absent archive
is a compile/link error, not a request to load a DLL. The existing runtime
fallback policy for genuine initialization failures is unchanged.

## Prepare and test archives

Source: original [LazDesk build_standalone.py](https://github.com/tranquilit/lazdesk/blob/e1e87da74e90ee45b2dc3449e53d53725bb92aa2/build/build_standalone.py)
(MIT). The native C and Pascal smoke tests and dependency audit were adapted
from the same repository's `tests/test_static_turbojpeg.c`,
`tests/test_standalone_link.lpr` and `tools/audit_standalone.py`.

Requirements: Python 3.10+, C toolchain with ar/nm (objdump on Linux/Windows,
lipo/otool on macOS), FPC 3.2.2+ with FCL for Pascal tests. To build from a
local libjpeg-turbo source checkout, also install CMake and NASM for x86/x64.
On Windows use a matching MinGW-w64 **MINGW32/MINGW64** (MSVCRT) toolchain,
not MSVC or an MSYS shell compiler; no implicit architecture switching.
Use a recent maintained libjpeg-turbo release supporting the classic API
(e.g. 2.1.x or 3.x, with applicable security updates). The builder does not
download any dependency; use a trusted source tree or SDK and keep its licenses.

Linux (Debian example):

```sh
sudo apt install build-essential binutils cmake nasm fp-compiler fp-units-fcl libturbojpeg0-dev
python3 tools/build_turbojpeg.py --turbojpeg-archive /usr/lib/x86_64-linux-gnu/libturbojpeg.a
# Alternatively, build from a local source tree (SIMD required):
python3 tools/build_turbojpeg.py --turbojpeg-source /path/to/libjpeg-turbo
```

Windows x64 (cmd.exe example; adjust paths):

```bat
tools\build_turbojpeg_windows.cmd --arch x64 ^
  --toolchain-bin "C:\msys64\mingw64\bin" ^
  --fpc "C:\lazarus\fpc\bin\x86_64-win64\fpc.exe" ^
  --turbojpeg-source "C:\src\libjpeg-turbo"
```

To use an existing matching archive, replace the last option with
`--turbojpeg-archive "C:\msys64\mingw64\lib\libturbojpeg.a"`.
For x86, use `--arch x86`, mingw32, the i386-win32 FPC compiler and x86
archives. `--toolchain-bin` takes precedence over ambient tools; explicit
`--cc`, `--ar`, `--nm`, `--objdump` override that directory.

### Optional capture adapters

Add `--with-dxgi` to the Windows command above for the host. A matching
MinGW-w64 g++ with C++17 and WRL headers is required. The builder prepares
`libkvm_dxgi.a` without C++ exception handling or RTTI. Checked buffers and
bounded monitor enumeration keep the bridge independent of libstdc++.
The builder checks undefined symbols before merging the system import
archives with the existing TurboJPEG CRT. FPC still owns startup and TLS.
The Pascal ABI probe runs in an isolated folder. The Pascal adapter resolves `dxgi.dll` and
`d3d11.dll` from the Windows system directory. The executable does not need
`lazdesk_dxgi.dll` in this profile. The probe does not open a monitor.

`--toolchain-bin` is added to the process search path for CMake, NASM and
their subprocesses. Only use `--external-linker` to deliberately force
MinGW ld. The default avoids forcing the external linker that produced an
unloadable PE with some Windows FPC installations.

If an older build fails in FPC on `libkvm_wincrt.a(eh_exception.o)`,
update the builder, DXGI source and buffer header together. Rerun the same
command with `--with-dxgi` and the default linker. The build recreates the
CRT archive. A failed Pascal probe removes the generated link includes.
Check the final manifest for `dxgi = true` and successful Pascal tests before
rebuilding packages and the application. Do not copy includes across targets.

On Linux add `--with-portal` to include the portal and logind bridge objects.
Install pkg-config, GLib/GIO, PipeWire, SPA and X11 development packages.
The desktop's system libraries stay dynamic. The ABI test requires no screen
permission. Portal operation still requires explicit permission.

For a manual package build, add `-dKVM_STATIC_DXGI` on Windows or
`-dKVM_STATIC_PORTAL` on Linux to LazDeskNative and the host project.
Use the same target directory for all packages and rebuild them together.
`--apps` applies these settings in the isolated Lazarus build. Ordinary
builds retain dynamic loading. A JPEG-only build regenerates the target
profile, so pass the same bridge switch each time you rebuild that host.

macOS (native Intel or Apple Silicon):

```sh
brew install fpc jpeg-turbo cmake nasm
sh tools/build_turbojpeg.sh --turbojpeg-archive "$(brew --prefix jpeg-turbo)/lib/libturbojpeg.a"
```

A single-architecture archive is required. The native source-build profile
retains the original macOS 12.3 deployment minimum.

`--check-toolchain` checks the CPU/OS selection only. `--prepare-only` runs the
native smoke test and prepares link files but **does not run Pascal or Lazarus**.
Without either flag, the builder runs all three targeted Pascal tests as well.
On failure no new successful manifest is written; a failed Pascal run removes
the link include. Fix the issue and rebuild rather than manually bypassing it.

### Outputs

- `native/static/<cpu>-<os>/libkvm_turbojpeg.a`: real indexed archive.
- Windows: `libkvm_wincrt.a`: merged matching MinGW support/import archives
  (`mingwex`, `gcc`, x86 `gcc_eh`, `msvcrt`, `kernel32`). GNU ar MRI
  merges real members and their symbol index, not a linker-script GROUP.
  `libmingw32.a` is excluded to preserve FPC startup/TLS ownership.
- `kvm_turbojpeg_link.inc`: generated CPU/OS guards and platform link directives.
- `build-manifest.json`: archive SHA-256 values, selected tools, exact FPC
  flags, native/Pascal test status and application-build status.

The .a and .inc files are **build-machine only**. Never ship them with an
application or exchange them between targets/SDKs. Static here means no
TurboJPEG DLL, SO or dylib at runtime; system C runtime and any unrelated
native dependencies are still allowed. Retain the libjpeg-turbo distribution
notices when redistributing linked executables.

## Existing Lazarus application / OpenRSAT

1. Prepare the archive for the target as above.
2. Open `packages/LazDeskCore.lpk` in Lazarus. In package compiler options
   (Other / Custom options) add `-dLAZDESK_TURBOJPEG_STATIC`.
   The package already has relative Include files and Libraries paths to
   `../native/static/$(TargetCPU)-$(TargetOS)`.
3. Recompile **LazDeskCore**, then dependent LazDesk packages and the application
   from clean outputs (Build All). Defining the symbol only in a project
   does not change precompiled package PPUs. Do not mix static and dynamic
   PPUs; when switching profiles delete the old package/application lib
   outputs or use separate output directories and Lazarus configurations.
4. In the application's custom compiler options add the define and
   `-Fl<absolute path to native/static/<cpu>-<os>>`. If compiling sources
   directly rather than using the package, add `-Fi<same path>` too.
   For Windows also use the **exact** generated linker flags from the
   manifest. The default retains FPC linker selection.
   Quote individual options containing spaces. For macOS use the matching
   deployment target (builder uses `-WM12.3`).
5. Rebuild and check `Sharing.JpegBackend` as before
   (the backend name remains `turbojpeg`, not a new codec).
   Use the audit tool on the final executable, not just the smoke test.

The manual package define is an explicit opt-in; the committed package and
regular builds remain dynamic by default. No generated include is needed for
dynamic builds.

## Build the reference Lazarus apps

```sh
python3 tools/build_turbojpeg.py --turbojpeg-source /path/to/libjpeg-turbo \
  --apps --mormot-dir /path/to/mORMot2
```

Use the same architecture/toolchain switches on Windows. The builder makes an
isolated copy of the LazDesk source/packages and applications in
`build/turbojpeg-lazarus/<target>` with a separate Lazarus configuration.
It compiles Core with the static symbol, rebuilds dependency packages and
sets the corresponding final linker options in the server/client projects.
The original LPK/LPI files and IDE package links are not rewritten.
Use `--only server` or `--only client` to select one reference application.
The executables and dependency audit reports are written under
`dist/<target>/turbojpeg-static/`. The user-supplied mORMot2 package can be
compiled by Lazarus in its own normal output folder; supply a matching
checkout. Other platform-native bridges are not built or embedded by this
script.

## Verification

The native builder requires actual classic TurboJPEG definitions and rejects
import archives and wrong object formats. It requires optimized SIMD symbols
in the archive as well as CMake's `WITH_SIMD=ON` / `REQUIRE_SIMD=ON` for
a source build. This demonstrates that optimized paths are present, not that
every operation on every CPU uses SIMD.

The native C probe checks 4:4:4, RGB/BGR and caller-owned output buffers. Pascal
tests check static encoder/decoder, malformed geometry, odd-width packed
frames, actual `turbojpeg` backend selection, sequential/parallel parity and
the forced software fallback. Windows smoke tests run from an empty
temporary folder with only the Windows system directories in PATH.

```sh
python3 tools/audit_turbojpeg.py /path/to/executable --report dependencies.txt
```

The audit rejects direct TurboJPEG and MinGW runtime DLL dependencies; it does
not enforce the old whole-Standalone system DLL allowlist because other
application dependencies are allowed. It is not a full transitive dependency,
runtime loader or desktop permission test. The complete validation status is
in [VALIDATION.md](VALIDATION.md).

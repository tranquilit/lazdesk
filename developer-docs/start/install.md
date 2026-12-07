# Installation and first build

## Requirements

| Requirement | Needed for |
|---|---|
| FPC 3.2.2+ (target baseline), RTL/FCL | Core; FCL JPEG requires `FPImage`, `FPReadJPEG`, `FPWriteJPEG` |
| Lazarus / LCL | Graphical examples and reference viewer |
| Python 3.9+ | Project generation, build scripts, source checks |
| Compatible mORMot2 source snapshot | Network, OpenDirect and AES-GCM; its source is separate from this archive |
| Native SDKs / libraries | Platform adapters and optional native codecs; see [platforms](../technical/platforms.md) |

Use a clean checkout. Do not mix `.ppu`/`.o` files or packages from earlier releases. Network endpoints must use protocol 9 on both sides.

## Packages

| Package | Role |
|---|---|
| `LazDeskCore` | Portable contracts and foundations |
| `LazDeskEngine` | Capture orchestration, sessions, workers, recording |
| `LazDeskSDK` | Sharing, viewer and settings |
| `LazDeskCompat` | Integrated original LazDesk adapter types |
| `LazDeskNative` | Platform capture/input/cursor/clipboard |
| `LazDeskCodecs` | Optional JPEG/H.264 adapters |
| `LazDeskNetwork` | mORMot2, WebSocket/OpenDirect, cryptography |
| `LazDeskLCL` | LCL rendering |
| `LazDeskRuntime` | Non-LCL convenience aggregator |
| `LazDeskFull` | Complete convenience package |

Linking a package and linking a Pascal unit are not identical: explicitly include the adapter unit (`lazdesk.platform.native`, `lazdesk.codec.jpeg`, etc.) in a `uses` clause so its registration code runs.

## Lazarus IDE

1. Open `packages/LazDeskCore.lpk` (Package > Open Package File), then Compile. Register Engine, then SDK for facade use. For native/codecs add Compat, then Native or Codecs. For Network open `mORMot2-master/packages/lazarus/mormot2.lpk` first. For GUI add LazDeskLCL.
2. Open `examples/quick_start.lpi` (Project > Open Project). These are runtime packages: no palette installation or IDE rebuild required.
3. Set Run Parameters and a writable working directory. Press F9. Console output is easiest to see from a terminal; GUI programs need an interactive desktop.
4. Open any other `.lpi` from [the example catalog](../guides/examples.md). Each has its own output directory under `lib/<project>/$(TargetCPU)-$(TargetOS)`.

On Unix include `cthreads` first in threaded programs, before LCL or library units. GUI programs include `Interfaces` before `Forms`.

## Command-line builds

```sh
python tools/check_sources.py --mormot /path/to/mORMot2-master
python tools/build.py test
python tools/build.py examples
python tools/build.py examples-smoke
python tools/build.py examples-ide --mormot /path/to/mORMot2-master
python tools/build.py apps --mormot /path/to/mORMot2-master
```

`examples` builds console examples (network examples require `--mormot`); `examples-ide` registers packages and builds all 21 example projects. `apps` builds the three reference apps plus local preview. The scripts accept `--fpc`, `--lazbuild` and `MORMOT2_DIR`; `build/` contains direct FPC outputs, Lazarus outputs next to the projects. Run `python tools/build.py --help` for the actual targets.

> **Compatibility:** Lazarus and FPC are not present in the documentation build environment. The project XML and unit references are checked, not the binaries.

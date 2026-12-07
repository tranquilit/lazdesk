# LazDesk

LazDesk is a modular remote desktop and assistance SDK for Free Pascal and Lazarus. This project replaces the original LazDesk; its original backend sources and MIT license are integrated into the project. This is the **0.7.0-dev** development snapshot, not a validated production release.

## Features

Capture, local preview, live monitor/region selection, several remote peers, JPEG/delta/tile cache, optional H.264, keyboard/mouse and text clipboard, recording/playback, memory/WebSocket and certified OpenDirect transports. Portable contracts and application-owned `Step`/`Poll` remain available. The optional sharing/viewer SDK coordinates demand-driven capture, managed previews, independent recording and connection lifetime.

Optional automatic display routing is read-only and restricted to a fixed authorized catalogue. Multi-display composition propagates verified damage; host session notifications can revoke the sharing context. See the [SDK guide](developer-docs/guides/sdk.md) for limitations.

## Start here

- [Installation](developer-docs/start/install.md) and [migration](developer-docs/start/migration.md)
- [SDK integration](developer-docs/guides/sdk.md), [OpenDirect certificates](developer-docs/guides/tunnel-certificates.md)
- [Examples](developer-docs/guides/examples.md), [advanced SDK integration](developer-docs/guides/sdk-advanced.md), [API reference](developer-docs/reference/index.md)
- [Coding style](developer-docs/technical/coding-style.md)
- [Performance model](developer-docs/technical/performance.md), [validation](developer-docs/technical/validation.md), [implementation status](docs/ROUTING-STATUS.md)

Start with `sdk_lab.lpi` for an entirely local graphical lab or `sdk_host.lpi` for OpenDirect invitations. The 28 example projects include custom admissions, a host-owned WebSocket tunnel, and incremental recording indexing.

The included offline developer site opens at `site/index.html`. Markdown is the source of truth. For the actual Material site install `requirements-docs.txt`, regenerate the API and run `python -m mkdocs build --strict`.

## Build

Use FPC 3.2.2+, Lazarus/LCL for GUI programs, Python 3 and a compatible external mORMot2 checkout (CI pins `883701d6ac32a7d4394298538bcc5638abc50e49`). Register packages in `packages/`; `LazDeskSDK` provides the facade, `LazDeskFull` includes optional adapters. Build paths and native bridges are under `src/` and `native/`.

```sh
python tools/check_sources.py --mormot /path/to/mORMot2-master
python tools/build.py test
python tools/build.py benchmarks
python tools/build.py tunnel --mormot /path/to/mORMot2-master
python tools/build.py apps --mormot /path/to/mORMot2-master
python tools/build.py examples-ide --mormot /path/to/mORMot2-master
```

## SDK integration (0.7.0-dev)

Use `TLdSharing` for native services, managed preview, local/session recording, admission and peer management; use `TLdViewer` for connection opening, authentication state, presentation, control, clipboard and recording. The new [SDK guide](developer-docs/guides/sdk.md) includes certified OpenDirect and ownership contracts. `examples/sdk_host.lpi` is a graphical view-only host; `synthetic_share` and `remote_snapshot` demonstrate a console pair. The reference applications use the facades for session management. `test_sdk_facade` is part of `build.py test` and `build.py sdk` (requires FPC).

## Project layout

`src/` contains core, desktop, media, runtime, session, transport, recording, rendering, platform and sdk units; `native/` contains integrated platform bridges; `applications/` contains LazDeskServer, LazDeskClient and LazDeskRelay. `examples/`, `tests/`, `benchmarks/`, `developer-docs/`, `tools/` and `.github/workflows/` support integration and verification.

The previous `vendor/` tree is gone. See [provenance](docs/PROVENANCE.md) and [MIT license](LICENSE). External dependencies remain subject to their own licenses. Capture and control require authorization from the local user and the applicable platform guard; do not disable those protections to make an integration work.

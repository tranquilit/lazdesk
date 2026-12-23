# LazDesk — 0.8.5-minimal-dev

A small Free Pascal / Lazarus library for **consented remote assistance**.
This development rewrite replaces the 0.7 SDK and wire protocol; no compatibility
layer is required. The original MIT licence is retained.

## Start here

**Rebuild the host and viewer together for protocol 16.** Keep calling
`Step` during temporary suspension. On Unix load `cthreads` first in the program.

* [Independent session loops](docs/STREAMING.md#independent-sessions-with-a-gui) — remove network/codec work from a GUI timer.
* [Frame window and latency](docs/STREAMING.md#frame-window-and-latency) — tune `MaxFramesInFlight` and inspect per-peer feedback.
* [RTT and throughput](docs/STREAMING.md#rtt-and-throughput) — read `Viewer.NetworkMetrics`, `Sharing.NetworkMetrics` and per-peer snapshots.
* [Streaming and diagnostics](docs/STREAMING.md) — recovery, cursor, displays, encoding and measurements.

* [Quick start](docs/QUICKSTART.md) — capture, preview, sharing, viewer and existing OpenDirect.
* [Command lines](docs/CLI.md) — reference application configuration, TLS and isolated cleartext tests.
* [Architecture](docs/ARCHITECTURE.md) — bounded capture, planner, decoder and independent peers.
* [Local audit](docs/AUDIT.md) — the assisted person owns the session history.
* [Static TurboJPEG](docs/TURBOJPEG.md) — link JPEG into the host/viewer executable independently of other native bridges.
* [Platforms](docs/PLATFORMS.md) — target matrix and native security limitations.
* [Examples](examples/README.md) — ten Lazarus projects.
* [Validation and open issues](docs/VALIDATION.md) — what has and has not run.

## Minimal integration

```pascal
Options := DefaultOptions;
Sharing := TLdSharing.Create(Options);
Sharing.Start;
Sharing.SetPreview(CreateLclRenderer(LocalView)); // optional
PeerID := Sharing.AddPeer(EstablishedConnection, UniqueToken, VerifiedHelperID);
// Owner-thread timer: Sharing.Step;
```

```pascal
RemoteView := TLdRemoteView.Create(Form);
RemoteView.Parent := Form;
RemoteView.Align := alClient;
RemoteView.Viewer.Connect(EstablishedConnection, UniqueToken);
// Owner-thread timer: RemoteView.Viewer.Step;
// RequestControl asks the assisted host, not the remote helper, to consent.
```

For separate monitor windows on the same connection, use `RootView.ShowDisplay(ID)`
and `TLdRemoteForm.CreateDisplay(Owner, RootView, ID)` after receiving the shared
layout. Only the root viewer is stepped. See [Multiple interactive windows](docs/QUICKSTART.md#multiple-interactive-windows).

`AddPeer` is an explicit local viewing grant; the host must verify the helper
identity and generate a random single-use invitation. The reference applications
are demonstrations, not a public multi-tenant relay or unattended access product.

## Packages

`LazDeskCore` is portable (including FCL JPEG fallback, audit and session logic).
`LazDeskNative`, `LazDeskNetwork` and `LazDeskLCL` are optional adapters.
`LazDeskExtensions` contains optional file video and H264 primitives.
`LazDeskFull` is a convenience package. No `vendor/` tree.

## Build

Use FPC with FCL, Lazarus and, for networking, the pinned mORMot2 revision
`883701d6ac32a7d4394298538bcc5638abc50e49` or a separately validated compatible
revision. Native bridges and optional TurboJPEG are documented under `native/`.
The ordinary portable tests do not require mORMot2 or LCL.
On Linux X11 the desktop guard is compiled into the executable. It resolves
`libsystemd.so.0` at runtime and does not require `liblazdesk_session.so`, a C
build step, or a new configuration option. UID fallback matches the unique
session declaring the captured display; sessions with an empty Display do not
compete. Unreadable metadata is still rejected, with field-specific error
diagnostics. Wayland can also link its adapters with `--with-portal`.
See [Platforms](docs/PLATFORMS.md#linux-x11).

```sh
python tools/check_sources.py --mormot /path/to/mORMot2
python -m unittest discover -s tests -p 'test_*.py'
python tools/build.py test
# Linux only, mocked logind ABI regression:
python tools/build.py session-x11
python tools/build.py network-smoke --mormot /path/to/mORMot2
python tools/build.py examples-smoke
python tools/build.py apps --mormot /path/to/mORMot2
python tools/build.py examples-ide --mormot /path/to/mORMot2
```

**Development status:** Pascal and native platform validation is still required;
see `docs/VALIDATION.md`. This is not a production-ready release or a claim that
Windows XP/7, Linux Wayland/X11 and macOS have been tested. Do not weaken channel
security or desktop authorization to make a target pass.

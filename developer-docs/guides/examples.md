# Example projects

All 28 examples have matching Lazarus `.lpi` and `.lpr` files in `examples/`. Compile required runtime packages first (see [installation](../start/install.md)). The links provide the exact project and Pascal files; extract the full project archive to compile them with their package dependencies. Run arguments are optional where marked. See the [complete tutorial](full-session.md) and [configuration](configuration.md) for all network and native settings.

| Example | Purpose | Direct packages | Run parameters / outcome |
|---|---|---|---|
| **quick_start** ([LPI](../assets/examples/quick_start.lpi) · [LPR](../assets/examples/quick_start.lpr)) | Synthetic image → PPM | LazDeskCore | `none` — quick-start.ppm; Core only |
| **capture_ppm** ([LPI](../assets/examples/capture_ppm.lpi) · [LPR](../assets/examples/capture_ppm.lpr)) | One native/synthetic capture | LazDeskCore, LazDeskNative | `auto 0 capture.ppm` — capture.ppm; default synthetic |
| **processing_demo** ([LPI](../assets/examples/processing_demo.lpi) · [LPR](../assets/examples/processing_demo.lpr)) | Crop, resize and pixel conversion | LazDeskCore | `none` — Three PPM images |
| **codec_roundtrip** ([LPI](../assets/examples/codec_roundtrip.lpi) · [LPR](../assets/examples/codec_roundtrip.lpr)) | RAW, RLE, JPEG encode/decode | LazDeskCore, LazDeskCodecs | `pascal (or auto / turbojpeg)` — Metrics, PPM and JPEG |
| **delta_roundtrip** ([LPI](../assets/examples/delta_roundtrip.lpi) · [LPR](../assets/examples/delta_roundtrip.lpr)) | Tile cache and two compositors | LazDeskCore | `none` — Two matching reconstructed surfaces |
| **record_play** ([LPI](../assets/examples/record_play.lpi) · [LPR](../assets/examples/record_play.lpr)) | Write/read RLE recording | LazDeskCore | `demo.ldrec` — 30 frames, first-frame.ppm |
| **local_preview** ([LPI](../assets/examples/local_preview.lpi) · [LPR](../assets/examples/local_preview.lpr)) | SDK managed preview | LazDeskSDK, LazDeskNative, LazDeskLCL, LCL | `auto 0 (optional; default synthetic)` — Live image |
| **preview_record** ([LPI](../assets/examples/preview_record.lpi) · [LPR](../assets/examples/preview_record.lpr)) | SDK preview and independent resized JPEG recording | LazDeskSDK, LazDeskCodecs, LazDeskLCL, LCL | `preview.ldrec (optional)` — Start/Stop recording GUI |
| **session_capture** ([LPI](../assets/examples/session_capture.lpi) · [LPR](../assets/examples/session_capture.lpr)) | Actual desktop capture → LDREC002 | LazDeskCore, LazDeskNative, LazDeskCodecs, LazDeskLCL, LCL | `desktop.ldrec (optional)` — Choose backend, monitor, codec, FPS, delay and auto-stop in GUI |
| **session_capture_cli** ([LPI](../assets/examples/session_capture_cli.lpi) · [LPR](../assets/examples/session_capture_cli.lpr)) | Console real or synthetic recorder | LazDeskCore, LazDeskNative, LazDeskCodecs | `session.ldrec synthetic-dual 0 10 5 demo-events delta` — LDREC002, fictional events only on synthetic |
| **recording_viewer** ([LPI](../assets/examples/recording_viewer.lpi) · [LPR](../assets/examples/recording_viewer.lpr)) | Multitrack LDREC playback | LazDeskCore, LazDeskCodecs, LazDeskLCL, LCL | `session.ldrec (optional)` — Timeline, journal, seek, speed |
| **multiview** ([LPI](../assets/examples/multiview.lpi) · [LPR](../assets/examples/multiview.lpr)) | Multiple viewports from one surface | LazDeskCore, LazDeskLCL, LCL | `none` — Three views, mapped coordinates |
| **memory_session** ([LPI](../assets/examples/memory_session.lpi) · [LPR](../assets/examples/memory_session.lpr)) | SDK two clients and exclusive rights, mock input | LazDeskSDK | `none` — Auth, receipts, clipboard |
| **encrypted_recording** ([LPI](../assets/examples/encrypted_recording.lpi) · [LPR](../assets/examples/encrypted_recording.lpr)) | AES-GCM file, no sockets | LazDeskCore, LazDeskNetwork | `roundtrip encrypted.ldrec` — Set LAZDESK_RECORD_KEY; see --generate-key |
| **synthetic_share** ([LPI](../assets/examples/synthetic_share.lpi) · [LPR](../assets/examples/synthetic_share.lpr)) | Read-only SDK network sharing | LazDeskSDK, LazDeskCodecs, LazDeskNetwork, mormot2 | `ws 127.0.0.1 18443` — Token and synthetic video |
| **remote_snapshot** ([LPI](../assets/examples/remote_snapshot.lpi) · [LPR](../assets/examples/remote_snapshot.lpr)) | Receive one remote frame via SDK | LazDeskSDK, LazDeskCodecs, LazDeskNetwork, mormot2 | `ws 127.0.0.1 18443 jpeg` — Set LAZDESK_DEMO_TOKEN, PPM output |
| **tutorial_session** ([LPI](../assets/examples/tutorial_session.lpi) · [LPR](../assets/examples/tutorial_session.lpr)) | Complete configurable SDK memory session | LazDeskSDK, LazDeskCodecs | `--codec=jpeg --shared-control` — Mock inputs, adaptive/cache/deferred, snapshot |

## SDK host form

[sdk_host.lpi](../assets/examples/sdk_host.lpi) · [sdk_host.lpr](../assets/examples/sdk_host.lpr): synthetic dual-display by default; optional authorized native desktop, managed LCL preview, monitor selection, transactional stream FPS/quality changes, independent recording, individual peer removal, pause/resume, and asynchronous OpenDirect invitations with cancellation. Launch `sdk_host synthetic-dual relay-host relay-port`, set `LAZDESK_DEMO_TOKEN`, `LAZDESK_RELAY_SECRET` and `LAZDESK_TUNNEL_SECRET`, optionally provide certificate environment variables. Use `remote_snapshot` or `LazDeskClient` as the console. Only session IDs are displayed, never secrets. See [SDK integration](sdk.md) for all contracts and the exact code. No native input injection in this demo.

## Reference applications

| Application | Sources |
|---|---|
| LazDeskClient | [LPI](../assets/applications/client/LazDeskClient.lpi) · [LPR](../assets/applications/client/LazDeskClient.lpr) |
| LazDeskRelay | [LPI](../assets/applications/relay/LazDeskRelay.lpi) · [LPR](../assets/applications/relay/LazDeskRelay.lpr) |
| LazDeskServer | [LPI](../assets/applications/server/LazDeskServer.lpi) · [LPR](../assets/applications/server/LazDeskServer.lpr) |

For host-owned tunnels, [direct_embedding.pas](../assets/examples/direct_embedding.pas) is a helper unit used by `embedded_opendirect`. None of the examples inject native global input; real remote control is in the reference apps with explicit consent.

The examples were checked structurally, not compiled here.

## Recorded remote session

[Project](../assets/examples/recorded_session.lpi) · [Pascal](../assets/examples/recorded_session.lpr). Portable SDK in-memory example with mock input, automatic bidirectional text clipboard, two LDREC002 files, and ACK timings. Run in an empty working directory.

The `recorded_session` example uses `TLdSharing.StartSessionRecordingFile`, `TLdViewer.StartRecordingFile` and `EnableClipboardSync`. It starts both asynchronous recorders after the initial frame/baseline, sends a grouped shortcut and consumes its receipt, then finalizes both using `StopSessionRecording` and `StopRecording` without disconnecting. For native worker testing use the reference server with `--async-capture`.

## Shared-capture development update

[shared_preview.lpi](../assets/examples/shared_preview.lpi) · [shared_preview.lpr](../assets/examples/shared_preview.lpr): synthetic dual-display preview plus two memory clients; apply, pause/resume, configure and remove a peer. `server_gui` now supports repeated OpenDirect invitations and live selection/stream changes.

## Certificate credentials and signed tunnels

[tunnel_credentials.lpi](../assets/examples/tunnel_credentials.lpi) · [tunnel_credentials.lpr](../assets/examples/tunnel_credentials.lpr): generate a test signing identity and its public certificate using mORMot's native `syn-es256` provider. Set `LAZDESK_TUNNEL_KEY_PASSWORD` and pass a fresh file prefix (for example `agent`). Run separately for the viewer. Keep private identities on their respective endpoints, exchange only public certificates over a trusted channel, and follow [the certificate guide](tunnel-certificates.md) to run `synthetic_share` and `remote_snapshot` through an existing relay. This utility is for local testing, not a CA or production key-provisioning service.

For GUI integration, open [server_gui.lpi](../assets/examples/server_gui.lpi) with [its Pascal source](../assets/examples/server_gui.lpr). The [host integration guide](integration.md) describes the advanced, low-level alternative; new host applications should start with the SDK guide and `sdk_host` or `sdk_lab`.

## Independent physical display set

[display_set.lpi](../assets/examples/display_set.lpi) · [display_set.lpr](../assets/examples/display_set.lpr): Windows GDI/DXGI/auto, read-only capture of explicitly selected physical display IDs. Run with no arguments to list IDs, then pass the backend, a new PPM filename and one or more listed IDs. Only the requested sources are opened. See [display capture sets](../reference/capture.displays.md) for limitations and composition rules. This demo writes actual desktop pixels locally; only run it for displays you are authorized to capture.

## Automatic read-only preview routing

[routed_preview.lpi](../assets/examples/routed_preview.lpi) · [routed_preview.lpr](../assets/examples/routed_preview.lpr): run `routed_preview gdi ID1 ID2` on an authorized Windows desktop after listing physical IDs with `display_set`. It acquires the initial catalogue, routes a preview to the first display, requests the second display, applies the new preview selection and prints the resulting active source sets. It never writes pixels to disk or starts a remote session. Not part of synthetic smoke execution. See [SDK integration](sdk.md).


## Advanced SDK projects

| Project | Demonstration | Run parameters |
|---|---|---|
| [sdk_lab LPI](../assets/examples/sdk_lab.lpi) · [LPR](../assets/examples/sdk_lab.lpr) | A local preview and two independent viewers in one LCL window, actual memory transports and protocol sessions; start/stop, pause/resume, remove either peer, transactional display/FPS/JPEG-quality updates, retained-payload budget and independent recording | No arguments, synthetic only |
| [sdk_admissions LPI](../assets/examples/sdk_admissions.lpi) · [LPR](../assets/examples/sdk_admissions.lpr) | Implement a host-specific `ILdConnectionAttempt`; deferred server admission and viewer connect, cancellation, one-shot transfer, authenticated peer, capacity rejection and independent removal | No arguments; deterministic in-process fixture |
| [sdk_recording_index LPI](../assets/examples/sdk_recording_index.lpi) · [LPR](../assets/examples/sdk_recording_index.lpr) | Incremental recording index (64 events per iteration), byte progress, seek and snapshot export; never injects recorded events | `recording.ldrec 1000 snapshot.ppm` (timestamp must lie inside the recording and follow a video frame) |
| [embedded_opendirect LPI](../assets/examples/embedded_opendirect.lpi) · [LPR](../assets/examples/embedded_opendirect.lpr) | Host-owned mORMot2 SOA WebSocket; prepare/accept a logical tunnel, retain callback and relay references, attach `ILdConnection` to the SDK; perform a host SOA call after the LazDesk channel closes | See [host-owned OpenDirect](sdk-advanced.md) |

See the [advanced integration walkthrough](sdk-advanced.md) for precise steps, ownership, failure handling and the distinction between synthetic/real desktop examples. The portable `examples-smoke` build also runs `sdk_admissions` in an isolated output directory. Network and GUI demos require a separate native test.

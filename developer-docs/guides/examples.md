# Example projects

All 18 examples have matching Lazarus `.lpi` and `.lpr` files in `examples/`. Compile required runtime packages first (see [installation](../start/install.md)). The links provide the exact project and Pascal files; extract the full project archive to compile them with their package dependencies. Run arguments are optional where marked. See the [complete tutorial](full-session.md) and [configuration](configuration.md) for all network and native settings.

| Example | Purpose | Direct packages | Run parameters / outcome |
|---|---|---|---|
| **quick_start** ([LPI](../assets/examples/quick_start.lpi) · [LPR](../assets/examples/quick_start.lpr)) | Synthetic image → PPM | LazDeskCore | `none` — quick-start.ppm; Core only |
| **capture_ppm** ([LPI](../assets/examples/capture_ppm.lpi) · [LPR](../assets/examples/capture_ppm.lpr)) | One native/synthetic capture | LazDeskCore, LazDeskNative | `auto 0 capture.ppm` — capture.ppm; default synthetic |
| **processing_demo** ([LPI](../assets/examples/processing_demo.lpi) · [LPR](../assets/examples/processing_demo.lpr)) | Crop, resize and pixel conversion | LazDeskCore | `none` — Three PPM images |
| **codec_roundtrip** ([LPI](../assets/examples/codec_roundtrip.lpi) · [LPR](../assets/examples/codec_roundtrip.lpr)) | RAW, RLE, JPEG encode/decode | LazDeskCore, LazDeskCodecs | `pascal (or auto / turbojpeg)` — Metrics, PPM and JPEG |
| **delta_roundtrip** ([LPI](../assets/examples/delta_roundtrip.lpi) · [LPR](../assets/examples/delta_roundtrip.lpr)) | Tile cache and two compositors | LazDeskCore | `none` — Two matching reconstructed surfaces |
| **record_play** ([LPI](../assets/examples/record_play.lpi) · [LPR](../assets/examples/record_play.lpr)) | Write/read RLE recording | LazDeskCore | `demo.ldrec` — 30 frames, first-frame.ppm |
| **local_preview** ([LPI](../assets/examples/local_preview.lpi) · [LPR](../assets/examples/local_preview.lpr)) | Capture and LCL preview | LazDeskCore, LazDeskNative, LazDeskLCL, LCL | `auto 0 (optional; default synthetic)` — Live image |
| **preview_record** ([LPI](../assets/examples/preview_record.lpi) · [LPR](../assets/examples/preview_record.lpr)) | One source, preview + resized JPEG recording | LazDeskCore, LazDeskCodecs, LazDeskLCL, LCL | `preview.ldrec (optional)` — Start/Stop recording GUI |
| **session_capture** ([LPI](../assets/examples/session_capture.lpi) · [LPR](../assets/examples/session_capture.lpr)) | Actual desktop capture → LDREC002 | LazDeskCore, LazDeskNative, LazDeskCodecs, LazDeskLCL, LCL | `desktop.ldrec (optional)` — Choose backend, monitor, codec, FPS, delay and auto-stop in GUI |
| **session_capture_cli** ([LPI](../assets/examples/session_capture_cli.lpi) · [LPR](../assets/examples/session_capture_cli.lpr)) | Console real or synthetic recorder | LazDeskCore, LazDeskNative, LazDeskCodecs | `session.ldrec synthetic-dual 0 10 5 demo-events delta` — LDREC002, fictional events only on synthetic |
| **recording_viewer** ([LPI](../assets/examples/recording_viewer.lpi) · [LPR](../assets/examples/recording_viewer.lpr)) | Multitrack LDREC playback | LazDeskCore, LazDeskCodecs, LazDeskLCL, LCL | `session.ldrec (optional)` — Timeline, journal, seek, speed |
| **multiview** ([LPI](../assets/examples/multiview.lpi) · [LPR](../assets/examples/multiview.lpr)) | Multiple viewports from one surface | LazDeskCore, LazDeskLCL, LCL | `none` — Three views, mapped coordinates |
| **memory_session** ([LPI](../assets/examples/memory_session.lpi) · [LPR](../assets/examples/memory_session.lpr)) | Two clients and exclusive rights, mock input | LazDeskCore | `none` — Auth, receipts, clipboard |
| **encrypted_recording** ([LPI](../assets/examples/encrypted_recording.lpi) · [LPR](../assets/examples/encrypted_recording.lpr)) | AES-GCM file, no sockets | LazDeskCore, LazDeskNetwork | `roundtrip encrypted.ldrec` — Set LAZDESK_RECORD_KEY; see --generate-key |
| **synthetic_share** ([LPI](../assets/examples/synthetic_share.lpi) · [LPR](../assets/examples/synthetic_share.lpr)) | Read-only network sharing | LazDeskCore, LazDeskCodecs, LazDeskNetwork, mormot2 | `ws 127.0.0.1 18443` — Token and synthetic video |
| **remote_snapshot** ([LPI](../assets/examples/remote_snapshot.lpi) · [LPR](../assets/examples/remote_snapshot.lpr)) | Receive one remote frame | LazDeskCore, LazDeskCodecs, LazDeskNetwork, mormot2 | `ws 127.0.0.1 18443 jpeg` — Set LAZDESK_DEMO_TOKEN, PPM output |
| **tutorial_session** ([LPI](../assets/examples/tutorial_session.lpi) · [LPR](../assets/examples/tutorial_session.lpr)) | Complete configurable in-memory session | LazDeskCore, LazDeskCodecs | `--codec=jpeg --shared-control` — Mock inputs, adaptive/cache/deferred, snapshot |

## Reference applications

| Application | Sources |
|---|---|
| LazDeskNextClient | [LPI](../assets/applications/client/LazDeskNextClient.lpi) · [LPR](../assets/applications/client/LazDeskNextClient.lpr) |
| LazDeskNextRelay | [LPI](../assets/applications/relay/LazDeskNextRelay.lpi) · [LPR](../assets/applications/relay/LazDeskNextRelay.lpr) |
| LazDeskNextServer | [LPI](../assets/applications/server/LazDeskNextServer.lpi) · [LPR](../assets/applications/server/LazDeskNextServer.lpr) |

For host-owned tunnels, [direct_embedding.pas](../assets/examples/direct_embedding.pas) is a helper unit, not an independent executable. None of the examples inject native global input; real remote control is in the reference apps with explicit consent.

The examples were checked structurally, not compiled here.

## Recorded remote session

[Project](../assets/examples/recorded_session.lpi) · [Pascal](../assets/examples/recorded_session.lpr). Core-only in-memory example with mock input, automatic bidirectional text clipboard, two LDREC002 files, and ACK timings. Run in an empty working directory.

The `recorded_session` example now starts both asynchronous recorders after the initial frame/baseline, sends a grouped shortcut and consumes its receipt, then detaches and finalizes both without disconnecting. For native worker testing use the reference server with `--async-capture`.

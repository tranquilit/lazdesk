# LazDesk - changelog

## 0.7.0-dev (application and example integration refresh)

- Reference server uses grouped native services; synthetic mode is view-only. Reference client uses SDK connection states and handles stopped recorder finalization. Relay remains independent.
- Migrate local_preview, preview_record, memory_session, tutorial_session, recorded_session and shared_preview to managed SDK lifecycles; preserve specialized low-level/native demonstrations. Enhance sdk_host with peer selection/removal, invitation cancellation, pause/resume and live FPS/quality settings.
- Add four Lazarus projects: sdk_lab, sdk_admissions, sdk_recording_index and embedded_opendirect. Update host-owned channel helper, build targets, smoke scenarios, example catalog and walkthroughs.
- Keep runtime library sources, protocol v9, LDREC002 and license unchanged. Static checks do not replace Pascal compilation or native/network validation.

## 0.7.0-dev (source style and API documentation)

- Normalize Pascal source layout in the library, native Pascal wrappers, applications, examples, tests, benchmarks and packages without changing executable tokens or directives.
- Document public and protected API declarations in English using mORMot2-style `///` comments; retain implementation comments that explain technical invariants.
- Add reproducible layout and documentation checks, regression tests and coding-style guidance; regenerate API references and the offline site.
- No functional changes or protocol/recording version change. Pascal compilation remains required.

## 0.7.0-dev (SDK integration)

- Add single-use `ILdConnectionAttempt`, bounded server admissions and asynchronous viewer connection states; OpenDirect certificate interfaces retained.
- Group native services, expose preview configuration/lifetime, configured encoders, diagnostics, peer events/stats and listener through the facade.
- Add managed independent local, server-session and viewer recording with shared options and finalization status, plus viewer clipboard synchronization.
- Reference server/client use SDK session ownership; add graphical `sdk_host`, migrate synthetic_share, remote_snapshot and shared_preview; add lifecycle and one-shot tunnel regression cases.
- Protocol 9, LDREC002 and original MIT license unchanged. Source snapshot; Pascal and native execution still require a toolchain.

## 0.6.3-dev (display routing, damage and host revocation)

- Compose directly into a single destination surface; rebase native damage against the last published per-display sequences, with conservative fallback after missed captures or changed geometry.
- Opt-in read-only SDK routing within the initial authorized display catalogue: union preview, recording, applied share and one-shot requests; whole desktop and region selections pin all authorized displays.
- Add monotonic thread-safe host revocation signal and optional Windows session-message forwarding; keep native guard checks and fail closed. No automatic WTS registration.
- Reuse proven unchanged feed buffers and preserve actual presentation bases across unchanged preview chains.
- Add focused regression cases, duplicate interface GUID check, routed_preview example and integration guidance. Protocol 9, LDREC002 and original MIT license unchanged. Source snapshot, not compiled here.

## 0.6.2-dev (independent display sets and resource telemetry)

- Add portable owner-thread display capture sets, with explicit physical IDs, Windows per-display factory, signed logical composition and strict identity/revocation checks.
- Account for retained raw tile bases and encoded patches in an optional shared budget; invalidate old delta bases under pressure; release cache on epoch/last-peer changes.
- Add optional WebSocket receive budget and server `--resource-budget-mib`, cache metrics and fixed-bucket latency quantiles.
- Add display-set example, portable regression programs and multi-peer/latency CSV benchmarks; no new native performance results.
- Protocol 9, LDREC002 and original MIT license unchanged. This source snapshot is not a validated release.

## 0.6.1-dev (live configuration, recording and session structure)

- Prepare and commit selected capture geometry through single-use owner-thread tokens. Add `TLdSharing.ConfigureLive`, including capture and stream cadence, selection and peer limit; a normal invalid or retry result does not apply the proposed settings. Changing cadence alone does not reset video. Unexpected failures during application stop the share rather than publish an uncertain configuration.
- Active capture/codec probes, explicit-source SDK construction and Windows read-only per-display opening by enumerated identity. Retain all native guard checks; forward last-check metadata through feed/readers/selection without an extra check.
- Opt-in independent network full-frame reuse by session recorders (not peer-specific deltas or H264); preserve independent recording chains. Share retained feed and async recording queue accounting with optional transport/surface budgets. These are not whole-process memory limits.
- Split server and client implementations into distinct units with common session types; `lazdesk.session` remains a source-compatible facade. Protocol 9, LDREC002 and original MIT license unchanged.
- Update the two-peer example, server `--record-reuse-video` option, packages, tests and English developer documentation. See `docs/CONTINUATION-STATUS.md` and `docs/validation-continuation-run.txt`. Pascal and native execution still require an external toolchain.

## 0.6.0-dev (media, transport and SDK continuation)

- Protocol v9 and WebSocket subprotocol `lazdesk-9`: cancel the unsent suffix of an incomplete fragmented video update on a desktop epoch. Fully accepted updates still require final acknowledgement. Upgrade both endpoints; LDREC002 is unchanged.
- Introduce immutable CPU surface views and read leases with optional shared storage accounting; propagate exact-reference damage metadata through DXGI, samples, selection and tile comparison. Older bridge binaries remain usable without the new hints.
- Reuse the Pascal JPEG encoder workspace and decode supported regions directly into private compositor storage, invalidating a failed base. Add managed preview damage handling and cursor shape caching.
- Add owner-worker OpenDirect invitations and connections, preserving optional signing and verification certificates. Bound mailbox storage and account for an outbound item during send.
- Add native access details, SDK state/capability information, viewer interaction wrappers, incremental recording indexes and optional authenticated persistent index data using a digest of the recording.
- Extend Pascal regression scenarios and cross-platform CI definitions. See `docs/NEXT-STATUS.md` and `docs/validation-next-run.txt` for actual coverage and remaining work. Pascal, native tests and benchmarks have not been executed in the delivery environment.

## 0.5.0-dev (resource efficiency and SDK refactor)

- Adopt LazDesk as the project name and integrate original native/backend sources and MIT license. Reorganize units and packages; preserve Pascal unit names and protocol v8.
- Demand-driven acquisition, independent preview/stream/recording cadence, fused CPU transforms, bounded derived cache, metadata-only readers and DXGI unchanged-frame reuse (optional new bridge ABI).
- Add sharing/viewer/settings SDK and owning connections; preserve certificate authentication and existing low-level APIs. Independent managed recording and previews, partial component-scoped errors.
- Direct delta serialization, optional shared mailbox budget and experimental buffered I/O; logical native command deadline. Optional Xext/XTest/XCB runtime resolution.
- Add SDK tests, baseline benchmark, pinned Linux integration workflow and updated documentation. Pascal/native compilation and full performance validation are pending; see docs/REFACTOR-STATUS.md.

## 0.4.1 (development, Windows console guard hotfix)

- Avoid Terminal Services RPC in desktop access checks when the process session is attached to the physical console. Retain the WTSActive requirement for non-console sessions, all WinSta0/default/input desktop checks, fail-closed behavior and existing guard timing. Recheck console attachment after the desktop checks.
- Fix FillZero calls for SpiUtf8 in the certificate loader, generator and tunnel tests.
- Add source-contract regression checks and a native Windows acceptance checklist. No protocol/API changes. Windows runtime validation remains pending; WTS first-chance exceptions in RDP sessions are not eliminated by this change.

## 0.4.1 (development, certificate support and integration docs)

- Fix FPC class field ordering in TLdRemoteServer and add a structural regression check.
- Forward optional ICryptCert signing and peer verification objects through OpenDirectTransport, OpenAgent and OpenConsole; retain existing call defaults and protocol v8.
- Add explicit credential loading for reference frontends and tunnel_credentials example; reject incomplete file configuration. Extend tunnel regression sources with mutual, asymmetric and incorrect-certificate cases.
- Expand integration, certificate, configuration and component guides; regenerate exact source assets and offline HTML. Pascal build and runtime validation remain pending.

## 0.4.1 (development, shared capture)

- Add capture samples, independent latest-wins feed readers, live display/region selection and coordinate mapping.
- Add peer identifiers, per-peer removal and notifications, configurable limits, live stream settings and voluntary pause/resume using protocol v8.
- Add optional sharing facade, migrate server GUI and add portable regression scenario. Improve Windows session guard diagnostics.
- Preserve v8 and LDREC002. Immediate fragment cancellation, codec renegotiation and native multi-surface capture remain open. Pascal/native validation is pending.

## 0.4.1 (development, partial P1)

- Bounded asynchronous session recorder, submission timestamps, explicit stop timestamp and queue metrics. Hot attach/detach on server/client; viewer start/stop recording while connected. Preserve LDREC002 and opt-in tracks.
- Desktop services owner worker for synthetic sources and opt-in Windows GDI/DXGI/X11, guarded input/cursor/clipboard commands, revision-safe snapshot layout and worker timings. Guard/RPC can still wait behind capture.
- Protocol v8 and `lazdesk-8`: grouped shortcut requests, receipts, shared-input idle gate, reverse release and no automatic replay. Viewer shortcut toolbar.
- Update existing recorded_session Lazarus example, portable regression sources and developer documentation. Native cursor, hotplug, participant structure and multiple logical video updates remain open. Compilation/native execution not verified here.


## 0.4.0 (development, partial P1)

- Add opt-in server and viewer LDREC002 observers with separate RAW/RLE/JPEG recording encoder, connection marker attribution and explicit input tracks. Reference applications write `.part` and finalize on shutdown; viewer records decoded snapshots, server prepared authorized snapshots. No global input monitoring.
- Add automatic text-only clipboard synchronization with baseline, one transaction, equality anti-echo and local conflict priority. Add local monitor placement and capture/encode/ACK/decode/presentation timing snapshots.
- Merge horizontal adjacent damage tiles without expanding their union; compare using each frame stride. Add `recorded_session.lpi` and portable regressions. Update English developer documentation and roadmap.
- Native capture worker, atomic shortcuts, native cursor/hotplug and multiple logical updates remain unfinished. Pascal compilation and real GUI/network execution not validated here. Protocol v7 and LDREC002 unchanged.

## 0.3.9 — developer documentation revision

- English developer documentation, exact source-linked API reference for 42 units, MkDocs Material configuration and offline HTML export. Material dependencies unavailable in delivery environment; genuine Material build remains unverified.
- Add `quick_start` and `tutorial_session` Lazarus projects (17 example pairs total); no production Pascal unit or protocol changes. Update active roadmap to focus on stabilization, recording, clipboard and native capture.
- Static source checks, Python and C regression tests pass. Pascal examples and visual browser interaction remain unverified.

## 0.3.9 (development)

- Audit upstream snapshot 1d7a619 against c3b470d and Next 0.3.8; document the remaining parity gaps and revised roadmap.
- Add portable shared input arbitration, opt-in `--shared-control`, per-peer held keys/buttons, global fail-safe recovery after native errors, and dynamic control requests. Exclusive control remains default; guard and clipboard rights remain independent.
- Network v7: initial view-only intent flag in Hello and ControlRequest/ControlState messages. Rebuild both endpoints. Preserve LDREC002.
- Preserve Windows XOR cursor pixels and compose them in the portable renderer, including recording playback. Harden detached-view mouse capture, lost release handling and redraw on window bounds/state changes.
- Add mORMot2 outgoing queue lock overload compatibility; upstream source contract expects them but the supplied upstream snapshot lacks them. Copy the new upstream MIT notice into vendor.
- Add portable regression scenarios and Python source-contract tests. Native GUI and Pascal execution remain unverified. See VALIDATION and UPSTREAM-2026-12.

## 0.3.8 (development)

- Replace the interactive simulator in `session_capture.lpi/.lpr` with real native desktop recording. Auto/GDI/DXGI/X11/Wayland/ScreenCaptureKit according to the host platform; monitor selection or portal, JPEG Pascal/auto/RAW/RLE, FPS, optional differential video, countdown, minimize, optional preview, manual/automatic stop and markers. No synthetic fallback or global input hook. Keep the existing console example and the multipiste viewer.
- Add portable `lazdesk.recording.capture.TLdCaptureRecorder` to Core: guarded acquisition, frame/layout/epoch transactions, last-written delta reference, separate cursor polling and explicit markers. The application still owns capture lifetime and writer finalization. Native calls and encoding remain on the LCL owner thread.
- Preserve strict desktop guard by default (explicit unsupported-only override), `.part` publication and the LDREC002 / network v6 formats. Add a portable regression for native-style capture, cursor updates without fresh video, geometry changes, guard refusal and timeline reconstruction. Pascal/LCL execution not verified.

## 0.3.7 (development)

- Add the portable `lazdesk.recording.timeline` metadata index (up to one million events, 12 display categories, 512 time bins per track, stable file order and binary-search prefix). No changes to LDREC001/002, recording interfaces or network protocol.
- Upgrade `recording_viewer.lpi/.lpr` with an overview of all tracks, playhead, type filters, a paged played/all-events table, selection details and double-click seek, previous-time / next-event navigation and 0.25x to 4x playback. Seek shows the full recording prefix; same-timestamp steps preserve file order. Key/text/receipt/marker detail is hidden until explicitly revealed.
- Replace `session_capture.lpi/.lpr` with an interactive LCL simulated desktop. Drag the demo window, click its counter, show a context menu, scroll, type Unicode, add markers, and record independent cursor/input/result tracks. JPEG Pascal, RAW and RLE; optional deltas and 2 s full refresh; keyboard/text opt-in; no native capture, injection, network or global input hooks in this GUI. Keep the native/console example as `session_capture_cli.lpi/.lpr`. Preserve `.part` publication rules.
- Add core regression scenarios for event classification, tied timestamps, legacy and independent fixture indices. Static project checks, 10 Python inspector tests and 23 C logind assertions pass. Pascal compilation and LCL execution not performed (compiler/IDE absent).

## 0.3.6 (development)

- Preserve the exact structural rejection reason, block ordinal and byte offset after a failed recording index. Expose optional `ILdRecordingDiagnostics` and display the detail in the viewer. Keep strict end-marker, sequence and authentication checks and both recording formats unchanged.
- `session_capture` and `preview_record` now publish the requested `.ldrec` only after successful `Finish` and closing the writer; an interrupted run leaves a `.part` file. No automatic repair or acceptance of unfinalized recordings.
- Add independent read-only `tools/inspect_recording.py` for clear files and 10 Python inspector regression tests, plus Pascal diagnostic and independent fixture playback tests. Python tests and source checks pass; Pascal runtime unverified.

## 0.3.5 (development)

- Default to `LDREC002`: typed, monotonically timestamped frames, deltas, cursor snapshots, optional mouse/key/Unicode input and receipts, display layout, desktop epoch and marker records. Explicit finish includes duration; preserve per-block authenticated protection. Read LDREC001; explicit legacy writer remains available. No network protocol change.
- Add typed session recording interfaces, streaming capture compatibility, a playback state machine and a bounded in-memory keyframe index with authenticated block ordinal and cursor/layout restoration. Move shared input/receipt/layout serializers to the portable serialization unit, keeping protocol wrappers and byte layout unchanged.
- Add `session_capture.lpi/.lpr` (native or synthetic, portable JPEG, optional sparse deltas and synthetic events) and upgrade `recording_viewer.lpi/.lpr` with timestamps, timeline, cursor toggle and optional event log. Input recording is opt-in; playback never injects actions. The real remote session is not automatically recorded in this tranche.
- Add core and AES-GCM regression scenarios, format specification and independent Python sample generator. Structural checks and the 23 C logind assertions pass; Pascal/IDE runtime tests remain unexecuted.

## 0.3.4 (development)

- Fix `TLdView.SetViewport` parameter name collision with inherited `Enabled`; use `AEnabled` in the declaration and implementation. No positional API or wire changes.
- Provide 13 standalone Lazarus example projects (one `.lpi` and `.lpr` each), including local processing, portable JPEG, differential reconstruction, simultaneous preview/record, offline player, shared viewports, in-memory session with fake input, encrypted recordings, synthetic network share and headless snapshot over WS/WSS/OpenDirect.
- Add separate example project unit-output paths, minimal package dependencies, `examples-ide` and `examples-smoke` build targets, and the French IDE recipe in `examples/README.md`. The previous embedding helper remains a unit, not an executable.
- Static project/dependency checks and existing 23 native Linux assertions passed. Pascal compilation and execution remain unverified (FPC/Lazarus unavailable). No P2 or protocol work in this tranche.

## 0.3.3 (development)

- Add capture-layout capability, signed desktop bounds, bounded wire layout descriptions and epoch-aware geometry validation. Windows/X11 describe only authorized monitors; macOS remains single-display and Wayland opaque.
- Add shared LCL source views, cropped painting including Windows DIB, selected-display fusion, pointer mapping, detached windows and independent F11 fullscreen in the reference viewer. No additional capture or decoder, no per-display streaming.
- Add synthetic-dual source and layout/session/mismatch regression tests. Protocol v6 (`lazdesk-6`); recording and logind bridge ABI unchanged. Native logind and static checks pass; Pascal and widgetset execution not performed.

## 0.3.2 (development)

- Add an FCL JPEG encoder with auto TurboJPEG fallback, explicit Pascal/native selection and software region workers. Keep the existing JPEG wire codec and decoder fallback.
- Add optional desktop revisions and video epochs, drain obsolete fragmented transfers without reauthorizing input, require a new full frame on geometry changes and temporarily unavailable capture.
- Preserve monitor identity on Windows/X11 resolution changes and fall back from native DXGI failure to GDI in auto mode. Native resources remain on their owner thread; actual platform tests pending.
- Protocol v5 (`lazdesk-5`); recording and logind bridge ABI unchanged. Add forced software JPEG and desktop recovery regression tests. Static checks and native logind tests pass; Pascal compilation and execution not performed.

## 0.3.1 (development)

- Restore a worker-owned canonical surface and two-slot immutable snapshot pool. Validate entire patch batches before writing; reuse dirty row spans only when no other reader retains the slot.
- Add optional damage-aware `ILdFrameUpdateSink` and bounded `TLdPresentationQueue`. Coalesce pending snapshots and cursor positions; acknowledge decoded snapshots before presentation in the opt-in mode used by the viewer.
- Persistent Windows DIB, portable raw bitmap imports and patch-sized updates, region and cursor invalidation. Preserve slow compatibility import and synchronous presentation switches for diagnosis.
- Add standalone request-driven capture worker with factory/capture/close on the same thread; opt-in synthetic server mode and synthetic local preview. Native remote context remains owner-thread only.
- Add portable pool, atomic patch, presentation queue, early ACK and capture-thread affinity tests. Protocol v4, recording format and bridge ABI unchanged. Static checks and native C tests pass; Pascal and graphical execution not performed.

## 0.3.0 (development)

- Add an optional versioned tile cache in the encode worker: cache immutable independent patches, select by each peer's acknowledged sequence, share identical variants, reset on quality change, refresh static desktops for input freshness. Enabled in reference server with asynchronous delta encoding; H.264 unchanged.
- Add `ILdRegionEncoder` and persistent JPEG region workers, each with its own native handle; use direct rectangular reads instead of per-region pixel copies. CLI options `--jpeg-threads`, `--tile-size`, `--no-tile-cache`.
- Add bounded video fragmentation for large full frames and deltas, three fragment credits in flight, strict sequence/offset validation and final logical FrameAck/Nack. One logical update in flight remains. Full encoded body bound 128 MiB + 35; physical messages remain bounded at 8 MiB.
- Protocol v4 (`lazdesk-4`), recording unchanged. Add deterministic cache, fragment/backpressure, large RAW memory session and JPEG pool regression tests. Native logind C tests pass; Pascal compilation and execution not performed.

## 0.2.9 (development)

- Add optional single-job encode/decode workers; enable in reference applications. Keep native capture and GUI presentation on their owner threads.
- Add bounded client send FIFO, numbered Unicode requests and partial receipts, last-request deduplication, non-fatal native input errors, modifier and release recovery.
- Add video NACK and full-frame recovery; allow cursor publication while a frame is pending.
- Poll asynchronous clipboard reads with a deadline and optional native cancellation. No automatic clipboard synchronization yet.
- Wire protocol v3, WebSocket lazdesk-3. Recording format unchanged. Pascal compilation and execution remain pending.

## 0.2.8 (development)

- Keep reliable control replies in a bounded FIFO when the transport is temporarily busy/full. Do not close a session for a transient heartbeat/Accepted/clipboard reply enqueue failure. Process queued acknowledgements before evaluating receive/frame deadlines. Release held input and suspend new input after a stale ACK, resuming only after a fresh ACK. Retain finite communication deadlines and permission/desktop checks.
- Increase bounded WebSocket/OpenDirect receive capacity for input bursts. Preserve the first queue/transport closure reason with optional `ILdTransportDiagnostics`; report session send and input failure categories without logging payloads. Extend `ILdMailbox` with closure diagnostics (new interface ID).
- Restore the original LazDesk Unicode keyboard approach in the viewer: use LCL `OnUTF8KeyPress`, decode validated scalar values to existing `ikText` messages; keep shortcut and special-key down/up events and an explicit remote virtual-key mode. Suspend session-injected modifiers during native text injection where appropriate. No wire or recording format change.
- Add Unicode validation, control-queue retry/ordering, stale input and real WebSocket burst regression scenarios. Structural checks pass; Pascal compilation and native/GUI/network execution remain pending.

## 0.2.7 (development)

- Allow explicit cleartext WebSocket on any supported bind or host address, including non-loopback and wildcard listeners. Keep the same default bind (`127.0.0.1`) in both modes, and TLS enabled by default. No certificate required with `--no-tls`.
- Remove the extra view-only restriction when combining `--no-tls` and `--allow-unverified-session`. Explicit permissions, token authentication, local consent, native guard policy and OpenDirect encryption remain unchanged.
- Update viewer/CLI warnings and documentation. Test loopback and wildcard WS with synthetic video, optional real LAN host, mock input/clipboard and explicit guard denial. Pascal execution remains to be validated. No protocol or native bridge change.

## 0.2.6 (development)

- Preserve mORMot2 TCP/TLS/HTTP upgrade failure details in the WebSocket adapter and viewer. Report connection endpoint and session rejection reasons locally without logging credentials.
- Windows: explicitly choose OpenSSL when a CA file is configured, because SChannel client verification uses Windows trust stores. Do not disable certificate validation; fail with an actionable message when OpenSSL is unavailable. This choice affects the process-global mORMot2 TLS factory.
- Add portable rejection diagnostics tests and an optional verified TLS WebSocket integration test. Pascal compilation and runtime tests remain pending. No protocol, session guard or recording format change.

## 0.2.5 (development)

- Accept explicit `--allow-unverified-session` for authenticated TLS and OpenDirect sessions, including explicitly granted input/clipboard rights. Use one policy during startup, tunnel rendezvous and active sharing. Unverified cleartext tests remain loopback/view-only.
- Keep the guard, detected denial/revocation and loss of a previously verified native session fail-closed. A missing X11 connection identity remains a native denial, not an unverified logind session. Warn before local consent; keep secrets, transport security and permissions unchanged.
- Extend portable and OpenDirect tests for unavailable verification and explicit revocation. No bridge ABI, protocol or recording changes.

## 0.2.4 (development)

- Linux: add explicit `--no-session-guard` / `TLdCaptureOptions.DisableSessionGuard` for supervised tests, including TLS and OpenDirect. Skip logind bridge loading and polling only; preserve native connection/topology/portal checks and all transport, permission and local consent checks. Default remains strict; no combination with `--allow-unverified-session`.
- Document XRDP/logind metadata diagnostics and extend the Xvfb test for the explicit override and sticky X11 connection revocation. Protocol, bridge ABI and recording format unchanged.

## 0.2.3 (development)

- Linux: resolve an X11 graphical session via PID, validated XDG_SESSION_ID, or UID + actual X11 display. Require a unique matching graphical user session for the fallback, regardless of lock/activity, and keep Active/LockedHint/State checks.
- Bind the guard to XDisplayString and the X11 connection generation; pin the logind session ID and creation timestamp. Reject a changed or unverifiable session after verification. Wayland remains PID-bound.
- Extend the bridge ABI additively with backend-aware open and diagnostic poll functions. Rebuild the bridge and server; protocol and recording formats unchanged.
- Add native C regression tests (`python tools/build.py session`) and document IDE/local and tunnel testing. Native tests passed; Pascal and real RDP integration remain to validate.

## 0.2.2 (development)

- Add an authenticated mORMot2 SOA WebSocket relay and a one-shot OpenDirect rendezvous client/agent; no local TCP listeners or forwarding sockets on either endpoint.
- Add `--relay` / `--relay-port` to the existing server and an OpenDirect mode to the existing LCL viewer. Preserve consent, native desktop guard, per-feature permissions and LazDesk v2 token authentication. Reject unverified-session/cleartext overrides in tunnel mode.
- Use separate relay and end-to-end secrets, ECDHE/AES-GCM, bounded rendezvous, explicit prepare/accept/commit/rollback and callback lifetime management. No automatic resumption.
- Extract `OpenDirectTransport` from the embedding example and check both forwarding ports; close the receive mailbox on transport closure. Add real-WebSocket integration test (`tools/build.py tunnel`), relay project/build target and `docs/TUNNEL.md`.
- Source checks passed; Pascal compilation and integration tests remain to run. Protocol and recording formats unchanged.

## 0.2.1 (development)

- Linux: keep XRandR/XFixes loaded for the lifetime of the shared X11 session; close the display before unloading extension libraries. Cache the XFixes availability per connection generation.
- Linux: the logind bridge build defaults to the server executable directory; show a specific guard diagnostic when verification is unavailable. Preserve explicit, loopback-only view-only testing and fail-closed default.
- Server: scope managed resources to `RunServer` rather than program-global interface variables. Preserve the existing CLI and protocol v2.
- Reformat the Pascal units, programs, include, native C/C++/Objective-C bridges and Python tools. Preserve code tokens during the formatting pass, and keep names, API contracts and conditional compilation symbols unchanged except for the explicit diagnostic/lifetime additions.
- Add X11 lifetime regression test (`python tools/build.py x11`, isolated Xvfb). Native C reproducer and bridge smoke test passed; Pascal compilation still pending.

## 0.2.0 (development)

- Fix reserved Pascal unit-name component `file` by renaming to `lazdesk.renderer.ppm`; rename viewer's clipboard local `Text` to `ClipValue`.
- Explicit authenticated, unencrypted WebSocket test mode restricted to IPv4 loopback (`--no-tls` / viewer checkbox); TLS remains default.
- Add injectable desktop guard, native WTS/desktop checks on Windows, logind bridge on Linux, sticky revocation and topology checks. Unverified OS sessions are refused by default.
- Protocol v2 / WebSocket `lazdesk-2`: bounded media deltas, per-viewer ACK base, full-frame fallback, periodic refresh, separate cursor messages, input tied to acknowledged frame sequence. Recording format unchanged.
- Isolate GDI/DXGI capture state and Windows cursor/mouse state per instance; retain explicit exclusivity for legacy Linux/macOS native state and physical input.
- Optional adaptive FPS / JPEG quality policy and server traffic counters.
- Add tests for deltas, cursor, slow client resync, revoked guard, adaptive policy and actual cleartext loopback WS. Pascal tests not run in delivery environment.

## 0.1.0

Initial fork and independent typed layers.

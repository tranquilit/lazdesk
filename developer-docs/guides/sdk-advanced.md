# Advanced SDK integration examples

These projects are intended as starting points for an existing Lazarus/FPC host. They exercise the real SDK contracts, but they are not production applications or an independent security audit. They use synthetic pixels or explicitly selected recording files; none performs real native keyboard/mouse injection. See the [SDK guide](sdk.md) for current ownership and failure contracts. The complete project is required to build the linked sources.

## Graphical laboratory: one capture, three views

Open [sdk_lab.lpi](../assets/examples/sdk_lab.lpi) ([source](../assets/examples/sdk_lab.lpr)). No relay, socket or native backend is needed. It uses `LazDeskSDK`, `LazDeskLCL`, `LazDeskCodecs` and their dependencies.

1. Wait until the initial synthetic dual-display sample is prepared. The left pane is an SDK-managed preview at 5 FPS.
2. Start sharing; enable Viewer A and Viewer B. Each viewer has its own `ILdConnection` and protocol session over a memory pair. Only view permission is granted.
3. Change the local monitor selector. Until Apply, the two remote panes still use the previous share selection. Apply updates selection, JPEG quality and maximum stream FPS via `ConfigureLive`; `lsAgain` is retried in the owner-thread timer, not in a busy loop.
4. Pause and resume the share. Remove either viewer; the other remains independently connected. Disable the local preview to stop its acquisition demand.
5. Start an independent recording in an unused path. Stop the network share; the recording and preview may remain active. Stop recording to finalize and rename `.part`.

The status line reports acquisitions, full/delta messages and the shared retained-payload budget. The in-memory transport is bounded by its own queues; the shared budget is not a total process memory limit. The JPEG encoder is explicitly Pascal; native libraries are not required for this particular scenario. `TLdViewer.Step` drives reception and presentation on the GUI thread. All view controls outlive their respective SDK sinks.

## Full network host with live controls

[sdk_host.lpi](../assets/examples/sdk_host.lpi) ([source](../assets/examples/sdk_host.lpr)) adds real asynchronous OpenDirect invitations to the same basic interaction. Start with `sdk_host synthetic-dual relay-host relay-port`. A native backend is optional and requires local consent. Configure the environment credentials as described below. An authorized host must deliver the public session ID and distinct credentials securely; do not send them to an untrusted relay log. The demo supports one *pending invitation* at a time and several admitted peers. Select an admitted peer in the peer list to remove that peer. The Apply button changes screen, FPS and quality; it does not recreate the server. Cancel only affects a pending admission; stopping sharing removes all peers but not independent recording. The same demo uses a single host-supplied token/secret for its invitations: for a production workflow provision fresh independent credentials per approved rendezvous and implement host-specific authorization. See the prior [certificate guide](tunnel-certificates.md).

## Custom asynchronous admission

[sdk_admissions.lpi](../assets/examples/sdk_admissions.lpi) ([source](../assets/examples/sdk_admissions.lpr)) contains `TDelayedAttempt`, a minimal owner-thread implementation of `ILdConnectionAttempt`. The delay represents a fictional host invitation service, not a network timeout. It demonstrates:

- `Sharing.QueueConnection` and `Viewer.BeginConnect`, with one-shot transfer of the connection.
- A cancelled pending attempt that closes only its own channel; draining the result with `TakeAdmission`.
- Separate `AdmissionID` and `PeerID`, followed by explicit verification of application authentication.
- Capacity rejection of a different connection without disturbing the already authenticated peer.
- Cancellation of an attempt after transfer without closing the live connection.

Run without arguments. The program has finite polling deadlines and returns nonzero on failure. In an actual host, implement an absolute admission deadline, authenticate the requesting identity before opening a channel, and cap work *before* allocating transport resources. Do not wrap the same live transport into two ownership objects. The demo is part of `python tools/build.py examples-smoke`.

## Host-owned OpenDirect

[embedded_opendirect.lpi](../assets/examples/embedded_opendirect.lpi) ([source](../assets/examples/embedded_opendirect.lpr)) uses [direct_embedding.pas](../assets/examples/direct_embedding.pas). The executable creates a host `TRestHttpClientWebsockets` outside of the SDK and resolves the relay service. In an existing application, reuse the already authenticated REST client and resolved `ITunnelOpen` instead of this bootstrap. The example uses the standard LazDesk relay; a custom relay must offer compatible prepare/accept/commit/rollback and callback semantics.

Use a relay instance authorized for testing. Set `LAZDESK_RELAY_SECRET` and `LAZDESK_TUNNEL_SECRET` to independent, securely generated 64-character hexadecimal values on both endpoints. Set `LAZDESK_DEMO_TOKEN` to a separate securely provisioned 32–256 byte secret. Optional signing identities/pinned peer certificates use the same environment variables as the [certificate guide](tunnel-certificates.md). Do not use the literal fixture tokens from in-memory examples.

```text
embedded_opendirect agent 127.0.0.1 8444
embedded_opendirect console 127.0.0.1 8444 SESSION_ID snapshot.ppm
```

The agent prints the public routing ID; substitute it on the console. Both use RLE and synthetic data; the console exports one received image. The helper is deliberately an example-local class, not a new SDK API:

```pascal
// Host creates/registers a fresh role-specific TTunnelLocal with the relay.
Connection := OpenEmbeddedConnection(Tunnel, SessionID, Relay, TunnelSecret,
  SignCert, VerifyCert, Budget);
Require(Sharing.TryAddConnection(Connection, PeerID), 'Admit channel');
Connection := nil;
```

The console uses `Viewer.Connect(Connection, Token)`. The helper retains the `ITunnelTransmit` callback and `ITunnelOpen` relay for the logical channel, performs the synchronous OpenDirect handshake, and commits the registered session. On close, it closes the endpoint and rolls back that channel, without destroying the host's WebSocket. The executable verifies `WebSocketsConnected` and makes an actual `TunnelInfo` call after the SDK closes the channel. The host retains the WebSocket and callback through its own cleanup. Never free a `TTunnelLocal` manually while interface references exist. Failed handshakes must not downgrade certificate verification. Keep the host networking owner/thread contract: the demo's handshake and SOA calls can block, so do not call it directly from a GUI timer. `StartOpenDirect` is still the SDK option when a dedicated connection is acceptable. A production asynchronous host integration should create its own attempt/worker and manage callback draining on its network owner thread.

## Incremental recording index and seeking

[Project](../assets/examples/sdk_recording_index.lpi) · [source](../assets/examples/sdk_recording_index.lpr). Create an unencrypted LDREC002 recording using `sdk_lab`, `preview_record` or `recorded_session`, then run:

```text
sdk_recording_index session.ldrec 1000 frame.ppm
```

Select a timestamp within the recording duration after its first frame and a fresh output filename. The program opens the reader, obtains `ILdRecordingIndex`, processes up to 64 events per iteration, reports byte progress, then seeks with `TLdRecordingPlayback`. It does not concurrently read/play during the index scan. A GUI may schedule one batch per timer and call `CancelIndex` to abort. Event-count bounds are not hard time bounds for disk I/O or large records. Recorded input is never injected. The demo opens cleartext recordings and writes a cleartext PPM; do not export sensitive real desktop data into an untrusted folder.

## Reference programs and remaining boundaries

The reference server uses `CreateNativeDesktopServices` for authorized physical desktops, SDK sharing configuration and admission, with a custom JPEG recorder retained for explicit codec choice/queue telemetry. Synthetic server mode refuses native input and clipboard. The client uses SDK connection states and separate Poll/Present timers, with managed recording and clipboard synchronization. The relay is transport-only and does not need the sharing/viewer SDK. `server_gui`, `session_capture`, `session_capture_cli`, codec/delta and playback examples intentionally expose lower-level APIs for cursor/event tracks or custom pipelines; they are not the recommended starting point for ordinary host integration.

The project includes open security and runtime issues (see the existing implementation status): budgets are not process-wide, some native/network shutdown operations may block, source trust and revocation require careful host integration, and file existence checks/renames are not exclusive or race-free. Use trusted, private output directories. No protocol change is introduced by this example refresh. Compile and test all examples on their target platforms before using them in production.

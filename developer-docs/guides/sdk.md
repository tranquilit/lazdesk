# Integrating the LazDesk SDK

`LazDeskSDK` provides owner-thread facades `TLdSharing` and `TLdViewer`. Add the native, codec, network and LCL packages you use, or use `LazDeskFull`. Register backend and codec units in `uses`. A normal integration does not need to own a pipeline, session or tunnel object. The SDK does not authorize capture or remote control on behalf of the local user.

## Choose a starting point

| Project | Scenario |
|---|---|
| `sdk_host.lpi` | LCL preview, monitor selection, apply to sharing, local recording and asynchronous OpenDirect invitations |
| `synthetic_share.lpi` + `remote_snapshot.lpi` | Headless server and client, including certified OpenDirect |
| `shared_preview.lpi` | Two viewers in memory; pending preview, apply, pause, resume and remove peer |
| `applications/server/LazDeskServer.lpi` | Configurable native server with explicit encoders, security and recording |
| `applications/client/LazDeskClient.lpi` | Full graphical viewer, detached displays, remote control, clipboard, recording |

`server_gui` remains an advanced lower-level composition example, not the recommended starting point for SDK users.

## Host: create a single authorized context

```pascal
uses lazdesk.core, lazdesk.capture, lazdesk.capture.selection,
  lazdesk.settings, lazdesk.sharing, lazdesk.desktop.worker,
  lazdesk.platform.native, lazdesk.codec.jpeg, lazdesk.security,
  lazdesk.renderer.lcl;

// After explicit local consent. View is a host-owned TLdView.
Options := DefaultSharingOptions(ppBalanced);
Options.Capture.Backend := 'auto';
Options.Capture.Monitor := 0;
Options.Capture.AllowInput := False;
Options.Capture.SeparateCursor := False;
Sharing := TLdSharing.Create(Options);
Preview := Sharing.CreatePreview(CreateLclRenderer(View));
```

If native control, cursor, or clipboard are required, use the same authorized desktop context for all services:

```pascal
Options.Capture.AllowInput := True; // only if explicitly approved
Options.Capture.SeparateCursor := True;
// NeedClipboard=True, Worker=True, AllowUnverified=False.
// Worker currently supports GDI/DXGI and X11, not Wayland/macOS.
Services := CreateNativeDesktopServices(Options.Capture, True, True, False);
Sharing := TLdSharing.Create(Services, Options, True); // owns Capture.Close
Services := Default(TLdDesktopServices); // release extra references
Preview := Sharing.CreatePreview(CreateLclRenderer(View));
```

`Worker=False` keeps the services on the caller's thread. No worker is required for synthetic capture. Worker mode does not guarantee bounded native calls or bounded teardown. `AllowUnverified` is an explicit unsupported-guard exception, not authorization to capture a denied desktop. Keep both native and SDK flags consistent; default False.

In the owner-thread timer, call `Sharing.Step` and inspect its status. `lsOk`, `lsAgain` and `lsFull` are ordinary progress/idle/backpressure results. Other statuses need inspection of `LastError` and `State`. Capture revocation is terminal. A server error may leave the preview usable. To start sharing, first wait for `Sharing.Prepare = lsOk` (it requests a capture on `lsAgain`); report other results. Do not busy-wait in a GUI. Then, on the explicit user action:

```pascal
Rights := [lpView];
Sharing.StartDesktopSharing(CreateTokenAuthenticator(Token, Rights),
  CreateFixedAuthorization(Rights));
```

`Token` is a securely provisioned 32–256 byte application token, not a relay secret. Use `RandomToken` from `lazdesk.security.mormot` for new tokens. Expand `Rights` and the authorization policy only for approved features. A native input/clipboard service does not automatically grant remote access. The SDK may be started with an explicit encoder using `StartConfiguredSharing` (codec must match `Options.Codec`). `TileSize=0` uses the default 256; otherwise 64–1024 pixels. Set diagnostic and peer events after starting the server and before admissions. Callbacks are owner-thread, read-only; defer mutations until after the callback returns.

## Managed preview

Use `Sharing.Layout(Layout)` to obtain physical IDs after an acquisition. Avoid requesting layouts every idle tick (it can request a new acquisition when the cache is stale). A managed preview handle is owned by the facade; never destroy its render target before removing the preview.

```pascal
Pending := Default(TLdShareOptions);
Pending.Kind := skDisplay;
Pending.DisplayID := DisplayID;
Pending.MaxWidth := 640;
Pending.MaxHeight := 360;
Require(Sharing.ConfigurePreview(Preview, Pending), 'Preview');
// Apply to remote viewers only on user confirmation.
Pending.MaxWidth := 1920;
Pending.MaxHeight := 1080;
Require(Sharing.ConfigureShare(Pending), 'Apply share');
```

`ConfigurePreview` applies only to a managed preview; `NewPreview` is the pull-reader API. `SetPreviewFPS` takes 1–60; `EnablePreview(False)` clears the compatible sink and removes its capture demand. `RefreshPreview` resets presentation after an externally cleared view. `RemovePreview` closes the reader and releases the sink. For `lsAgain`, preserve requested options and retry after acquisition; do not loop on invalid geometry or denied access. Live selection changes do not disconnect authenticated peers; protocol 9 abandons the unsent part of an old transfer, not data already accepted by transport.

## Certified OpenDirect: no application-owned tunnel objects

`StartOpenDirect` creates the tunnel and performs network I/O on its own worker. Provide the independent relay and tunnel secrets and the local `ICryptCert` signing identity and trusted public peer certificate. Secrets must be 64 hexadecimal characters. Refer to [certificates](tunnel-certificates.md) for trusted provisioning. Do not mutate or concurrently use certificate objects while the handshake runs.

Agent, once sharing has started:

```pascal
Invite := StartOpenDirect(Host, Port, RelaySecret, TunnelSecret, True, 0,
  SignCert, VerifyCert, Budget); // Budget may be nil
Require(Sharing.QueueConnection(Invite as ILdConnectionAttempt, AdmissionID),
  'Queue invitation');
```

Continue `Sharing.Step` in the owner thread. Once `Invite.Session` is nonzero, send that identifier to the expected console over the host's authenticated invitation channel. Keep the token and secrets confidential; do not rely on the session ID as proof of identity. Then collect the terminal result:

```pascal
if Sharing.TakeAdmission(AdmissionID, Admission) then
begin
  Invite := nil;
  if Admission.Status = lsOk then
    PeerID := Admission.PeerID // transport attached, not yet authenticated
  else
    ShowError(Admission.Diagnostic); // host-specific UI
end;
```

`GetAdmission` is a non-consuming read, with `Status=lsAgain` while pending. `TakeAdmission` removes a terminal result, including failure or cancellation. The bounded table holds at most 32 entries including uncollected results; always collect them. `AdmissionID` identifies the invitation, `PeerID` identifies an admitted transport in the current share. Inspect `GetPeerInfo(PeerID, Info)` (`ssActive` means authenticated), `Peers`, `ClientCount` and `Stats`. Call `CancelAdmission` for pending invitations; `RemovePeer` for attached clients. `StopSharing` cancels pending invitations, invalidates uncollected successful admissions and closes all attached sessions, without stopping independent local preview/recording. Do not attach the same connection/transport twice, including via different wrappers.

The `ILdConnectionAttempt` contract transfers a connection only once. After a successful queue, the SDK owns cancellation; keep `Invite` only to read its session ID. Do not call the legacy `Invite.Connection` accessor or externally cancel a queued attempt. `OwnConnectionAttempt(OwnTransport(Transport))` adapts an already-connected transport or compatible pending buffered connection. Existing synchronous `OwnOpenDirect`/`TryAddConnection`/`Connect` remain supported. Closing a worker can still wait for a synchronous network API; this is not a hard real-time cancellation guarantee.

## Console / viewer

```pascal
ViewerOptions := DefaultViewerOptions;
ViewerOptions.Requested := [lpView]; // explicitly request other authorized rights
Viewer := TLdViewer.Create(CreateLclRenderer(RemoteView), ViewerOptions);
Invite := StartOpenDirect(Host, Port, RelaySecret, TunnelSecret, False,
  SessionID, SignCert, VerifyCert, Budget);
Require(Viewer.BeginConnect(Invite as ILdConnectionAttempt, Token), 'Connect');
Invite := nil; // Viewer retains the attempt
```

Call `Viewer.Step` on a timer; `lsAgain` is normal while the rendezvous is pending. `ConnectionState` is `vsConnecting`, `vsAuthenticating`, `vsConnected` or `vsDisconnected`; use it instead of treating transport admission as application authentication. If separate presentation is desired, call `Poll` and `Present` at different timer cadences on the same thread, not concurrently. `PresentMaxFPS=0` presents during Poll; positive values enable deferred presentation. Do not call underlying `Session.Poll` as well. On failure inspect `LastError` and stop the timer or disconnect. `Disconnect` closes the owned connection and cancels pending rendezvous. `Permissions`, `ControlEnabled`, `DesktopEpoch`, `DisplayLayout`, `Stats` and `PresentationStats` are available without accessing `Session`.

For clipboard text, either use the manual request/reply API or, after admission and before *any* manual clipboard request, call `Viewer.EnableClipboardSync(LocalClipboard, [csToRemote,csFromRemote], 500)`. `Poll` drives synchronization. Rights remain enforced by the remote server; directions are explicit. Manual requests return `lsDenied` while sync is active. There is no hot detach of sync in this version; disconnect to switch mode. Do not sync passwords or sensitive data without explicit consent. Native LCL clipboard objects belong to the GUI thread.

## Three recording modes

Use a new host-controlled file path; no overwrite is intended. `DefaultRecordingOptions` uses JPEG quality 80, asynchronous recording, differential frames and no input tracks. `Quality=0` for raw/RLE. H264 recording is unsupported. Async defaults: 256 jobs and 128 MiB; shared budgets count retained jobs, not all process memory. Recordings must be explicitly authorized, and input tracks enabled only when required. For encrypted recording provide a suitable `ILdProtector` and `FileContext` using the existing recording security contracts.

```pascal
RO := DefaultRecordingOptions;
// 1. Independent local capture, even with no peers.
Sharing.StartRecordingFile(LocalPath, RO, 10, Pending);
// 2. Shared stream, while peers need images; optional authorized event tracks.
Sharing.StartSessionRecordingFile(SessionPath, RO);
// 3. Received decoded frames at the console.
Viewer.StartRecordingFile(ViewerPath, RO);
```

These are alternative or independent destinations; use distinct paths. Local recording rejects input tracks and network reuse. `RO.ReuseNetworkFull=True` is meaningful only on the server session recording and can change recorded quality; compatible complete frames only. Viewer recording rejects network reuse. `StartRecording(Recorder, FPS, Selection)` / `StartSessionRecording(Recorder)` / `Viewer.StartRecording(Recorder)` accept custom recorders and own their finalization after successful attachment. The legacy `Viewer.SetRecorder` remains borrowed and must be detached/finalized by its caller.

Check `RecordingStatus` / `SessionRecordingStatus` and the result of `StopRecording` / `StopSessionRecording`. The SDK finalizes its managed recorders on the relevant shutdown, including disconnect; a failure can leave an incomplete file. A file path check is not an exclusive filesystem create operation or atomic publication. In production record to a unique private temporary path, check finalization, then publish using a host-controlled no-overwrite rename. Do not claim a partial file is valid. Independent recording survives `StopSharing`; `StopCapture` finishes it as well. Recording errors are recoverable where the session remains healthy, but security revocation still stops capture.

## Shutdown and ownership

Disable timers/new invites; `Viewer.Disconnect` or free the viewer; stop sharing and check recorder statuses; stop independent recording; remove previews and free `Sharing`; release external interface references; then destroy visual controls. The `Create(Options)` constructor owns capture, `Create(Services, Options, True)` owns `Capture.Close`, and the explicit-source/legacy constructors leave source ownership to the caller unless `OwnSource=True`. Do not reuse a source or connection after transfer/close. `StopCapture` is terminal. Native operations and worker teardown may still block. Keep all SDK methods on the owner thread except the documented thread-safe revocation signal. See [threading](../technical/threading.md).

## Live configuration without reconnecting

Read `LiveOptions` to preserve fields not being changed. Prepare layout first, then edit the selection (display ID or region), stream, capture cap and peer limit together:

```pascal
Live := Sharing.LiveOptions;
Live.Selection.Kind := skDisplay;
Live.Selection.DisplayID := DisplayID; // ID from the current authorized Layout
Live.Stream.FPS := 10;
Live.Stream.Quality := 75; // for an encoder with quality control
Live.CaptureMaxFPS := 15;
Live.MaxPeers := 4;
S := Sharing.ConfigureLive(Live);
case S of
  lsOk: ; // new settings applied; peers retain their IDs
  lsAgain: ; // retain request and retry in a later owner-thread tick
else
  // Show StatusText(S) and Sharing.LastError; do not loop on invalid settings.
end;
```

This applies to a configured facade, including the explicit-source overload. Do not call it from callbacks or another thread. Missing samples or a busy encoder may produce `lsAgain` before changes. A limit below the current number of peers is rejected, not an eviction. A cadence-only change does not cause a video epoch. Geometry and encoding changes invalidate the old video base. Under unexpected failure during commit, the share is stopped; it is not a rollback guarantee for arbitrary custom components. As before, actual geometry/authorization are rechecked before publication. Source, codec, trust and worker changes require a new context.

## Active probes and shared resource accounting

```pascal
CaptureProbe := ProbeCapture(Options.Capture, True);
CodecProbe := ProbeCodec(Options.Codec, Options.Stream.Quality);
// Check Status, Diagnostic and actual Capabilities before offering a choice.
Budget := CreateQueueBudget(128 * 1024 * 1024);
Options.ResourceBudget := Budget;
Sharing := TLdSharing.Create(Options);
```

The capture probe opens/closes a real source; it may prompt for permission, block, or conflict with an exclusive native backend. Call before opening the real context, not on every timer tick. `TestFrame=True` performs one acquisition; `lsAgain` is not proof of missing support. A codec probe uses a synthetic 64x64 image for encode/decode, not a benchmark. Registered factories and active probes answer different questions. Pass the same budget to optional surface storage, OpenDirect and asynchronous recorders if these components should share accounting; this is not an allocation limit for the entire process.

## Optional read-only multi-display routing (0.6.3)

List physical monitor IDs using `CreateNativeDisplays.Displays` and ask the local user which monitors may be captured. Construct the set using only approved IDs. This is currently Windows GDI/DXGI/auto, or an explicitly trusted custom factory. Never use a monitor array index as a physical ID.

```pascal
Options := DefaultSharingOptions(ppBalanced);
Options.Capture.Backend := 'gdi';
Options.Capture.AllowInput := False;
Options.Capture.SeparateCursor := False;
Options.Selection.Kind := skDisplay;
Options.Selection.DisplayID := IDs[0];
Options.Preview := Options.Selection;
Source := CreateNativeDisplayCaptureSet(Options.Capture, IDs);
Sharing := TLdSharing.Create(Source, Options, True);
Require(Sharing.EnableAutomaticDisplays, 'Enable routing');
Preview := Sharing.NewPreview;
Selection := Preview as ILdCaptureSelection;
```

`IDs` is a nonempty `TLdDisplayIDs` of approved physical IDs. `Options` is `TLdSharingOptions`, `Source` and `Preview` are `ILdCapture`, `Selection` is `ILdCaptureSelection`. Use `lazdesk.core`, `lazdesk.capture`, `lazdesk.capture.displays`, `lazdesk.capture.selection`, `lazdesk.platform.native`, `lazdesk.settings`, `lazdesk.sharing`. `NewPreview` returns a pull reader; `CreatePreview(Sink)` instead lets the SDK present it. Pump `Step` on the owner thread.

To change the preview to a currently unopened approved monitor:

```pascal
Require(Sharing.RequestDisplay(NewID), 'Request display');
// Pump Step until a successful acquisition includes NewID.
// Apply before the next Step, otherwise the one-shot source may be closed.
Value := Selection.Options;
Value.Kind := skDisplay;
Value.DisplayID := NewID;
S := Selection.ApplyOptions(Value);
```

`Value` is `TLdShareOptions`. For an applied remote selection, `ConfigureShare(Value)` or `ConfigureLive` requests an unopened layout and returns `lsAgain`; retry between steps after the layout is available. `RequestDisplay(0)` requests the full catalogue. Do not issue it on each timer tick; whole-desktop/region consumers necessarily keep all approved monitors open. The SDK does not automatically add newly plugged monitors. A new approved context is required to expand the catalogue. When an opening fails temporarily, that step is deferred (including remote progress); handle the error, and stop/recreate the context if retries cannot succeed. A permanently denied context must not continue publishing. Physical acquisition and composition are still sequential and CPU-based, and this mode does not support native input, clipboard or cursor services.

See the [routed_preview example](examples.md#automatic-read-only-preview-routing).

## Host session revocation

Retain `Signal := Sharing.Revocation` (`ILdDesktopRevocation` in `lazdesk.desktop`) when creating the SDK. From an OS notification callback, call `Signal.Revoke('Session locked')`; no other SDK method should be called from that callback thread. On Windows, an application that already receives `WM_WTSSESSION_CHANGE` can call `ForwardWindowsSessionChange(Signal, Cardinal(WParam), Cardinal(LParam))` from `lazdesk.platform.native`. Registration/unregistration and delivery are the application's responsibility. Native guard checks are still required. Once observed, revocation invalidates the feed and closes sharing; the signal is never reset on unlock. Start a newly authorized context. It cannot interrupt a native call already in progress or recall data already accepted by the transport. Release the signal reference after unregistering callbacks.


## Advanced examples and host-owned transport

The [advanced integration walkthrough](sdk-advanced.md) covers the self-contained `sdk_lab` graphical project, `sdk_admissions` with a custom one-shot attempt, `embedded_opendirect` for a host-owned SOA WebSocket, and incremental recording indexing. Prefer those projects to manually wiring the low-level sessions unless you need custom pipelines or event tracks.

# Shared capture, preview and live configuration

One physical acquisition can feed a local preview and a single remote server with many independently authenticated peers. No changes to the WebSocket/OpenDirect rendezvous are required. Keep all application-level calls on one owner thread. A native desktop worker may acquire frames internally. Do not call `Next` on the physical capture from any other branch.

## Minimal integration

Link the appropriate native registration unit for native capture. The portable [shared_preview](../assets/examples/shared_preview.lpr) project tests the following flow with two memory transports; [server_gui](../assets/examples/server_gui.lpr) demonstrates LCL, native cursor/input and multiple relay invitations. Both have Lazarus project files.

```pascal
// Source: ILdCapture; Sharing: TLdSharing; Preview: ILdCapture;
// Pending: TLdShareOptions; Selection: ILdCaptureSelection;
// Sample: TLdCaptureSample; Layout: TLdDisplayLayout; PeerID: QWord;
O := DefaultCaptureOptions;
O.Monitor := 0; // entire authorized source, where supported
Source := CreateCapture(O);
Sharing := TLdSharing.Create(Source, 15);
Preview := Sharing.NewPreview;
Selection := Preview as ILdCaptureSelection;
// Owner timer: Sharing.Step; AcquireSample(Preview, Sample);
// Once Sharing.Layout(Layout) = lsOk and the intended display exists:
Pending := Default(TLdShareOptions);
Pending.Kind := skDisplay;
Pending.DisplayID := Layout.Items[0].Id;
Require(Selection.ApplyOptions(Pending), 'Preview');
Require(Sharing.ConfigureShare(Pending), 'Apply');
Sharing.StartSharing(Encoder, Authenticator, Authorization);
// For each already established protected tunnel:
Require(Sharing.TryAddPeer(Tunnel.Transport, PeerID), 'Add peer');
```

Render `Sample.Frame` only on the LCL owner thread. In the timer accept `lsAgain`/`lsFull` as transient; handle actual source and server failure separately. On selection change, only update `Selection.ApplyOptions(Pending)` until the user applies `Sharing.ConfigureShare(Pending)`. Check all return statuses: a missing display or absent fresh sample returns `lsAgain`; never automatically fall back to the full desktop. `MaxWidth`/`MaxHeight` optionally constrain output dimensions. The sample contains its corresponding layout and two revisions.

Keep a mapping from `PeerID` to each `TLdWebSocketTunnel`. On intentional disconnect use `Sharing.RemovePeer(PeerID)` then close/free the tunnel. After a step, `GetPeerInfo` returning false means the server no longer owns that peer. The tunnel owner must still release its object. Rejecting a new peer normally closes its transport; a duplicate submission does not close the original peer. The default peer limit is eight; `SetPeerLimit` changes it before admitting further peers, up to 32. Listener limits can be lower.

## Dynamic video settings

```pascal
Stream := Sharing.Server.StreamOptions;
Stream.FPS := 20;
Stream.Quality := 75; // quality-capable encoder only; 0 = unchanged
Require(Sharing.ConfigureStream(Stream), 'Configure');
Sharing.PauseSharing;
// Keep calling Step and client Poll while paused.
Sharing.ResumeSharing;
```

Retry `ConfigureStream` after a subsequent `Step` when it returns `lsAgain` (worker busy). Configuration replaces the current adaptive rate policy. Tile caching needs an existing asynchronous encoder and damage mode; H264 does not support differential video. Codec/backend changes are not live-negotiated. Protocol v9 cancels the unsent suffix of an incomplete transfer at an epoch change; a fully accepted update still drains its acknowledgement. For immediate cessation of sharing, close/revoke affected sessions; data already delivered cannot be recalled. Do not treat pause as a privacy boundary for committed bytes.

`StopSharing` leaves local capture and preview active. Stop timers before freeing `Sharing`, then release preview references and close the physical source. Explicit source/guard revocation is terminal and requires renewed authorization.

## Lower-level composition

Use `CreateCaptureFeed(Source)`, `TLdPipeline.Create(Source)` and `AddSampleSink(Feed as ILdSampleSink)` to connect one producer. Create independent readers with `NewReader`, or selected captures with `CreateSelectedCapture(Feed, Options)`. Feed the server with the selected capture and leave its guard/revision discovery intact; do not overwrite its guard with the physical guard. For native control use `CreateSelectedInput` and `CreateSelectedCursor`, with explicit consent to control the desktop. They do not sandbox keyboard or clipboard. A separate recorder may take an independent reader/selection or use a pipeline sink with appropriate guard checks.

See the [session API](../reference/session.md), [feed API](../reference/capture.feed.md), [selection API](../reference/capture.selection.md), and [facade API](../reference/sharing.md).

For a host application with an existing GUI and its own tunnel invitations, see [application integration](integration.md). It covers retained interface references, independent preview settings, `TryAddPeer`/`RemovePeer`, and cleanup. For a signed invitation see [OpenDirect certificates](tunnel-certificates.md).

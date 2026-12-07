# Embedding LazDesk in existing applications

For new hosts use the [SDK guide](sdk.md) and `sdk_host.lpi`. This chapter documents advanced/manual composition and legacy ownership patterns; do not combine manual tunnel access with queued SDK admissions.


This tutorial targets a Lazarus/FPC host that already has a GUI, a relay, an authentication mechanism and an invitation workflow. One process shares its desktop and maintains a local preview; another displays it. The source and viewer do not need a local listener when using OpenDirect. The same media/session API works with memory or verified WebSocket transports.

For runnable projects, start with [shared_preview](../assets/examples/shared_preview.lpi) (two memory clients, synthetic source), then [server_gui](../assets/examples/server_gui.lpi) (LCL, preview, recording, native capture/control, relay invitations). For a minimal network source/viewer without LCL, use [synthetic_share](../assets/examples/synthetic_share.lpr) and [remote_snapshot](../assets/examples/remote_snapshot.lpr). This guide provides integration fragments for the host's own form/controller; identifiers such as panel, timer, invitation publication and status labels belong to that host.

## 1. Choose the components and the owner

| Object | Scope | Owner / destruction |
|---|---|---|
| `Source: ILdCapture` | One physical capture | Host holds interface, closes after consumers |
| `Sharing: TLdSharing` | One acquisition and one optional server | Host-owned plain object; Free once timers stop |
| `Preview: ILdCapture` | One selected feed reader | Interface, not native acquisition; close/release independently |
| `PreviewSelection: ILdCaptureSelection` | Preview's current selection | Another reference to Preview |
| `PreviewSink: ILdFrameSink` | LCL rendering adapter | Release before view destruction |
| `TLdView` | One or more views | LCL owner/form; mirrors reference a source view |
| `TLdRemoteServer` | All authenticated viewer sessions | Owned by Sharing; borrowed through `Sharing.Server` |
| `TLdWebSocketTunnel` | One outbound connection and handshake per invitation/viewer | Host owns each object and maps it to the returned peer ID |
| `TLdRemoteClient` | One viewer session | Viewer host owns plain object, frees before tunnel and view |

Use a single owner thread for `Sharing.Step`, configuration, peer mutations and callbacks. The facade is not a GUI and does not create its own session timer. FPC on Unix requires `cthreads` before thread-using units. Native desktop workers are optional and own the physical resources, but session and LCL calls remain on their application owner thread. Avoid recursive timers or `Application.ProcessMessages` inside an operation. See [threading](../technical/threading.md).

## 2. Start the local preview before sharing

For the first test use the portable `synthetic-dual` source: it has two 640×360 displays on a 1280×360 surface, including a negative logical desktop origin. Replace it with `auto` only after the pipeline works. Link `lazdesk.platform.native` for native registration. `Monitor=0` means the complete virtual desktop on Windows/X11, but is platform-specific elsewhere; the selection cannot expose pixels the backend did not capture or the portal did not authorize.

Declare persistent fields in your controller/form rather than local variables:

```pascal
uses
  SysUtils, Forms, Controls, ExtCtrls,
  lazdesk.core, lazdesk.capture, lazdesk.capture.selection,
  lazdesk.sharing, lazdesk.pipeline, lazdesk.renderer.lcl,
  lazdesk.platform.native, lazdesk.codec, lazdesk.codec.jpeg,
  lazdesk.session, lazdesk.security, lazdesk.security.mormot,
  lazdesk.transport, lazdesk.tunnel.websocket,
  mormot.core.base, mormot.crypt.factory, mormot.net.tunnel;

type
  TPeerLink = record
    ID: QWord;
    Tunnel: TLdWebSocketTunnel;
  end;
  // In your form's private section (fields before methods):
  // FSource, FPreview: ILdCapture;
  // FPreviewSelection: ILdCaptureSelection;
  // FSharing: TLdSharing;
  // FView: TLdView;
  // FPreviewSink: ILdFrameSink;
  // FPendingOptions, FAppliedOptions: TLdShareOptions;
  // FPeers: array of TPeerLink;
  // FToken: RawByteString;
```

Initialize once (the panel and timer are assumed to exist, the timer is initially disabled):

```pascal
procedure TMainForm.StartPreview;
var
  O: TLdCaptureOptions;
begin
  O := DefaultCaptureOptions;
  O.Backend := 'synthetic-dual'; // later: auto/gdi/x11 where supported
  O.Monitor := 0;
  O.FPS := 15;
  O.AllowInput := False;
  O.SeparateCursor := False;
  FSource := CreateCapture(O);
  try
    FSharing := TLdSharing.Create(FSource, O.FPS);
    FPreview := FSharing.NewPreview;
    FPreviewSelection := FPreview as ILdCaptureSelection;
    FPendingOptions := Default(TLdShareOptions); // whole captured surface
    FAppliedOptions := FPendingOptions;
    FView := TLdView.Create(Self);
    FView.Parent := PreviewPanel;
    FView.Align := alClient;
    FPreviewSink := CreateLclRenderer(FView);
    CaptureTimer.Interval := 15; // milliseconds, not acquisition FPS
    CaptureTimer.Enabled := True;
  except
    StopPreview;
    raise;
  end;
end;
```

`CreateCapture` constructs a source; it does not automatically send frames to the GUI or peers. `TLdSharing.Create` builds a sample-aware pipeline, feed and independent sharing selection. `NewPreview` returns another reader with its own sequence and configuration. It does not create a second native capture. The `15` passed to the facade is the acquisition target (1–60); a 15 ms timer merely services all operations promptly, with acquisition throttled internally. For native worker use `CreateNativeDesktopWorker` instead of constructing a separate worker for each reader; see [native API](../reference/platform.native.md) and [desktop worker](../reference/desktop.worker.md).

## 3. Service acquisition, preview and peers

An owner timer can call the following method. Disable the timer before freeing any of these objects, and prevent reentry while the callback is running. The host chooses whether a nonfatal preview renderer failure disables only the preview or stops everything. It must not continue showing a stale image after an authorization loss.

```pascal
procedure TMainForm.CaptureTimerTimer(Sender: TObject);
var
  S: TLdStatus;
  Sample: TLdCaptureSample;
begin
  if FSharing = nil then Exit;
  S := FSharing.Step;
  CleanupPeers;
  if not (S in [lsOk, lsAgain, lsFull]) then
  begin
    // Conservative policy: stop on fatal source/server status. A host that
    // wants to keep an authorized preview can check the feed separately.
    StatusLabel.Caption := 'Sharing: ' + StatusText(S);
    StopPreview;
    Exit;
  end;
  if (FPreview = nil) or (FPreviewSink = nil) then Exit;
  S := AcquireSample(FPreview, Sample);
  case S of
    lsOk:
      begin
        S := FPreviewSink.Consume(Sample.Frame);
        if S <> lsOk then StatusLabel.Caption := 'Preview: ' + StatusText(S);
      end;
    lsAgain: ; // no new selected sample yet; don't restart capture
    lsDenied, lsClosed:
      begin
        FView.Clear;
        StopPreview;
      end;
  else
    FView.Clear;
    StatusLabel.Caption := 'Preview selection: ' + StatusText(S);
  end;
end;
```

`AcquireSample` returns a new coherent frame/layout/revision sample; it is not the same as a repeated `Snapshot`. `lsAgain` is expected when a reader has already seen the current feed generation or while capture is pending. A real failure returned by `Sharing.Step` can have destroyed the remote server (`Sharing.Server=nil`), so cleanup must check for that before using the borrowed pointer. `Feed.CheckAccess` is terminal on loss of authorization; never treat `lsDenied` as permission to display the last frame or recreate an unauthorized source in a loop.

Do not call `FSource.Next` or another `Pipeline.Step` from this timer: `Sharing.Step` already owns the single acquisition. Do not separately call `Sharing.Server.Step` either. If you need native control/clipboard/cursor rather than the view-only facade, use the lower-level composition in section 9.

## 4. Change preview options and apply them to all viewers

Read `FSharing.Layout(Layout)` only after a successful acquisition. Populate the display selector with `Layout.Items[I].Name` and keep each `Id`, not its UI index. The UI's first item can represent the complete captured surface. Rebuild the selector on a layout/topology change without automatically exposing a larger area to clients.

```pascal
procedure TMainForm.SelectPreviewDisplay(DisplayID: QWord);
var
  NewOptions: TLdShareOptions;
  S: TLdStatus;
begin
  NewOptions := FPendingOptions;
  NewOptions.Kind := skDisplay;
  NewOptions.DisplayID := DisplayID;
  NewOptions.MaxWidth := 1280;
  NewOptions.MaxHeight := 720; // fit within bounds, no upscale
  S := FPreviewSelection.ApplyOptions(NewOptions);
  if S = lsOk then
  begin
    FPendingOptions := NewOptions;
    FView.Clear; // don't display the previous selection while waiting
  end
  else StatusLabel.Caption := 'Select preview: ' + StatusText(S);
end;

procedure TMainForm.ApplyShareClick(Sender: TObject);
var
  S: TLdStatus;
begin
  S := FSharing.ConfigureShare(FPendingOptions);
  if S = lsOk then FAppliedOptions := FPendingOptions
  else StatusLabel.Caption := 'Apply share: ' + StatusText(S);
end;
```

For whole surface set `Kind := skEntireDesktop`; for a region set `Kind := skRegion` and `Region.X/Y/W/H` in **captured pixels**, not signed logical desktop coordinates. `MaxWidth/Height=0` means no constraint on that dimension. `ApplyOptions` validates against a fresh authorized sample; `lsAgain` means the intended display/sample is not available. Retry only after a subsequent step and confirm the intended display still exists. Do not replace a failed display selection with `skEntireDesktop` without explicit consent. Cancelling preview edits means applying `FAppliedOptions` to the preview reader, not to the server.

The selected capture increments its share revision. The server detects it during `Step`, starts a protocol v9 desktop epoch and publishes a new layout/full frame. Both sessions and tunnels remain authenticated. All peers of one server see the same applied selection. Protocol v9 abandons the unsent suffix of a partial video transfer. A fully accepted transfer still drains its final acknowledgement. Close/revoke affected peers to stop further publication. The old pixels already received cannot be recalled.

## 5. Start and configure the remote server

Create a fresh token only after explicit local consent. This read-only version does not expose keyboard or clipboard. The two sides must choose the same codec.

```pascal
procedure TMainForm.StartSharing;
begin
  Require(FSharing.ConfigureShare(FAppliedOptions), 'Initial selection');
  FToken := RandomToken;
  FSharing.StartSharing(CreateJpegEncoder(80, 1, jbPascal),
    CreateTokenAuthenticator(FToken, [lpView]),
    CreateFixedAuthorization([lpView]));
  FSharing.Server.SetPeerLimit(4);
  // Optional before accepting peers:
  FSharing.Server.EnableAsyncEncoding(256);
  FSharing.Server.EnableTileCache;
end;
```

`SetPeerLimit` is an admission limit, not a reservation or independent bandwidth cap. Default 8, range 1–32; it cannot be lowered below current session count. The encoder's second parameter is the region thread count (1–8), not video FPS. Start with one JPEG region thread and Pascal backend for portability. In live mode use `ConfigureStream` with the current options so that unmodified fields keep their values. If an asynchronous encoder is busy, the operation returns `lsAgain`: retry after `Step`, not a busy loop.

```pascal
Stream := FSharing.Server.StreamOptions;
Stream.FPS := 10;
Stream.Quality := 75;
S := FSharing.ConfigureStream(Stream);
```

FPS here is the remote-video target; it does not rebuild or retime the physical source. `Quality=0` leaves the encoder unchanged. Damage/cache require codec support; tile cache needs asynchronous encoding and damage mode. Explicit stream configuration replaces adaptive rate policy. See [session API](../reference/session.md).

## 6. Attach an existing authenticated tunnel and keep it alive

The host may have its own relay rendezvous. For reference wrapper use `PrepareAgent`, communicate the public session ID, `WaitForPeer(0)` or a bounded wait, then `OpenAgent(TunnelSecret, SignCert, VerifyCert)`. For each newly opened invitation, transfer ownership only after successful admission. Recheck local authorization before accepting a new peer. All tunnel calls below occur on the session owner thread; a host with a background connection workflow must hand over the completed object before using it on that thread.

```pascal
procedure TMainForm.AttachTunnel(var Tunnel: TLdWebSocketTunnel);
var
  N: Integer;
  ID: QWord;
begin
  if (Tunnel = nil) or not Tunnel.Alive or not Tunnel.IsDirect then
    raise ELazDesk.Create('No established direct tunnel');
  if (FSharing = nil) or (FSharing.Server = nil) then
    raise ELazDesk.Create('Sharing not started');
  N := Length(FPeers);
  SetLength(FPeers, N + 1); // reserve storage before admission
  try
    Require(FSharing.TryAddPeer(Tunnel.Transport, ID), 'Add peer');
    FPeers[N].ID := ID;
    FPeers[N].Tunnel := Tunnel;
    Tunnel := nil; // ownership transferred to the host list
  except
    SetLength(FPeers, N);
    raise;
  end;
end;
```

On admission failure the caller still owns `Tunnel`; a rejected transport is normally closed by the server, except for duplicate submission of the same transport (which leaves the existing session alive). `TryAddPeer` adds a waiting session, not a proof of successful LazDesk authentication. `GetPeerInfo(ID, Info)` and `Info.State` distinguish `ssWaiting` and `ssActive`. `OnPeerAuthenticated` is useful for notification but the event runs inside session processing: don't mutate or free the server inside that callback. Queue a host action and execute it after `Step`.

Disconnect one peer by ID, never by its array position in `Server.Peers`. The host can keep the list synchronized after every step:

```pascal
procedure TMainForm.CleanupPeers;
var
  I, J: Integer;
  Info: TLdPeerInfo;
  Keep: Boolean;
begin
  for I := High(FPeers) downto 0 do
  begin
    Keep := False;
    if (FSharing <> nil) and (FSharing.Server <> nil) then
    begin
      Keep := FSharing.Server.GetPeerInfo(FPeers[I].ID, Info);
      if Keep and not FPeers[I].Tunnel.Alive then
      begin
        FSharing.RemovePeer(FPeers[I].ID);
        Keep := False;
      end;
    end;
    if not Keep then
    begin
      FPeers[I].Tunnel.Free;
      for J := I to High(FPeers) - 1 do FPeers[J] := FPeers[J + 1];
      SetLength(FPeers, Length(FPeers) - 1);
    end;
  end;
end;

procedure TMainForm.DisconnectPeer(ID: QWord);
begin
  if (FSharing <> nil) and (FSharing.Server <> nil) then
    FSharing.RemovePeer(ID);
  CleanupPeers;
end;
```

A client can close voluntarily, fail authentication or lose its network connection. `Step` removes closed sessions automatically and releases held inputs. A relay socket closing can also be detected by `Tunnel.Alive`. Keep polling even with zero peers; do not destroy the whole capture just because the last viewer disconnected. For the correct role-specific `ICryptCert` parameters see [certificate authentication](tunnel-certificates.md).

## 7. Viewer integration and presentation

Declare persistent `FTunnel: TLdWebSocketTunnel`, `FClient: TLdRemoteClient`, `FView: TLdView`. Create the LCL control and parent it as shown for the local preview. The viewer receives the relay session ID and its application token via the host invitation workflow. The `AgentPublic` pin is independent of the public relay ID.

```pascal
FTunnel := TLdWebSocketTunnel.Create(Host, Port, RelaySecret, False);
try
  FTunnel.OpenConsole(SessionID, TunnelSecret, ConsoleSign, AgentPublic);
  FClient := TLdRemoteClient.Create(FTunnel.Transport, CreateProtocol,
    CreateLclRenderer(FView), Token, lcJpeg, [lpView], False, False);
  FClient.EnableAsyncDecoding;
  FClient.EnableDeferredPresentation;
  ClientTimer.Enabled := True;
except
  FreeAndNil(FClient);
  FreeAndNil(FTunnel);
  raise;
end;
```

Include `lazdesk.protocol` for `CreateProtocol`. If the host's view requires later control, request the additional keyboard/mouse permissions at construction but keep `StartControl=False`; actual rights depend on the server's authenticator, policy and native adapters. For a diagnostic non-LCL viewer, replace the sink with a `TLdLatestFrame` and omit deferred presentation.

```pascal
procedure TViewerForm.ClientTimerTimer(Sender: TObject);
var S: TLdStatus;
begin
  if FClient = nil then Exit;
  S := FClient.Poll;
  if S <> lsOk then
  begin
    StatusLabel.Caption := FClient.LastError;
    Disconnect;
    Exit;
  end;
  // Required if deferred presentation was enabled:
  S := FClient.PresentPending;
  if not (S in [lsOk, lsAgain, lsFull]) then
  begin
    StatusLabel.Caption := 'Presentation: ' + StatusText(S);
    Disconnect;
  end;
end;
```

`Poll=lsOk` can mean waiting for authentication, processing control messages, or no available data. It does not guarantee a frame. `PresentPending` is what delivers pending decoded snapshots to the sink if deferred presentation is active. The viewer may call it in a different main-thread timer to decouple network cadence and repaint cadence. Do not call `Transport.Receive` from another consumer: it would steal messages from the state machine.

## 8. Pause, stop, restart and release resources

`PauseSharing` keeps the authenticated sessions but suspends video/control; still call `Step` and `Poll`. `ResumeSharing` starts a new epoch. `StopSharing` destroys the server and closes peer transports but keeps the local feed alive; close/free the external tunnel owners as well. A new `StartSharing` requires local authorization and normally a new token. `StopCapture` is terminal for the facade, not a way to suspend it.

```pascal
procedure TMainForm.StopSharing;
begin
  if FSharing <> nil then FSharing.StopSharing;
  CleanupPeers;
  FToken := '';
end;

procedure TMainForm.StopPreview;
begin
  CaptureTimer.Enabled := False;
  StopSharing;
  FreeAndNil(FSharing);
  if FPreview <> nil then FPreview.Close;
  FPreviewSelection := nil;
  FPreview := nil;
  FPreviewSink := nil;
  if FSource <> nil then FSource.Close;
  FSource := nil;
  FreeAndNil(FView);
end;

procedure TViewerForm.Disconnect;
begin
  ClientTimer.Enabled := False;
  FreeAndNil(FClient); // releases its renderer and closes transport
  FreeAndNil(FTunnel);
  if FView <> nil then FView.Clear;
end;
```

If invitations are still pending, cancel/free their tunnel objects too. Stop or detach recorder branches before finalizing their writer. Never free an interfaced capture/renderer directly while other interfaces reference it. Use `FreeAndNil` for ordinary classes (server, facade, client, tunnel, view) only. If you maintain a separate `Transport: ILdTransport` reference, close and release it before the tunnel owner is freed. The native source must remain alive while any worker is servicing it.

## 9. Lower-level composition for native cursor/control and recording

Use the facade for view-only sessions. For the richer composition, the [server_gui source](../assets/examples/server_gui.lpr) is the runnable reference: it owns a native source, sample-aware pipeline, feed, local view, selected capture, encoder, server, cursor/input adapters, optional recorder and peer list. This also exposes branch-specific error handling.

```pascal
Feed := CreateCaptureFeed(Source); // ILdCaptureFeed
Pipeline := TLdPipeline.Create(Source);
Pipeline.AddSampleSink(Feed as ILdSampleSink);
Preview := CreateSelectedCapture(Feed, Default(TLdShareOptions));
ShareSource := CreateSelectedCapture(Feed, Default(TLdShareOptions));
ShareSelection := ShareSource as ILdCaptureSelection;
// NativeInput and NativeCursor are bound to Source's desktop context.
SelectedInput := CreateSelectedInput(ShareSource, NativeInput);
SelectedCursor := CreateSelectedCursor(ShareSource, NativeCursor);
Server := TLdRemoteServer.Create(ShareSource, Encoder, Auth, Policy,
  15, SelectedInput, Clipboard);
Server.SetCursorProvider(SelectedCursor);
```

Call `Pipeline.Step` at acquisition cadence and `Server.Step` regularly, without any other source acquisition. Each selected reader derives its geometry from the same feed. Native input requires explicit desktop-wide authorization; selecting a monitor or region is **not** a keyboard, clipboard or shortcut sandbox. `CreateSelectedInput` and `CreateSelectedCursor` map coordinates, not permissions. Keep native guard checks and share revisions intact; do not replace the selected source's guard with an unrelated physical guard. See [selection API](../reference/capture.selection.md).

Recording the complete physical capture or recording the selected share are distinct choices. Use a separate reader/selection or a sample sink with matching layout and guard semantics; a latest-wins feed is not a lossless frame archive. A recorder failure should not silently stop or revoke unrelated authorized branches unless your host policy requires it. See [recording](recording.md).

## 10. Checklist for debugging

| Observation | Next check |
|---|---|
| No layout or preview | Source creation, `Pipeline.Step`/`Sharing.Step`, guard and `AcquireSample` result |
| Preview good, no remote video | `TryAddPeer` result, active peer state, `Stats.Captures`, codec and share selection |
| Peer waiting forever | LazDesk client constructor/Hello, repeated Poll/Step, token, permissions and protocol |
| Remote receives video but not displayed | `Client.Stats.DecodedFrames`, renderer, deferred `PresentPending` |
| Preview selected, remote unchanged | `ConfigureShare` result, share revision, epoch and first complete frame |
| `RPC_S_SERVER_UNAVAILABLE` | Native Windows session guard (`QueryDesktopAccess`), TermService, interactive desktop; not the relay. The console-guard hotfix avoids WTS RPC for the physically attached session. See [troubleshooting](../technical/troubleshooting.md). |
| Only one viewer disconnects | Remove that peer/tunnel; preserve other peers, source and preview |
| All sessions stop | Inspect guard failure and server `Stopped`, do not assume normal peer close |

All snippets use the current 0.4.1 declarations; the actual compile/run validation is still required on your FPC/Lazarus environment. See [validation](../technical/validation.md).

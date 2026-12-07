# Complete remote session — SDK walkthrough

Start with `examples/tutorial_session.lpi` / `.lpr` ([source](../assets/examples/tutorial_session.lpr)). It uses a private memory transport, two simulated displays, a mock injector and an in-memory clipboard. No remote connections or OS input. This makes the lifecycle reproducible before introducing platform and network dependencies.

**Build:** LazDeskSDK, LazDeskCodecs (and their runtime dependencies). Run with no arguments, or `--codec=raw`, `--codec=rle`, `--codec=jpeg`, `--shared-control`, `--sync-video`, `--full-frames`. These are tutorial-specific flags, not the complete server CLI. Default: JPEG Pascal, asynchronous encode/decode, tile cache, deferred presentation and exclusive control.

## 1. Configure and prepare the SDK

The sample explicitly creates a synthetic source and supplies it to the SDK. It retains responsibility for `Source.Close`.

```pascal
Options := DefaultCaptureOptions;
Options.Backend := 'synthetic-dual';
Options.FPS := 10;
Source := CreateCapture(Options);
SDK := DefaultSharingOptions;
SDK.Capture := Options;
SDK.Capture.AllowInput := True; // only the fictional injector in this demo
SDK.Codec := Codec;
SDK.Stream.Quality := 0; // keep the custom encoder's quality
SDK.CaptureMaxFPS := Options.FPS;
SDK.Stream.FPS := Options.FPS;
SDK.SharedControl := Shared;
SDK.AsyncEncoding := not SyncVideo;
SDK.Stream.EnableDamage := not FullFrames;
SDK.Stream.EnableTileCache := not SyncVideo and not FullFrames;
Server := TLdSharing.Create(Source, SDK, False);
```

Keep calling `Server.Step` and `Server.Prepare` until readiness is `lsOk`, or a finite timeout/failure occurs. `Prepare` requests a sample if one is needed and validates the initial selection. No network sharing starts before that point. A real desktop must be authorized and use explicit native services; see the [SDK guide](sdk.md).

## 2. Grant explicit permissions and start sharing

```pascal
Input := TDemoInput.Create;
Clip := CreateMemoryClipboard;
Require(Clip.WriteText('Tutorial clipboard'), 'seed clipboard');
Server.StartConfiguredSharing(Encoder,
  CreateTokenAuthenticator(DemoToken, DemoPermissions),
  CreateFixedAuthorization(DemoPermissions), Input, Clip);
Server.SetDiagnostic(@Diagnostic);
```

The tutorial chooses `CreateJpegEncoder(80, 1, jbPascal)` or `CreateEncoder(Codec)`. The encoder must match the configured codec. The fixed token is a private in-process fixture only; for network sessions use a securely provisioned token. Do not treat the selection as isolation of global native input/clipboard. Exclusive control is the default. The `--shared-control` flag changes policy explicitly. The tutorial uses `EnableAdaptive(3, 45)` for JPEG, `EnableAdaptive(3)` otherwise; this must precede peers. The current protocol is v9, with matching codec on both sides (no negotiation).

## 3. Attach a connection and construct a viewer

```pascal
CreateMemoryPair(A, B, 32);
Require(Server.TryAddConnection(OwnTransport(A), PeerID), 'Admit peer');
Latest := TLdLatestFrame.Create;
Sink := Latest; // holds the reference-counted sink; never free Latest directly
VO := DefaultViewerOptions;
VO.Codec := Codec;
VO.Requested := DemoPermissions;
VO.StartControl := False;
VO.AsyncDecoding := not SyncVideo;
Client := TLdViewer.Create(Sink, VO);
Client.Connect(OwnTransport(B), DemoToken);
```

`TryAddConnection` admits a transport, not an authenticated user. `ConnectionState` transitions to `vsConnected` after application authentication. The client asks for capabilities but starts without control. A GUI can use `CreateLclRenderer(View)` instead of `TLdLatestFrame`; keep LCL operations in the GUI owner thread and close the SDK before destroying the control.

`SetListener` can accept TLS connections. `QueueConnection`/`BeginConnect` can attach asynchronous attempts, including `StartOpenDirect`. To reuse a host-owned WebSocket see [advanced integration](sdk-advanced.md).

## 4. Drive the owner-thread loops

```pascal
S := Server.Step;
if not (S in [lsOk, lsAgain, lsFull]) then
  Require(S, 'server step');
S := Client.Poll;
if S <> lsOk then
  raise ELazDesk.Create('Client: ' + Client.LastError.Message);
S := Client.Present;
if not (S in [lsOk, lsAgain, lsFull]) then
  Require(S, 'presentation');
```

This explicit Poll/Present split demonstrates independently scheduled presentation. `Client.Step` is the simpler equivalent with configured presentation cadence. Run loops regularly rather than only at video FPS; they also service authentication, ACKs, input, and heartbeat. While connecting asynchronously, `lsAgain` is expected. Wait for `vsConnected` and an actually presented image with a coherent layout before requesting input.

```pascal
if Latest.Snapshot(Frame) and Client.DisplayLayout(Layout) then
  SavePpm('tutorial-desktop.ppm', Frame);
```

## 5. Control, Unicode and clipboard

```pascal
Require(Client.RequestControl(True), 'request control');
// Pump until ControlPending=False, ControlEnabled=True and current video is visible.
Require(Client.SendText('.,/@' + #$C3#$A9), 'queue text');
// Pump; if Client.TakeTextReceipt(Receipt) then inspect Receipt.Status and counts.
Require(Client.RequestClipboardRead, 'clipboard request');
// Pump; if Client.ClipboardReply(Status, Reply) then inspect Status.
```

The sample injector never calls OS input APIs. A receipt can contain a partial prefix; never automatically replay it. For grouped shortcuts use `SendShortcut` and `TakeShortcutReceipt`. `SendInput` handles normalized mouse and logical key events; release held input on focus loss. Clipboard synchronization is separately opt-in; see `recorded_session` for a fictional bidirectional clipboard using `EnableClipboardSync` before any manual request.

## 6. Observe, record and close

Use `Server.Stats` and `Client.Stats` to inspect counts and durations. For managed recording examples use `preview_record` (local) and `recorded_session` (server plus viewer). `StopSessionRecording` / `StopRecording` return finalization status; do not publish failed `.part` files. Input tracks must be explicitly requested. For a graphical laboratory use `sdk_lab`.

```pascal
Client.Free;
Server.Free;
A := nil;
B := nil;
Sink := nil;
Source.Close;
```

Close the sessions before their external resources, stop timers first, and use `try/finally`. `StopSharing` keeps a local preview alive; `StopCapture` permanently closes the context. See the [SDK API](sdk.md) and [example catalog](examples.md).

The exact project and Pascal files are included in the repository. They are static-checked, not compiled in this delivery environment.

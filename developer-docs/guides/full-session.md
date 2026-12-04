# Complete remote session — step by step

Start with `examples/tutorial_session.lpi` / `.lpr` ([source](../assets/examples/tutorial_session.lpr)). It uses a private memory transport, two simulated displays, JPEG Pascal, a mock injector and an in-memory clipboard. No remote connections or OS input. This makes the lifecycle reproducible before introducing platform and network dependencies.

**Build:** Core + Compat + Codecs; add `cthreads` on Unix. Run with no arguments, or `--codec=raw`, `--codec=rle`, `--codec=jpeg`, `--shared-control`, `--sync-video`, `--full-frames`. These are tutorial-specific flags, not the complete server CLI. Default: JPEG, async encode/decode, tile cache, deferred presentation, exclusive control.

## 1. Choose a capture source

```pascal
O := DefaultCaptureOptions;
O.Backend := 'synthetic-dual';
O.FPS := 10;
Source := CreateCapture(O);
```

Use `CreateSyntheticCapture(W,H)` for an arbitrary synthetic size. Use `CreateCapture(O)` with the native adapter linked for an actual desktop. Set `AllowInput := True` only with explicit local authorization; `SeparateCursor := True` requests a separate cursor. `DisableSessionGuard` is a Linux-only opt-out, not a requirement. [All capture options](../reference/capture.md).

## 2. Select a codec and processing policy

```pascal
Encoder := CreateJpegEncoder(80, 1, jbPascal);
```

RAW and byte RLE: `CreateEncoder(lcRaw/lcRle)`. JPEG quality 1–100, region threads 1–8, auto/TurboJPEG/Pascal. H.264 requires the native bridge and uses `CreateH264Encoder(Name, Device, FPS, Kbps)`; current frames are independent IDRs, not long-GOP streaming. Both endpoints must select the same codec.

For local recording/preview, use `CropFrame`, `CreateResize` and `TLdPipeline.AddProcessor`. The remote server does not expose a processor chain; a host-supplied transformed capture must supply consistent layout, revision, cursor and input mapping. Do not independently resize only the input reference. [Codecs](../reference/codec.md) · [Processing](../reference/processing.md).

## 3. Authorize the session and construct the server

```pascal
P := [lpView, lpKeyboard, lpMouse, lpClipboardRead, lpClipboardWrite];
Server := TLdRemoteServer.Create(Source, Encoder,
  CreateTokenAuthenticator(DemoToken, P), CreateFixedAuthorization(P),
  10, Input, Clipboard);
Server.OnDiagnostic := @Diagnostic;
```

Here `Input` is `TDemoInput` and `Clipboard` is `CreateMemoryClipboard`. The tutorial uses a fixed token **only in memory**. For a network share use `RandomToken` from `lazdesk.security.mormot` after local consent. Authenticator permissions, requested permissions, policy and actual adapter availability all matter. Omit input/clipboard for view-only. A missing guard is accepted for synthetic/custom sources; the host must establish authorization for real sources.

Native version (after consent, same owner thread):

```pascal
O.AllowInput := True;
O.SeparateCursor := True;
Source := CreateCapture(O); // O.Backend = 'auto'
Input := CreateNativeInput(Source);
Clip := CreateNativeClipboard;
// Create Server with Source, Input, Clip, then:
if Supports(Source, ILdDesktopGuard, Guard) then
  Server.SetDesktopGuard(Guard, False);
if Supports(Source, ILdDesktopContext, Desktop) then
  Server.SetCursorProvider(CreateNativeCursor(Desktop));
```

`AllowUnprotected` is the final server constructor parameter, default False. Leave it False for memory, verified TLS and authenticated direct tunnels. Native creation can raise; check the guard and diagnostics. See [native reference](../reference/platform.native.md) and [security](../reference/security.md).

## 4. Configure performance and control before accepting peers

```pascal
Server.EnableSharedControl;     // optional; requires Input
Server.EnableDamage(True);      // enabled for non-H264 by default
Server.EnableAsyncEncoding(256);// worker; before peers
Server.EnableTileCache;         // only with async encoding
Server.EnableAdaptive(3, 45);   // JPEG: min FPS and min quality
```

Exclusive control is default. Async encoding is explicit; a slow encoder must not be used concurrently by the host. Tile size 64–1024. Disable damage for full frames; omit async and tile cache for synchronous processing. `EnableAdaptive(3)` changes FPS only; quality 0 disables quality adaptation. Rate policy is shared, not per viewer. H.264 disables damage; reference app avoids async H.264. [Session API](../reference/session.md).

## 5. Connect the transport

Memory (tutorial):

```pascal
CreateMemoryPair(A, B, 32);
Server.AddPeer(A);
```

TLS server (actual applications):

```pascal
Listener := ListenWebSocket('127.0.0.1', '8443', Cert, Key);
Server.SetListener(Listener);
// viewer process:
B := ConnectWebSocket(Host, '8443', CAFile);
```

`SetListener` lets `Step` accept peers; no explicit `AddPeer` required for listeners. OpenDirect uses `TLdWebSocketTunnel` or an existing `TTunnelLocal`; close the session before the tunnel owner. See [network guide](transports.md) and [all application options](configuration.md).

## 6. Construct the client and sink

```pascal
Latest := TLdLatestFrame.Create;
Sink := Latest; // hold interface reference; do not Latest.Free
Client := TLdRemoteClient.Create(B, CreateProtocol, Sink, Token,
  lcJpeg, P, False, False); // protected transport; initially view-only
Client.EnableAsyncDecoding;
Client.EnableDeferredPresentation;
```

The constructor sends Hello and enters `ssWaiting`. `StartControl=False` requests capabilities but starts without control. In exclusive mode a second client asking for immediate control while another controls loses keyboard/mouse permissions for that session; start view-only to retain the capability for a later request. The server may still deny. For a GUI, `Sink := CreateLclRenderer(View)`; LCL calls remain on the main thread. The protocol is fixed v8, no codec negotiation.

## 7. Drive the owner-thread loops

```pascal
S := Server.Step;
if not (S in [lsOk, lsAgain, lsFull]) then Require(S, 'server');
S := Client.Poll;
if S <> lsOk then raise ELazDesk.Create(Client.LastError);
S := Client.PresentPending; // if deferred presentation enabled
if not (S in [lsOk, lsAgain, lsFull]) then Require(S, 'present');
```

In the memory tutorial call all three repeatedly with short sleep and deadlines. In separate processes each runs its own loop. The reference GUI has 15 ms poll and 33 ms presentation timers, both on LCL's main thread. `Step` also pumps listener, control, heartbeats, clipboard and cursor; never run it only at video FPS. `Poll` processes a bounded message burst and may close on timeout or invalid traffic. Wait for `ssActive` and a presented frame before input.

```pascal
if Latest.Snapshot(Frame) and Client.DisplayLayout(Layout) then
  SavePpm('tutorial-desktop.ppm', Frame);
```

`DisplayLayout` is available only when current video geometry is coherent; use `DisplayArea` for viewport pixel rectangles. [Rendering and multi-display](rendering.md).

## 8. Input and clipboard

```pascal
Require(Client.RequestControl(True), 'control request');
// Keep pumping until ControlPending=False and ControlEnabled=True.
// Also wait for not DesktopPaused and a presented image.
Require(Client.SendText('.,/@' + #$C3#$A9), 'queue text');
// Pump; if Client.TakeTextReceipt(Receipt) then inspect Receipt.Status,
// Receipt.Requested and Receipt.Injected.
Require(Client.RequestClipboardRead, 'clipboard request');
// Pump; if Client.ClipboardReply(Status, Reply) then inspect Status.
```

Input acceptance into the FIFO is not native injection success. A receipt can contain a partial prefix; never automatically replay. Use `SendInput` for normalized mouse positions, buttons, wheel and logical keys. Call `ResetInput` on focus loss and before teardown; release control with `RequestControl(False)` and pump until acknowledged. Only one clipboard request is pending per client. [Input](../reference/input.md) · [Clipboard](../reference/clipboard.md).

## 9. Record, inspect and close

For optional remote-session recording, attach `CreateAsyncSessionRecorder` to the server/client (also during an active session). Use `TLdCaptureRecorder` for local capture; see [recording tutorial](recording.md). Do not create a second native capture on the same legacy lease. The GUI `recording_viewer` reads finalized cleartext LDREC001/002; it never reinjects events.

```pascal
Stats := Server.Stats;
// Client.Free; releases transport and workers; stop its timers first.
Client.Free;
Server.Free; // revokes peers and joins encode worker
Source.Close;
```

Release remaining native interface references on their owner thread. `StopSharing` permanently stops a server instance; recreate it for a new locally authorized share. Network owners (e.g. `TLdWebSocketTunnel`) outlive sessions. Use `try/finally` in real programs as in the supplied tutorial.

## Next: full native/network configuration

The complete existing reference applications `applications/server/LazDeskNextServer.lpi`, `applications/client/LazDeskNextClient.lpi` and `applications/relay/LazDeskNextRelay.lpi` demonstrate every actual CLI/GUI option. Their exact option matrix is [here](configuration.md), and the [transport guide](transports.md) gives working launch sequences. The tutorial is intentionally smaller and never performs native injection.

## Optional native worker and grouped keyboard requests

Use `CreateNativeDesktopWorker(O, NeedClipboard, AllowUnverified)` and query the optional interfaces instead of creating independent input or cursor contexts. See [worker API](../reference/desktop.worker.md). It is opt-in (`--async-capture`); do not use it as an authorization override.

After receiving a current frame and control, submit one grouped shortcut and continue polling:

```pascal
Require(Client.SendShortcut([$11, $43]), 'queue Ctrl+C');
// Poll until Client.TakeShortcutReceipt(ShortcutReceipt) returns True.
Require(ShortcutReceipt.Status, 'logical shortcut result');
```

On partial injection do not retry automatically. A shared controller holding a key/button causes `lsAgain`. The logical group does not guarantee OS-level atomicity.

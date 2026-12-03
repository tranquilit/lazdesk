# Remote sessions — server and client

`lazdesk.session`

Owner-thread state machines. Transport callbacks only enqueue messages; `Step` and `Poll` must run regularly even when no new image is expected. Both endpoints must use protocol 7 and the same codec. No automatic reconnect.

## Server

`TLdRemoteServer.Create(Capture,Encoder,Auth,Policy,FPS,Input=nil,Clipboard=nil,AllowUnprotected=False)` requires non-nil source, codec and security contracts and FPS 1–60. Set guard and options before accepting peers. Native guard is discovered from capture. The server holds interfaces; free it before closing source. Constructor/reconfiguration may raise `ELazDesk`.

| API | Effect / limits |
|---|---|
| SetListener(Listener) | Optional listener; once, before stopped |
| AddPeer(Transport) | Host-supplied transport; nil ignored, rejected peer closed (policy/guard/8-session limit) |
| SetDesktopGuard(Guard,AllowUnverified=False) | Explicit host guard policy before peers |
| SetCursorProvider(Provider) | Separate cursor snapshots |
| EnableDamage(Enabled) | Full/delta mode, H264 always full; cannot reconfigure busy worker |
| EnableAsyncEncoding(TileSize=256) | Single worker; before peers |
| EnableTileCache | Requires async and non-H264, before peers |
| EnableAdaptive(MinFPS,MinQuality=0) | Global targets, 0 disables quality adaptation; needs quality interface otherwise |
| EnableSharedControl | Before peers; requires input; exclusive default |
| Step | Service listener, peers, guard, capture, encode, publish; handle `lsAgain`/`lsFull`, terminal failures |
| Stats / ClientCount / Stopped | Snapshot counters and target FPS/quality, tracked peer count, terminal stop flag |
| OnDiagnostic | Optional plain procedure; callback exceptions swallowed |
| RevokeAll / StopSharing | Close all sessions / permanently stop sharing, listener, worker; no automatic reopen |

`TLdServerSession` is the lower-level one-peer state machine; normal hosts use RemoteServer. Create takes transport, protocol, authenticator, policy, codec and optional input/clipboard/unprotected flag. Poll(ControlAvailable,ClipboardAvailable=True) services messages and timeouts. ReadyForFrame and LastAckSequence expose acknowledged video base; Publish(Encoded) and PublishCursor(Data) enqueue updates or report not ready/error; Controls reports enabled control; ResetGeometry / BeginDesktopEpoch invalidate input/video references; SetDesktopGuard binds guard; Revoke/Close terminate. Properties State, Permissions, LastError. Do not bypass server geometry or guard by calling Publish directly.

## Client

`TLdRemoteClient.Create(Transport,Protocol,Sink,Token,Codec,Requested,AllowUnprotected=False,StartControl=True)` initiates Hello. Decoder selected through factory; errors may raise. State = waiting, active or closed. Request keyboard/mouse even when starting view-only if later control is required; granted permissions cannot be enlarged during connection.

| API | Result |
|---|---|
| Poll | `lsOk` waiting/active, `lsClosed`, `lsInvalid` invalid message/receive failure, `lsFailed` caught exception |
| EnableAsyncDecoding | Before polling (ssWaiting); decoder moves to worker |
| EnableDeferredPresentation | Before polling (ssWaiting); ACK decoded snapshot; owner calls PresentPending separately |
| PresentPending / PresentationStats | Drain latest update/cursor, query counters |
| RequestControl(Enable) | `lsOk` accepted/no change, `lsAgain` pending, `lsDenied` no permission/not active; transport failure possible |
| ControlEnabled / ControlPending | Effective granted state / outstanding request; does not guarantee fresh input base |
| SendInput(Event) | Permission/presentation/epoch gate; `lsDenied`, invalid data `lsInvalid`, `lsAgain` move under congestion; success = accepted |
| SendText(UTF8) | 1–64 Unicode scalars, at most 64 outstanding receipts; `lsInvalid`, `lsDenied`, `lsFull` or send result |
| TakeTextReceipt(out Receipt) | True for next available receipt; consume all; no automatic replay |
| CursorSnapshot(out Cursor) | True if active and visibility known |
| DisplayLayout(out Layout) | True after matching frame (presented if deferred), copies layout items |
| DesktopPaused / DesktopEpoch | Resync state / sequence floor |
| RequestClipboardRead/Write | One transaction at a time; `lsDenied` no permission or paused, `lsAgain` pending/unconsumed, invalid text `lsInvalid` |
| ClipboardReply(out Status,out Text) | True consumes reply; False initializes lsAgain and empty text |
| ResetInput / Close | Release remote held input / close session; call on focus loss and shutdown |
| State / Permissions / LastError | Inspect authentication state, rights and first failure reason |

```pascal
Server.EnableAsyncEncoding(256);
Server.EnableTileCache;
Server.AddPeer(A);
Client := TLdRemoteClient.Create(B, CreateProtocol, Sink, Token,
  lcJpeg, [lpView, lpKeyboard, lpMouse], False, False);
try
  Client.EnableAsyncDecoding;
  // repeat Server.Step and Client.Poll from owner loop
finally
  Client.Close;
  Client.Free;
end;
```

**Risks:** authentication/heartbeat/frame timeout 10 s, server input freshness 3 s. Revoked guard is terminal. Changes within same authorized geometry use epochs and new full frame before control. Exclusive mode may deny or strip rights on competing initial control; request view-only with future rights. A shared physical keyboard/pointer is not a multi-user desktop. No automatic session recording or clipboard sync. See [complete example](../guides/full-session.md).

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.session.pas) · interface ends before line 257.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  SysUtils,
  lazdesk.core,
  lazdesk.transport,
  lazdesk.protocol,
  lazdesk.security,
  lazdesk.input,
  lazdesk.input.shared,
  lazdesk.clipboard,
  lazdesk.capture,
  lazdesk.codec,
  lazdesk.pipeline,
  lazdesk.desktop,
  lazdesk.processing,
  lazdesk.compositor,
  lazdesk.cursor,
  lazdesk.flow,
  lazdesk.video.worker,
  lazdesk.video.fragments,
  lazdesk.presentation;

type
  TLdSessionState = (ssWaiting, ssActive, ssClosed);
  TLdSessionDiagnostic = procedure(const Message: string);
  TLdServerStats = record
    Captures, FullFrames, DeltaFrames, CursorUpdates, VideoBytes, SkippedUnchanged,
      CongestedTicks, DesktopEpochs: QWord;
    FPS, Quality: Integer;
  end;

  TLdServerSession = class
  // Private implementation members omitted.
  public
    constructor Create(const Transport: ILdTransport; const Protocol: ILdProtocol;
      const Auth: ILdAuthenticator; const Policy: ILdAuthorization; Codec: TLdCodec;
      const Input: ILdInputInjector = nil; const Clipboard: ILdClipboard = nil;
      AllowUnprotected: Boolean = False);
    destructor Destroy; override;
    procedure Poll(ControlAvailable: Boolean; ClipboardAvailable: Boolean = True);
    function ReadyForFrame: Boolean;
    property LastAckSequence: QWord read FLastAckSeq;
    property LastError: string read FLastError;
    function Publish(const Encoded: TLdEncoded): TLdStatus;
    function PublishCursor(const Data: RawByteString): TLdStatus;
    function Controls: Boolean;
    procedure ResetGeometry;
    procedure BeginDesktopEpoch(FirstSequence: QWord);
    procedure SetDesktopGuard(const Guard: ILdDesktopGuard; AllowUnverified: Boolean = False);
    procedure Revoke;
    procedure Close;
    property State: TLdSessionState read FState;
    property Permissions: TLdPermissions read FPermissions;
  end;
  // All session logic is owner-thread only; the transport queues callbacks.
  TLdRemoteServer = class
  // Private implementation members omitted.
  public
    constructor Create(const
      Capture: ILdCapture; const Encoder: ILdEncoder; const Auth: ILdAuthenticator;
      const Policy: ILdAuthorization; FPS: Integer; const Input: ILdInputInjector = nil;
      const Clipboard: ILdClipboard = nil; AllowUnprotected: Boolean = False);
    destructor Destroy; override;
    procedure SetListener(const Listener: ILdListener);
    procedure SetDesktopGuard(const Guard: ILdDesktopGuard; AllowUnverified: Boolean = False);
    procedure StopSharing;
    procedure EnableDamage(Enabled: Boolean);
    // Opt in before accepting peers. Native injection remains owner-thread only.
    procedure EnableSharedControl;
    // Explicit opt-in for codecs/detectors permitting exclusive worker use.
    procedure EnableAsyncEncoding(TileSize: Integer = 256);
    // Requires asynchronous encoding. Configure before accepting peers.
    procedure EnableTileCache;
    procedure EnableAdaptive(MinFPS: Integer; MinQuality: Integer = 0);
    function Stats: TLdServerStats;
    procedure SetCursorProvider(const Provider: ILdCursorProvider);
    property Stopped: Boolean read FStopped;
    procedure AddPeer(const Transport: ILdTransport);
    function Step: TLdStatus;
    procedure RevokeAll;
    function ClientCount: Integer;
    property OnDiagnostic: TLdSessionDiagnostic read FOnDiagnostic write FOnDiagnostic;
  end;

  TLdRemoteClient = class
  // Private implementation members omitted.
  public
    constructor Create(const Transport: ILdTransport;
      const Protocol: ILdProtocol; const Sink: ILdFrameSink; const Token: RawByteString;
      Codec: TLdCodec; Requested: TLdPermissions; AllowUnprotected: Boolean = False;
      StartControl: Boolean = True);
    destructor Destroy; override;
    function Poll: TLdStatus;
    // Decoder runs off-thread; FSink/FCursorSink still run on the owner thread.
    procedure EnableAsyncDecoding;
    // ACK immutable decoded snapshots; present later on the owner thread.
    procedure EnableDeferredPresentation;
    function PresentPending: TLdStatus;
    function PresentationStats: TLdPresentationStats;
    function SendInput(const E: TLdInputEvent): TLdStatus;
    function RequestControl(Enable: Boolean): TLdStatus;
    function ControlEnabled: Boolean;
    property ControlPending: Boolean read FControlPendingRequest;
    // Acceptance into the local FIFO, not confirmation of native injection.
    function SendText(const UTF8: RawByteString): TLdStatus;
    function TakeTextReceipt(out Receipt: TLdTextReceipt): Boolean;
    function CursorSnapshot(out Cursor: TLdCursor): Boolean;
    function DisplayLayout(out Layout: TLdDisplayLayout): Boolean;
    function DesktopPaused: Boolean;
    property DesktopEpoch: QWord read FResumeFloor;
    property LastError: string read FLastError;
    procedure ResetInput;
    function RequestClipboardRead: TLdStatus;
    function RequestClipboardWrite(const Text: RawByteString): TLdStatus;
    function ClipboardReply(out Status: TLdStatus; out Text: RawByteString): Boolean;
    procedure Close;
    property State: TLdSessionState read FState;
    property Permissions: TLdPermissions read FPermissions;
  end;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdServerSession.Create` | 291 | — | ELazDesk: Session needs authenticated protected transport and policy |
| `TLdServerSession.Publish` | 1055 | lsInvalid | — |
| `TLdServerSession.PublishCursor` | 1062 | lsAgain, lsDenied | — |
| `TLdRemoteServer.Create` | 1081 | — | ELazDesk: Invalid server configuration |
| `TLdRemoteServer.EnableSharedControl` | 1118 | — | ELazDesk: Configure shared control before accepting peers |
| `TLdRemoteServer.SetListener` | 1126 | — | ELazDesk: Listener already assigned or sharing stopped |
| `TLdRemoteServer.SetDesktopGuard` | 1133 | — | ELazDesk: Set guard before accepting sessions |
| `TLdRemoteServer.SetCursorProvider` | 1197 | — | ELazDesk: Set cursor provider before sessions |
| `TLdRemoteServer.EnableDamage` | 1245 | — | ELazDesk: Cannot reconfigure damage during encoding |
| `TLdRemoteServer.EnableAsyncEncoding` | 1253 | — | ELazDesk: Configure encoding worker before accepting peers |
| `TLdRemoteServer.EnableTileCache` | 1260 | — | ELazDesk: Configure tile cache and async encoding before accepting peers |
| `TLdRemoteServer.EnableAdaptive` | 1269 | — | ELazDesk: Configure adaptation before accepting peers; ELazDesk: Encoder does not support quality adjustment |
| `TLdRemoteServer.Step` | 1380 | lsAgain, lsClosed, lsDenied, lsInvalid | — |
| `TLdRemoteClient.Create` | 1752 | — | ELazDesk: Invalid client settings |
| `TLdRemoteClient.EnableAsyncDecoding` | 1873 | — | ELazDesk: Configure decoder worker before polling |
| `TLdRemoteClient.EnableDeferredPresentation` | 1880 | — | ELazDesk: Configure presentation before polling |
| `TLdRemoteClient.PresentPending` | 1887 | lsAgain, lsClosed, lsFailed | — |
| `TLdRemoteClient.Poll` | 2210 | lsClosed, lsFailed, lsInvalid, lsOk | — |
| `TLdRemoteClient.RequestControl` | 2298 | lsAgain, lsDenied, lsOk | — |
| `TLdRemoteClient.SendInput` | 2311 | lsAgain, lsDenied, lsInvalid | — |
| `TLdRemoteClient.SendText` | 2333 | lsDenied, lsFull, lsInvalid | — |
| `TLdRemoteClient.RequestClipboardRead` | 2406 | lsAgain, lsDenied | — |
| `TLdRemoteClient.RequestClipboardWrite` | 2418 | lsAgain, lsDenied, lsInvalid | — |

<!-- END GENERATED API -->

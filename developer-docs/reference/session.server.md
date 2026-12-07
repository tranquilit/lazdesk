# Server and peer implementation

`lazdesk.session.server`

This unit contains the owner-thread `TLdRemoteServer` and its `TLdServerSession` peer state machine. See [session integration contracts](session.md#server), including permission gates and failure behavior. `Step` services all attached peers and publishes only authorized, current video. `ValidateStreamOptions` performs static validation; actual `Configure` may return `lsAgain` for a busy encode worker or fail quality adjustment. `PeerLimit` is read-only; use `SetPeerLimit`, which rejects invalid values or limits below the attached count. `NeedsCapture` enables the demand-driven scheduler. Callbacks must not mutate/free the session. For normal applications use [sharing](sharing.md).

## Resource accounting

`EnableAsyncEncoding(TileSize, Budget)` optionally shares a retained-payload budget with the video cache. `Stats.TileCacheBytes`, `TileCachePeakBytes` and `TileCacheBudgetDrops` expose retention and pressure. Epoch changes and last-peer removal invalidate the cache; a busy encoder may finish before the reset is observed. `TLdSharing` passes its configured `ResourceBudget` automatically when it creates the encode worker. These values do not include raw capture/codec workspace or outstanding transport memory unless those components also participate in the budget.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.session.server.pas) · interface ends before line 272.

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
  lazdesk.presentation,
  lazdesk.recording.session,
  lazdesk.metrics,
  lazdesk.tiles,
  lazdesk.session.types;

type
  /// Server-side protocol state and authorization for one admitted transport.
  TLdServerSession = class
  // Private implementation members omitted.
  public
    /// Initialize one session with its transport, codec and host authorization services.
    constructor Create(const Transport: ILdTransport; const Protocol: ILdProtocol;
      const Auth: ILdAuthenticator; const Policy: ILdAuthorization; Codec: TLdCodec;
      const Input: ILdInputInjector = nil; const Clipboard: ILdClipboard = nil;
      AllowUnprotected: Boolean = False);
    /// Close the individual session before releasing its resources.
    destructor Destroy; override;
    /// Process messages and pending work for one session with the supplied control availability.
    procedure Poll(ControlAvailable: Boolean; ClipboardAvailable: Boolean = True);
    /// Report whether this authenticated viewer can accept another logical video update.
    function ReadyForFrame: Boolean;
    /// Sequence of the last acknowledged video update.
    property LastAckSequence: QWord read FLastAckSeq;
    /// Most recent session failure diagnostic.
    property LastError: string read FLastError;
    /// Publish an encoded full frame to this session when permitted.
    function Publish(const Encoded: TLdEncoded): TLdStatus;
    /// Publish serialized cursor state to this session when permitted.
    function PublishCursor(const Data: RawByteString): TLdStatus;
    /// Report whether the session currently holds remote input control.
    function Controls: Boolean;
    /// Invalidate the session's video geometry/reference state.
    procedure ResetGeometry;
    /// Invalidate old video/input references and establish the first permitted new sequence.
    procedure BeginDesktopEpoch(FirstSequence: QWord);
    /// Attach the access guard and its unsupported-verification policy to this session.
    procedure SetDesktopGuard(const Guard: ILdDesktopGuard; AllowUnverified: Boolean = False);
    /// Revoke the session's authorization and close its access to the desktop.
    procedure Revoke;
    /// Release held input and close the session transport.
    procedure Close;
    /// Current protocol session state.
    property State: TLdSessionState read FState;
    /// Application-level grants for this session.
    property Permissions: TLdPermissions read FPermissions;
  end;

  /// All session logic is owner-thread only; the transport queues callbacks.
  TLdRemoteServer = class
  // Private implementation members omitted.
  public
    /// Create the owner-thread server with capture, encoder and explicit host security policy.
    constructor Create(const
      Capture: ILdCapture; const Encoder: ILdEncoder; const Auth: ILdAuthenticator;
      const Policy: ILdAuthorization; FPS: Integer; const Input: ILdInputInjector = nil;
      const Clipboard: ILdClipboard = nil; AllowUnprotected: Boolean = False);
    /// Stop sharing and release managed sessions and encoding resources.
    destructor Destroy; override;
    /// Attach an optional transport listener before admitting peers.
    procedure SetListener(const Listener: ILdListener);
    /// Set the desktop verification policy before admitting peers.
    procedure SetDesktopGuard(const Guard: ILdDesktopGuard; AllowUnverified: Boolean = False);
    /// Stop publication, revoke clients and close server-owned listener/encoding resources.
    procedure StopSharing;
    /// Enable or disable differential video preparation under the server's configuration
    // constraints.
    procedure EnableDamage(Enabled: Boolean);
    /// Opt in before accepting peers. Native injection remains owner-thread only.
    procedure EnableSharedControl;
    /// Explicit opt-in for codecs/detectors permitting exclusive worker use.
    procedure EnableAsyncEncoding(TileSize: Integer = 256; const Budget: ILdQueueBudget = nil);
    /// Requires asynchronous encoding. Configure before accepting peers.
    procedure EnableTileCache;
    /// Configure adaptive frame-rate and encoder-quality limits.
    procedure EnableAdaptive(MinFPS: Integer; MinQuality: Integer = 0);
    /// Return a snapshot of server counters, rates and timing statistics.
    function Stats: TLdServerStats;
    /// Attach/detach on the session owner thread, including active peers.
    // Detach before caller finalizes. A new recorder gets a current base.
    procedure SetRecorder(const Recorder: ILdSessionRecorder);
    /// Attach the cursor provider for the authorized desktop surface.
    procedure SetCursorProvider(const Provider: ILdCursorProvider);
    /// Report whether the server was permanently stopped.
    property Stopped: Boolean read FStopped;
    /// Compatibility entry point admitting a transport without returning its assigned ID.
    procedure AddPeer(const Transport: ILdTransport);
    /// Validate and admit a transport, returning an ID before application authentication
    // completes.
    function TryAddPeer(const Transport: ILdTransport; out PeerID: QWord): TLdStatus;
    /// Close and remove the session associated with the given peer ID.
    function RemovePeer(PeerID: QWord): TLdStatus;
    /// Retrieve the current description of the specified peer, if it exists.
    function GetPeerInfo(PeerID: QWord; out Info: TLdPeerInfo): Boolean;
    /// Return a snapshot of the admitted peer descriptions.
    function Peers: TLdPeerInfos;
    /// Configure the maximum number of admitted peers within the hard bound.
    procedure SetPeerLimit(Value: Integer);
    /// Return the configured peer limit.
    property PeerLimit: Integer read FPeerLimit;
    /// Return the current stream configuration.
    function StreamOptions: TLdStreamOptions;
    /// Validate proposed stream configuration without applying it.
    function ValidateStreamOptions(const Options: TLdStreamOptions): TLdStatus;
    /// Apply supported stream changes, returning lsAgain if the encoding worker is busy.
    function Configure(const Options: TLdStreamOptions): TLdStatus;
    /// Invalidate video reference state and require a fresh base.
    procedure InvalidateVideo(const Reason: string);
    /// Suspend video publication while maintaining the network sessions.
    procedure PauseVideo;
    /// Resume video publication after invalidating obsolete video state.
    procedure ResumeVideo;
    /// Report whether video publication is administratively paused.
    property VideoPaused: Boolean read FVideoPaused;
    /// Notifications run on the owner thread. Read-only inspection only;
    // do not free the server or mutate its configuration from a callback.
    property OnPeerAdded: TLdPeerEvent read FOnPeerAdded write FOnPeerAdded;
    /// Notification issued after a peer completes authentication.
    property OnPeerAuthenticated: TLdPeerEvent read FOnPeerAuthenticated write FOnPeerAuthenticated;
    /// Notification issued when a peer is removed or disconnected.
    property OnPeerDisconnected: TLdPeerEvent read FOnPeerDisconnected write FOnPeerDisconnected;
    /// Notification issued when a peer's granted permissions change.
    property OnPeerPermissionsChanged: TLdPeerEvent read FOnPeerPermissionsChanged write FOnPeerPermissionsChanged;
    /// Advance peer protocol state, desktop checks, capture and video publication on the owner
    // thread.
    function Step: TLdStatus;
    /// Revoke every admitted peer's authorization and remove the sessions.
    procedure RevokeAll;
    /// Number of admitted sessions, including those awaiting authentication.
    function ClientCount: Integer;
    /// Advisory demand for a shared physical capture; never polls peers.
    function NeedsCapture(NowMs: QWord): Boolean;
    /// Callback for server diagnostics; do not mutate the server from the callback.
    property OnDiagnostic: TLdSessionDiagnostic read FOnDiagnostic write FOnDiagnostic;
  end;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdServerSession.Create` | 314 | — | ELazDesk: Session needs authenticated protected transport and policy |
| `TLdServerSession.Publish` | 1216 | lsInvalid | — |
| `TLdServerSession.PublishCursor` | 1223 | lsAgain, lsDenied | — |
| `TLdRemoteServer.Create` | 1242 | — | ELazDesk: Invalid server configuration |
| `TLdRemoteServer.EnableSharedControl` | 1282 | — | ELazDesk: Configure shared control before accepting peers |
| `TLdRemoteServer.SetListener` | 1290 | — | ELazDesk: Listener already assigned or sharing stopped |
| `TLdRemoteServer.SetDesktopGuard` | 1297 | — | ELazDesk: Set guard before accepting sessions |
| `TLdRemoteServer.SetCursorProvider` | 1385 | — | ELazDesk: Set cursor provider before sessions |
| `TLdRemoteServer.EnableDamage` | 1442 | — | ELazDesk: Cannot reconfigure damage during encoding |
| `TLdRemoteServer.EnableAsyncEncoding` | 1452 | — | ELazDesk: Configure encoding worker before accepting peers |
| `TLdRemoteServer.EnableTileCache` | 1459 | — | ELazDesk: Configure tile cache and async encoding before accepting peers |
| `TLdRemoteServer.EnableAdaptive` | 1469 | — | ELazDesk: Configure adaptation before accepting peers; ELazDesk: Encoder does not support quality adjustment |
| `TLdRemoteServer.SetRecorder` | 1510 | — | ELazDesk: Cannot record a stopped or unauthorized desktop |
| `TLdRemoteServer.SetPeerLimit` | 1613 | — | ELazDesk: Invalid peer limit |
| `TLdRemoteServer.TryAddPeer` | 1629 | lsClosed, lsDenied, lsFull, lsInvalid, lsOk | — |
| `TLdRemoteServer.RemovePeer` | 1752 | lsInvalid, lsOk | — |
| `TLdRemoteServer.ValidateStreamOptions` | 1781 | lsClosed, lsInvalid, lsOk, lsUnsupported | — |
| `TLdRemoteServer.Configure` | 1797 | lsAgain, lsOk | — |
| `TLdRemoteServer.Step` | 1873 | lsAgain, lsClosed, lsDenied, lsInvalid | — |

<!-- END GENERATED API -->

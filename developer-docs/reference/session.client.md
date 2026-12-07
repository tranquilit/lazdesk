# Client implementation

`lazdesk.session.client`

Contains the owner-thread `TLdRemoteClient` state machine independently of the server implementation. See [client session integration](session.md#client). Construction sends the authenticated hello; `Poll` services messages, acknowledgement and control state. Async decoding and deferred presentation remain optional, enabled before polling. When using deferred presentation, call `PresentPending` on the owner thread. Do not send input based on stale geometry. Use [viewer](viewer.md) to manage presentation, connection and receipts from a host application. The original `lazdesk.session.TLdRemoteClient` name remains an alias.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.session.client.pas) · interface ends before line 146.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  SysUtils,
  lazdesk.core,
  lazdesk.transport,
  lazdesk.protocol,
  lazdesk.security,
  lazdesk.input,
  lazdesk.clipboard,
  lazdesk.codec,
  lazdesk.pipeline,
  lazdesk.processing,
  lazdesk.compositor,
  lazdesk.cursor,
  lazdesk.video.worker,
  lazdesk.video.fragments,
  lazdesk.presentation,
  lazdesk.recording.session,
  lazdesk.metrics,
  lazdesk.session.types;

type
  /// Owner-thread remote viewer session implementing the LazDesk client protocol.
  TLdRemoteClient = class
  // Private implementation members omitted.
  public
    /// Attach a transport and sink, and initiate token authentication with requested permissions.
    constructor Create(const Transport: ILdTransport;
      const Protocol: ILdProtocol; const Sink: ILdFrameSink; const Token: RawByteString;
      Codec: TLdCodec; Requested: TLdPermissions; AllowUnprotected: Boolean = False;
      StartControl: Boolean = True);
    /// Close the client and release decode/presentation and transport resources.
    destructor Destroy; override;
    /// Process incoming messages, decoding, acknowledgements and outgoing control work.
    function Poll: TLdStatus;
    /// Decoder runs off-thread; FSink/FCursorSink still run on the owner thread.
    procedure EnableAsyncDecoding;
    /// ACK immutable decoded snapshots; present later on the owner thread.
    procedure EnableDeferredPresentation;
    /// Drain deferred presentation updates on the renderer's owner thread.
    function PresentPending: TLdStatus;
    /// Return the presentation queue counters.
    function PresentationStats: TLdPresentationStats;
    /// Return a snapshot of client session statistics.
    function Stats: TLdClientStats;
    /// Attach/detach on the owner thread; caller finalizes after detaching.
    procedure SetRecorder(const Recorder: ILdSessionRecorder);
    /// Send an input event when the current session permits control and has a fresh reference.
    function SendInput(const E: TLdInputEvent): TLdStatus;
    /// Request acquisition or release of remote input control.
    function RequestControl(Enable: Boolean): TLdStatus;
    /// Report whether remote input control is enabled.
    function ControlEnabled: Boolean;
    /// Report whether an input-control request is outstanding.
    property ControlPending: Boolean read FControlPendingRequest;
    /// Acceptance into the local FIFO, not confirmation of native injection.
    function SendText(const UTF8: RawByteString): TLdStatus;
    /// Retrieve an available text-operation receipt.
    function TakeTextReceipt(out Receipt: TLdTextReceipt): Boolean;
    /// One ordered request, contiguous press/reverse release on the server.
    // The logical keyboard/mouse must be idle. Native failure may be partial.
    function SendShortcut(const Keys: array of Word): TLdStatus;
    /// Retrieve an available shortcut-operation receipt.
    function TakeShortcutReceipt(out Receipt: TLdShortcutReceipt): Boolean;
    /// Return the latest decoded cursor information if available.
    function CursorSnapshot(out Cursor: TLdCursor): Boolean;
    /// Return the current remote display layout if available.
    function DisplayLayout(out Layout: TLdDisplayLayout): Boolean;
    /// Report whether the desktop video is paused.
    function DesktopPaused: Boolean;
    /// Return the current remote desktop epoch marker.
    property DesktopEpoch: QWord read FResumeFloor;
    /// Return the most recent session failure diagnostic.
    property LastError: string read FLastError;
    /// Request release of remote held-input state.
    procedure ResetInput;
    /// Request reading remote clipboard text under the granted permissions.
    function RequestClipboardRead: TLdStatus;
    /// Request writing remote clipboard text under the granted permissions.
    function RequestClipboardWrite(const Text: RawByteString): TLdStatus;
    /// Retrieve the pending clipboard operation response if available.
    function ClipboardReply(out Status: TLdStatus; out Text: RawByteString): Boolean;
    /// Close the client transport and stop its active decoding work.
    procedure Close;
    /// Current protocol session state.
    property State: TLdSessionState read FState;
    /// Current grants received from the remote server.
    property Permissions: TLdPermissions read FPermissions;
  end;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdRemoteClient.Create` | 163 | — | ELazDesk: Invalid client settings |
| `TLdRemoteClient.EnableAsyncDecoding` | 285 | — | ELazDesk: Configure decoder worker before polling |
| `TLdRemoteClient.EnableDeferredPresentation` | 292 | — | ELazDesk: Configure presentation before polling |
| `TLdRemoteClient.PresentPending` | 299 | lsAgain, lsClosed, lsFailed | — |
| `TLdRemoteClient.SetRecorder` | 334 | — | ELazDesk: Cannot record a closed session |
| `TLdRemoteClient.Poll` | 711 | lsClosed, lsFailed, lsInvalid, lsOk | — |
| `TLdRemoteClient.RequestControl` | 799 | lsAgain, lsDenied, lsOk | — |
| `TLdRemoteClient.SendInput` | 812 | lsAgain, lsDenied, lsInvalid | — |
| `TLdRemoteClient.SendText` | 836 | lsDenied, lsFull, lsInvalid | — |
| `TLdRemoteClient.SendShortcut` | 876 | lsDenied, lsFull, lsInvalid | — |
| `TLdRemoteClient.RequestClipboardRead` | 954 | lsAgain, lsDenied | — |
| `TLdRemoteClient.RequestClipboardWrite` | 966 | lsAgain, lsDenied, lsInvalid | — |

<!-- END GENERATED API -->

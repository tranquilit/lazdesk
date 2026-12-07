# Viewer SDK

`TLdViewer` owns a remote session and retains an `ILdConnection`; supply a host-owned renderer/sink and default options. Use `Connect` with an established connection or `BeginConnect` with a one-shot `ILdConnectionAttempt`. The latter returns `lsOk` after storing the attempt, not after authentication. `ConnectionState` reports `vsConnecting`, `vsAuthenticating`, `vsConnected`, `vsDisconnected`. While opening, `Poll`, `Step` and `Present` can return `lsAgain`. On failure inspect `LastError`. Do not call the underlying session concurrently; `Session` is borrowed and invalid after disconnect. Keep the visual target alive until the viewer is destroyed.

`DefaultViewerOptions` requests view permission, async decoding and presentation capped at 30 FPS. Set requested permissions explicitly; the server still authorizes each operation. `Step` services both incoming messages and deferred presentation; `Poll` and `Present` may be scheduled separately on the same thread. `PresentMaxFPS=0` selects presentation during Poll. `Stats`, `PresentationStats`, `Permissions`, `DesktopEpoch` and control state are direct SDK accessors.

`StartRecordingFile` / `StartRecording` attach a managed recorder of decoded frames; no network full-frame reuse. `StopRecording` and `Disconnect` finalize it, with retained final status from `RecordingStatus`. The older `SetRecorder` remains a borrowed observer and is mutually exclusive with managed recording. `EnableClipboardSync` requires a connected/admitted client and local clipboard, nonempty directions and an interval of 250–60000 ms (see clipboard.sync). Enable before any manual clipboard API; requests are denied while sync owns the channel. The sync is detached at disconnect. All APIs are owner-thread only.

See the [SDK guide](../guides/sdk.md) for certificates, setup, recording and error handling.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.viewer.pas) · interface ends before line 132.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  SysUtils,
  lazdesk.core,
  lazdesk.pipeline,
  lazdesk.transport,
  lazdesk.session.types,
  lazdesk.session.client,
  lazdesk.settings,
  lazdesk.cursor,
  lazdesk.input,
  lazdesk.recording.session,
  lazdesk.security,
  lazdesk.clipboard,
  lazdesk.clipboard.sync,
  lazdesk.presentation;

type
  /// Owner-thread facade, reusable across connections. The renderer is borrowed
  // through an interface and must outlive the viewer. No network/LCL dependency.
  TLdViewer = class
  // Private implementation members omitted.
  public
    /// Initialize a reusable owner-thread viewer with a sink and validated options.
    constructor Create(const Sink: ILdFrameSink; const Options: TLdViewerOptions);
    /// Disconnect and finalize managed recording before releasing viewer resources.
    destructor Destroy; override;
    /// Attach an established connection and begin application token authentication.
    procedure Connect(const Connection: ILdConnection; const Token: RawByteString);
    /// A nonblocking owner-thread rendezvous (the opener may use its own worker).
    // Step/Poll returns lsAgain until admission; Disconnect cancels the attempt.
    function BeginConnect(const Attempt: ILdConnectionAttempt; const Token: RawByteString): TLdStatus;
    /// Cancel a pending connection or close the session and finalize managed recording.
    procedure Disconnect;
    /// Report whether the viewer is disconnected, connecting, authenticating or connected.
    function ConnectionState: TLdViewerState;
    /// Progress connection establishment, network reception, decode and optional clipboard
    // synchronization.
    function Poll: TLdStatus;
    /// Deliver any pending presentation update on the renderer's owner thread.
    function Present: TLdStatus;
    /// Advance Poll and the configured presentation cadence.
    function Step: TLdStatus;
    /// Submit an input event subject to the current session's control and freshness checks.
    function SendInput(const E: TLdInputEvent): TLdStatus;
    /// Request or release remote input control.
    function RequestControl(Enable: Boolean): TLdStatus;
    /// Request a remote clipboard read when the manual clipboard API is available.
    function RequestClipboardRead: TLdStatus;
    /// Request replacement of remote clipboard text when the manual clipboard API is available.
    function RequestClipboardWrite(const Text: RawByteString): TLdStatus;
    /// Send a keyboard text request for the active session.
    function SendText(const Text: RawByteString): TLdStatus;
    /// Retrieve a pending text-injection receipt, if available.
    function TakeTextReceipt(out Receipt: TLdTextReceipt): Boolean;
    /// Request an atomic sequence of virtual key transitions.
    function SendShortcut(const Keys: array of Word): TLdStatus;
    /// Retrieve a pending shortcut receipt, if available.
    function TakeShortcutReceipt(out Receipt: TLdShortcutReceipt): Boolean;
    /// Return the latest remote cursor information if available.
    function CursorSnapshot(out Cursor: TLdCursor): Boolean;
    /// Return the current remote layout if available.
    function DisplayLayout(out Layout: TLdDisplayLayout): Boolean;
    /// Report whether the remote desktop is paused or unavailable.
    function DesktopPaused: Boolean;
    /// Return the current remote desktop epoch marker.
    function DesktopEpoch: QWord;
    /// Return the permissions granted by the remote server.
    function Permissions: TLdPermissions;
    /// Report whether remote input control is enabled.
    function ControlEnabled: Boolean;
    /// Report whether a control change request remains pending.
    function ControlPending: Boolean;
    /// Return current session counters and timing information.
    function Stats: TLdClientStats;
    /// Return the presentation queue counters, when deferred presentation is configured.
    function PresentationStats: TLdPresentationStats;
    /// Return the underlying session authentication/connection state.
    function State: TLdSessionState;
    /// Retrieve the pending manual clipboard response if available.
    function ClipboardReply(out Status: TLdStatus; out Text: RawByteString): Boolean;
    /// Request release/reset of held remote input state.
    procedure ResetInput;
    /// Borrowed observer compatibility API; caller finalizes after detaching.
    procedure SetRecorder(const Recorder: ILdSessionRecorder);
    /// Managed recording is finalized by StopRecording or Disconnect.
    procedure StartRecording(const Recorder: ILdSessionRecorder);
    /// Create and attach a managed file recorder for received video and selected events.
    procedure StartRecordingFile(const FileName: string; const Options: TLdRecordingOptions;
      const Protector: ILdProtector = nil; const FileContext: RawByteString = '';
      const Budget: ILdQueueBudget = nil);
    /// Detach and finalize the managed viewer recorder.
    function StopRecording: TLdStatus;
    /// Report whether a managed recorder is attached to the viewer.
    function Recording: Boolean;
    /// Return the latest managed viewer recording status.
    function RecordingStatus: TLdStatus;
    /// Enable after connection admission, before any manual clipboard API.
    // Poll drives the sync; manual requests are rejected until disconnect.
    procedure EnableClipboardSync(const Local: ILdClipboard; Directions: TLdClipboardDirections;
      IntervalMs: Cardinal = 500);
    /// Report whether automatic clipboard synchronization is attached.
    function ClipboardSyncEnabled: Boolean;
    /// Return clipboard synchronization statistics.
    function ClipboardSyncStats: TLdClipboardSyncStats;
    /// Borrowed low-level client session; may be nil during connection establishment.
    property Session: TLdRemoteClient read FClient;  // borrowed, advanced usage
    /// Most recently reported structured viewer error.
    property LastError: TLdErrorInfo read FError;
  end;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdViewer.Create` | 137 | — | ELazDesk: Missing viewer sink |
| `TLdViewer.Connect` | 166 | — | ELazDesk: Invalid application token; ELazDesk: Missing live or duplicate connection |
| `TLdViewer.BeginConnect` | 192 | lsInvalid, lsOk | — |
| `TLdViewer.Poll` | 309 | lsClosed | — |
| `TLdViewer.Present` | 354 | lsAgain, lsClosed | — |
| `TLdViewer.SendInput` | 387 | lsClosed | — |
| `TLdViewer.RequestControl` | 394 | lsClosed | — |
| `TLdViewer.RequestClipboardRead` | 401 | lsClosed, lsDenied | — |
| `TLdViewer.RequestClipboardWrite` | 411 | lsClosed, lsDenied | — |
| `TLdViewer.SendText` | 421 | lsClosed | — |
| `TLdViewer.SendShortcut` | 434 | lsClosed | — |
| `TLdViewer.SetRecorder` | 527 | — | ELazDesk: Stop managed recording first; ELazDesk: Viewer not connected |
| `TLdViewer.StartRecording` | 537 | — | ELazDesk: Invalid viewer recording state |
| `TLdViewer.StartRecordingFile` | 552 | — | ELazDesk: Invalid viewer recording state; ELazDesk: Viewer records decoded frames |
| `TLdViewer.EnableClipboardSync` | 593 | — | ELazDesk: Enable clipboard sync before any manual clipboard request |

<!-- END GENERATED API -->

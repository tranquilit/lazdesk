# Sharing SDK

`TLdSharing` is the portable owner-thread host facade. It owns the feed, scheduler, managed previews, remote server, queued connection attempts and managed recording lifetimes. `Create(Options)` creates and owns the capture; the explicit `Create(Source, Options, OwnSource)` overload selects physical-source ownership; `Create(Services, Options, OwnSource=True)` retains the supplied same-context native services. `StartDesktopSharing` uses those services. Explicit input/clipboard/cursor and encoder overloads remain available. Native services and authorization are separate: a user must approve the actual desktop and the policy must grant the requested rights. The legacy source/FPS constructor is still supported; it leaves the source owned by the caller.

`Prepare` is a pollable readiness operation, not a capture loop. Call `Step` repeatedly in one owner thread. `lsAgain` requests acquisition or means idle; a normal `lsFull` can report backpressure. Capture errors stop the authorized context, while an isolated server error may leave local preview usable. `Server` is a borrowed advanced-access pointer, invalid on stop, and should not be needed by normal SDK hosts. `SetListener`, `EnableAdaptive`, `SetDiagnostic`, `SetPeerEvents`, `ClientCount`, `Peers`, `GetPeerInfo` and `Stats` expose common server operations. Register callbacks after start and before admission; read-only owner-thread notifications, no mutation or destruction in callbacks. Callbacks must not outlive their host.

## SDK configuration, managed consumers and ownership

The new constructor accepts `TLdSharingOptions` and creates/owns the physical source. The existing constructor taking `ILdCapture` retains its compatibility ownership contract. The SDK performs an initial requested acquisition so the configured selection can be validated against a real layout. Call `Step` periodically even when video demand is zero (network and security checks still matter).

`NewPreview` returns a pull reader with a demand lease; disable it through `ILdPreviewControl` or release it when unused. `CreatePreview` additionally registers a sink that `Step` services; call `RemovePreview` before releasing the UI target. Preview and stream cadences are independent. `Layout`/`Snapshot` may request a one-shot acquisition and return `lsAgain` until the sample is available. `Acquisitions` counts successful acquisitions, not all calls to the native API.

`TryAddConnection` retains an owning connection only for a successfully attached peer; use `OwnOpenDirect` to transfer the tunnel owner. `RemovePeer` and `StopSharing` release associated connections. `StopSharing` preserves capture/preview; `StopCapture` is terminal. `StartRecording` takes an already configured session recorder and independent selection/FPS; it works without network clients. The facade finalizes managed recorders; check the status before releasing their writers. `LastError` identifies affected components but is not yet a full per-component event/state machine.

See the [SDK guide](../guides/sdk.md) for initialization, lifetime and a certified tunnel example.

## Live settings and host-owned sources

`Create(Source, Options, OwnSource=False)` uses all SDK options with a caller-provided `ILdCapture`, including a native worker proxy. `OwnSource=True` closes that source on facade shutdown; otherwise the caller closes it after releasing the facade. `Create(Options)` owns its factory-created source.

`LiveOptions` returns selection, actual active stream options, capture maximum FPS and peer limit. `ConfigureLive(Value)` is an owner-thread operation for these fields only. Static and geometry validation precede application; `lsAgain` is a retry, `lsInvalid` rejects invalid values or reducing peer capacity below current peers, `lsUnsupported` is returned for the legacy unconfigured constructor or unsupported settings. On success peers stay connected. A geometry or encoding change starts a new epoch; cadence alone does not. Do not mutate the facade/server from callbacks. A stale prepared commit or unexpected exception stops the share rather than continuing with a partially applied configuration. This is not a distributed transaction or a new native authorization lease. See the [integration guide](../guides/sdk.md#live-configuration-without-reconnecting).

## Authorized automatic display routing

`EnableAutomaticDisplays` is optional and must be called before starting a server, on the owner thread. The source must implement `ILdDisplayCaptureSet`. Its initial active IDs form a fixed authorization catalogue. The SDK opens the union of enabled preview/recording selections, the applied sharing selection and one-shot requests. It does not open any other ID. A whole-desktop or region selection pins the entire catalogue; the server's applied selection stays pinned even during pause. With no demand the last physical context stays open for guard checks, but pixel acquisition stops.

`RequestDisplay(ID)` schedules a one-shot acquisition (`ID=0` means the complete catalogue); it does not change the selection. Pump `Step`, then apply the preview selection while the requested layout is available, before the next `Step`. `ConfigureShare` and `ConfigureLive` request a missing authorized layout and return `lsAgain`; retry after acquisition. Do not externally call `SetDisplays` while SDK routing is enabled. Do not continuously request the whole layout with `RequestCapture`. A temporary routing failure (`lsAgain`/`lsFull`) defers that step, including server progress; persistent failures may time out peers. Terminal failures close the capture. This mode is read-only and does not allow native input, clipboard or separate cursor services. Independent cadence per physical display and GPU composition remain unimplemented.

`Revocation` returns a retained thread-safe `ILdDesktopRevocation` signal. The host can set it from another thread; the SDK itself remains owner-thread-only. This is terminal for the instance, not a pause or permission grant. See [desktop access](desktop.md).

## Managed operations (0.7.0)

| Method | Contract |
|---|---|
| `ConfigurePreview`, `EnablePreview`, `SetPreviewFPS`, `RefreshPreview` | Managed preview handle only; independently changes the local view, not the share. 1–60 FPS. `lsAgain` when a needed authorized sample is unavailable. |
| `QueueConnection` | `lsOk` reserves an admission slot and transfers responsibility for cancelling the one-shot attempt; it does not mean an authenticated peer. Maximum 32 outstanding/uncollected results. |
| `GetAdmission`, `TakeAdmission` | Read current status; take only terminal results, removing the entry. `lsOk` has a peer ID scoped to the current share. A stop invalidates uncollected successful admissions. |
| `CancelAdmission` | Cancel a pending attempt; use `RemovePeer` for admitted peers. Collect the terminal result. |
| `StartRecordingFile` | Independent selection and FPS, no input tracks/network reuse. Requires authorized layout. |
| `StartSessionRecordingFile` | Attached to the current server and uses its actual shared media/event timeline; does not drive acquisition without peers. |
| `StopRecording`, `StopSessionRecording` | Detach/finish owned recorder; return final status even after automatic stop. Local recording survives `StopSharing`. |

File helper methods use `TLdRecordingOptions`; errors may leave incomplete files, and publication/atomic path handling is the host's responsibility. The SDK owns finalization of attached managed recorder interfaces. For full examples see the [SDK guide](../guides/sdk.md).

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.sharing.pas) · interface ends before line 266.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  SysUtils,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.capture.feed,
  lazdesk.capture.selection,
  lazdesk.pipeline,
  lazdesk.session.types,
  lazdesk.session.server,
  lazdesk.security,
  lazdesk.transport,
  lazdesk.codec,
  lazdesk.scheduler,
  lazdesk.input,
  lazdesk.cursor,
  lazdesk.clipboard,
  lazdesk.recording.session,
  lazdesk.settings,
  lazdesk.desktop,
  lazdesk.capture.displays,
  lazdesk.desktop.worker;

type
  /// Association of an admitted peer identifier and its owned connection reference.
  TLdSharingPeerConnection = record
    ID: QWord;
    Value: ILdConnection;
  end;

  /// Managed preview source, sink, demand control and observed/presented sequences.
  TLdSharingPreview = record
    Source: ILdCapture;
    Sink: ILdFrameSink;
    Control: ILdPreviewControl;
    LastPresented, LastObserved: QWord;
  end;

  /// Tracked admission attempt together with its pending or terminal result.
  TLdSharingAdmission = record
    Info: TLdAdmissionInfo;
    Attempt: ILdConnectionAttempt;
  end;

  /// Optional owner-thread facade. No LCL or networking dependency. Native
  // services may be attached explicitly. Legacy sources/raw transports remain caller-owned.
  // StopSharing keeps the feed/preview alive; StopCapture closes the facade.
  TLdSharing = class
  // Private implementation members omitted.
  public
    /// Wrap a caller-owned capture source using the legacy cadence configuration.
    constructor Create(const Source: ILdCapture; FPS: Integer;
      AllowUnverified: Boolean = False); overload;
    /// Validate options and create an SDK-owned capture through the registered factory.
    constructor Create(const Options: TLdSharingOptions); overload;
    /// Explicit native/worker/custom source with full SDK settings.
    constructor Create(const Source: ILdCapture; const Options: TLdSharingOptions;
      OwnSource: Boolean = False); overload;
    /// Services must belong to this same authorized capture context. Their
    // lifetime is retained by the SDK, with optional ownership of Capture.Close.
    constructor Create(const Services: TLdDesktopServices; const Options: TLdSharingOptions;
      OwnSource: Boolean = True); overload;
    /// Stop the capture context and release its managed sessions, previews and recorders.
    destructor Destroy; override;
    /// Return the layout of the current fresh authorized sample.
    function Layout(out Value: TLdDisplayLayout): TLdStatus;
    /// Return the current immutable authorized capture sample.
    function Snapshot(out Sample: TLdCaptureSample): TLdStatus;
    /// Create an independently scheduled capture reader; the caller handles rendering.
    function NewPreview: ILdCapture; overload;
    /// Create a caller-rendered preview reader with an explicit maximum cadence.
    function NewPreview(MaxFPS: Integer): ILdCapture; overload;
    /// Managed preview: release the sink before its control is destroyed.
    function CreatePreview(const Sink: ILdFrameSink): ILdCapture;
    /// Remove a managed preview and release its sink reference.
    procedure RemovePreview(const Preview: ILdCapture);
    /// Apply new selection options to a preview without changing the shared selection.
    function ConfigurePreview(const Preview: ILdCapture; const Options: TLdShareOptions): TLdStatus;
    /// Enable or suspend the managed preview's capture demand.
    function EnablePreview(const Preview: ILdCapture; Enabled: Boolean): TLdStatus;
    /// Set the managed preview's maximum frame cadence.
    function SetPreviewFPS(const Preview: ILdCapture; FPS: Integer): TLdStatus;
    /// Use after external renderer clear/recreation. Does not change sharing.
    function RefreshPreview(const Preview: ILdCapture): TLdStatus;
    /// Recording has its own demand and encoder. The SDK owns finalization
    // after attachment; keep the recorder/writer alive until StopRecording.
    procedure StartRecording(const Recorder: ILdSessionRecorder; FPS: Integer;
      const Selection: TLdShareOptions);
    /// Stop and finalize the independent local recording.
    function StopRecording: TLdStatus;
    /// Report whether an independent local recorder is attached.
    function Recording: Boolean;
    /// Create and attach an independent local file recorder with its own selection and cadence.
    procedure StartRecordingFile(const FileName: string; const Options: TLdRecordingOptions;
      FPS: Integer; const Selection: TLdShareOptions; const Protector: ILdProtector = nil;
      const FileContext: RawByteString = '');
    /// Session recording follows the actual shared video and authorized events.
    // Unlike independent recording, it does not drive capture without peers.
    procedure StartSessionRecording(const Recorder: ILdSessionRecorder);
    /// Create and attach a recorder following the shared session's video and permitted events.
    procedure StartSessionRecordingFile(const FileName: string; const Options: TLdRecordingOptions;
      const Protector: ILdProtector = nil; const FileContext: RawByteString = '');
    /// Detach and finalize the managed session recording.
    function StopSessionRecording: TLdStatus;
    /// Report whether a shared-session recorder is attached.
    function SessionRecording: Boolean;
    /// Return the last independent recording status.
    function RecordingStatus: TLdStatus;
    /// Return the last shared-session recording status.
    function SessionRecordingStatus: TLdStatus;
    /// Most recently reported structured SDK error.
    property LastError: TLdErrorInfo read FError;
    /// Return the current capture/sharing lifecycle state.
    function State: TLdSharingState;
    /// Return the available desktop authorization information for this context.
    function AccessInfo: TLdDesktopAccessInfo;
    /// May be retained by an OS notification callback; no SDK method may be
    // invoked off-thread. The next guard boundary observes the notification.
    property Revocation: ILdDesktopRevocation read FRevocation;
    /// Return the source's advertised features.
    function SourceCapabilities: TLdCapabilities;
    /// Return the source backend identifier.
    function SourceBackend: string;
    /// Request a one-shot acquisition (e.g. to enumerate layout without preview).
    procedure RequestCapture;
    /// Opt in before sharing. Freeze the initially active physical IDs as the
    // authorized catalogue. Never call SetDisplays externally after enabling.
    function EnableAutomaticDisplays: TLdStatus;
    /// Request a sample of a currently inactive approved monitor (0 = all).
    // After Step publishes it, apply the new selection before the next Step.
    function RequestDisplay(ID: QWord): TLdStatus;
    /// Set the upper limit on the physical capture cadence.
    procedure SetCaptureMaxFPS(Value: Integer);
    /// Count of successful physical acquisitions observed by the facade.
    property Acquisitions: QWord read FAcquisitions;
    /// Validate and apply new remote sharing geometry without replacing the server.
    function ConfigureShare(const Options: TLdShareOptions): TLdStatus;
    /// Owner-thread transaction for settings that do not replace the source,
    // encoder, worker or permissions. lsAgain means retry without changes.
    function LiveOptions: TLdLiveSharingOptions;
    /// Validate and apply the supported live configuration as one owner-thread operation.
    function ConfigureLive(const Value: TLdLiveSharingOptions): TLdStatus;
    /// Apply the stream settings to the active server.
    function ConfigureStream(const Options: TLdStreamOptions): TLdStatus;
    /// Start the server with explicit authentication and authorization; encoder/services depend on
    // the overload.
    procedure StartSharing(const Encoder: ILdEncoder; const Auth: ILdAuthenticator;
      const Policy: ILdAuthorization; AllowUnprotected: Boolean = False;
      const Input: ILdInputInjector = nil; const Clipboard: ILdClipboard = nil;
      const Cursor: ILdCursorProvider = nil); overload;
    /// Start the server with explicit authentication and authorization; encoder/services depend on
    // the overload.
    procedure StartSharing(const Auth: ILdAuthenticator; const Policy: ILdAuthorization;
      const Input: ILdInputInjector = nil; const Clipboard: ILdClipboard = nil;
      const Cursor: ILdCursorProvider = nil); overload;
    /// Apply all configured SDK stream settings to a host-selected encoder.
    procedure StartConfiguredSharing(const Encoder: ILdEncoder; const Auth: ILdAuthenticator;
      const Policy: ILdAuthorization; const Input: ILdInputInjector = nil;
      const Clipboard: ILdClipboard = nil; const Cursor: ILdCursorProvider = nil);
    /// Uses the optional services passed to the SDK constructor. Permissions
    // still require an explicit authenticator and authorization policy.
    procedure StartDesktopSharing(const Auth: ILdAuthenticator; const Policy: ILdAuthorization);
    /// Pollable readiness: no capture is performed here. lsAgain requests a sample.
    function Prepare: TLdStatus;
    /// Attach an optional transport listener to the active sharing server.
    procedure SetListener(const Listener: ILdListener);
    /// Enable adaptive rate control using the specified minimum FPS and quality.
    procedure EnableAdaptive(MinFPS: Integer; MinQuality: Integer = 0);
    /// Set the diagnostic callback for the active sharing server.
    procedure SetDiagnostic(const Handler: TLdSessionDiagnostic);
    /// Read-only owner-thread notifications. Register after StartSharing and
    // before admitting peers. The sender is the underlying server, borrowed.
    procedure SetPeerEvents(const Added, Authenticated, Disconnected,
      PermissionsChanged: TLdPeerEvent);
    /// Return the number of admitted sessions, including those awaiting authentication.
    function ClientCount: Integer;
    /// Return a snapshot of the active server's peer descriptions.
    function Peers: TLdPeerInfos;
    /// Look up the specified peer and return its current information if found.
    function GetPeerInfo(PeerID: QWord; out Info: TLdPeerInfo): Boolean;
    /// Return a snapshot of the sharing server's current statistics.
    function Stats: TLdServerStats;
    /// Suspend video publication without disconnecting the sessions.
    procedure PauseSharing;
    /// Resume video publication using a fresh video reference.
    procedure ResumeSharing;
    /// Stop network sharing, cancel admissions and finalize the session recorder; keep local
    // capture.
    procedure StopSharing;
    /// Close the sharing context and its managed consumers; the facade cannot reopen it.
    procedure StopCapture;
    /// Admit a caller-managed transport and return its local peer identifier on success.
    function TryAddPeer(const Transport: ILdTransport; out PeerID: QWord): TLdStatus;
    /// Remove the specified admitted session and release its managed connection.
    function RemovePeer(PeerID: QWord): TLdStatus;
    /// Admit an established connection and retain it for the lifetime of the peer on success.
    function TryAddConnection(const Connection: ILdConnection; out PeerID: QWord): TLdStatus;
    /// Bounded one-shot admissions; result remains until TakeAdmission.
    // Successful queuing transfers responsibility for cancelling the attempt.
    function QueueConnection(const Attempt: ILdConnectionAttempt; out ID: QWord): TLdStatus;
    /// Read a pending or completed admission result without removing it.
    function GetAdmission(ID: QWord; out Info: TLdAdmissionInfo): Boolean;
    /// Retrieve and remove a completed admission result, if available.
    function TakeAdmission(ID: QWord; out Info: TLdAdmissionInfo): Boolean;
    /// Cancel a still-pending admission by its identifier.
    function CancelAdmission(ID: QWord): TLdStatus;
    /// Advance capture demand, local consumers, admissions and remote sessions on the owner
    // thread.
    function Step: TLdStatus;
    /// Borrowed underlying server, available only while sharing is active.
    property Server: TLdRemoteServer read FServer;  // borrowed, owner thread only
    /// Shared capture feed used by the local and remote consumers.
    property Feed: ILdCaptureFeed read FFeed;
  end;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdSharing.Create` | 298 | — | ELazDesk: Native input not enabled in capture options |
| `TLdSharing.Snapshot` | 346 | lsClosed | — |
| `TLdSharing.NewPreview` | 374 | — | ELazDesk: Capture closed |
| `TLdSharing.CreatePreview` | 386 | — | ELazDesk: Missing preview sink |
| `TLdSharing.ConfigurePreview` | 417 | lsClosed, lsInvalid | — |
| `TLdSharing.EnablePreview` | 444 | lsClosed, lsInvalid, lsOk | — |
| `TLdSharing.SetPreviewFPS` | 463 | lsClosed, lsInvalid, lsOk | — |
| `TLdSharing.RefreshPreview` | 476 | lsClosed, lsInvalid, lsOk | — |
| `TLdSharing.StartRecording` | 521 | — | ELazDesk: Invalid recording state |
| `TLdSharing.StartRecordingFile` | 564 | — | ELazDesk: Independent recording has no session input or network frames; ELazDesk: Invalid recording state or FPS |
| `TLdSharing.StartSessionRecording` | 580 | — | ELazDesk: Invalid session recording state |
| `TLdSharing.StartSessionRecordingFile` | 595 | — | ELazDesk: Invalid session recording state |
| `TLdSharing.EnableAutomaticDisplays` | 726 | lsClosed, lsInvalid, lsOk, lsUnsupported | — |
| `TLdSharing.RequestDisplay` | 770 | lsClosed, lsInvalid, lsOk, lsUnsupported | — |
| `TLdSharing.SetCaptureMaxFPS` | 872 | — | ELazDesk: Capture FPS must be 1..60 |
| `TLdSharing.ConfigureShare` | 884 | lsAgain, lsClosed | — |
| `TLdSharing.ConfigureStream` | 903 | lsAgain, lsClosed | — |
| `TLdSharing.ConfigureLive` | 934 | lsAgain, lsClosed, lsFailed, lsInvalid, lsOk, lsUnsupported | — |
| `TLdSharing.StartSharing` | 1035 | — | ELazDesk: Automatic display routing is view-only; ELazDesk: Capture closed or already sharing; ELazDesk: Initial selection is not validated |
| `TLdSharing.StartSharing` | 1062 | — | ELazDesk: Acquire an authorized layout and validate the initial selection first; ELazDesk: Input not enabled in capture options; ELazDesk: Use the explicit encoder overload |
| `TLdSharing.StartConfiguredSharing` | 1077 | — | ELazDesk: Configured SDK source required; ELazDesk: Encoder must match SDK codec; ELazDesk: Input not enabled in capture options; ELazDesk: Sharing stopped during configuration |
| `TLdSharing.Prepare` | 1108 | lsClosed | — |
| `TLdSharing.SetListener` | 1126 | — | ELazDesk: Missing running server/listener |
| `TLdSharing.EnableAdaptive` | 1133 | — | ELazDesk: Sharing not started |
| `TLdSharing.SetDiagnostic` | 1140 | — | ELazDesk: Sharing not started |
| `TLdSharing.SetPeerEvents` | 1147 | — | ELazDesk: Sharing not started |
| `TLdSharing.TryAddPeer` | 1327 | lsClosed | — |
| `TLdSharing.RemovePeer` | 1335 | lsClosed | — |
| `TLdSharing.TryAddConnection` | 1343 | lsClosed, lsInvalid | — |
| `TLdSharing.QueueConnection` | 1411 | lsClosed, lsFull, lsInvalid, lsOk | — |
| `TLdSharing.CancelAdmission` | 1463 | lsInvalid, lsOk | — |
| `TLdSharing.Step` | 1567 | lsAgain, lsClosed, lsOk | — |

<!-- END GENERATED API -->

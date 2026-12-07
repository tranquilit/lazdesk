unit lazdesk.session.server;

{$mode objfpc}
{$H+}
{$B-}

interface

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
  private
    FTransport: ILdTransport;
    FProtocol: ILdProtocol;
    FAuth: ILdAuthenticator;
    FPolicy: ILdAuthorization;
    FInput: ILdInputInjector;
    FClipboard: ILdClipboard;
    FCodec: TLdCodec;
    FState: TLdSessionState;
    FPermissions: TLdPermissions;
    FLastRx, FStarted, FWaitingAck, FAckTime, FLastAck, FLastAckSeq: QWord;
    FHaveFrame, FInputSuspended, FLayoutSent, FControlEnabled: Boolean;
    FVideoTransfer: TLdVideoTransfer;
    FCancelledThrough: QWord;
    FControlOutbox: ILdMailbox;
    FControlPending: RawByteString;
    FControlCount: Integer;
    FControlSince: QWord;
    FInputBudget: Integer;
    FRejectedFrames: Integer;
    FLastTextId: QWord;
    FLastTextRequest, FLastTextReply: RawByteString;
    FLastShortcutId: QWord;
    FLastShortcutRequest, FLastShortcutReply: RawByteString;
    FHeldKeys: array[1..255] of Boolean;
    FHeldButtons: array[1..3] of Boolean;
    FClipboardPending: Boolean;
    FClipboardDeadline, FClipboardNextTry: QWord;
    FInputWarning: string;
    FLastBudget, FNextReleaseRetry: QWord;
    FLastCursorData: RawByteString;
    FDesktopGuard: ILdDesktopGuard;
    FDesktopRevision: ILdDesktopRevision;
    FShareRevision: ILdShareRevision;
    FExpectedRevision, FExpectedShareRevision, FResumeFloor: QWord;
    FAllowUnverified: Boolean;
    FLastError: string;
    FRecorder: ILdSessionRecorder;
    FPeerId, FVideoStarted, FAckCount, FLastAckDuration, FAuthenticatedAt: QWord;
    procedure Fail(const Reason: string);
    function AccessAllowed: Boolean;
    function RevisionCurrent: Boolean;
    function PublishData(Kind: TLdMessageKind; Seq: QWord; const Data: RawByteString): TLdStatus;
    function Send(Kind: TLdMessageKind; const Data: RawByteString): TLdStatus;
    function QueueControl(Kind: TLdMessageKind; const Data: RawByteString): TLdStatus;
    procedure FlushControl;
    procedure FlushVideo;
    procedure ReleaseInputs;
    procedure SuspendInput;
    procedure RetryInputRelease;
    procedure Handle(const Msg: TLdMessage; ControlAvailable, ClipboardAvailable: Boolean);
    function ReserveInput(Count: Integer): Boolean;
    function InputFresh(Sequence: QWord): Boolean;
    function InjectInput(const Event: TLdInputEvent): TLdStatus;
    procedure HandleText(const Data: RawByteString);
    procedure HandleShortcut(const Data: RawByteString);
    function ShortcutReady: TLdStatus;
    procedure PollClipboard;
    procedure CancelClipboard;
    procedure ReplyClipboard(S: TLdStatus; const Text: RawByteString);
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
  private
    FCapture: ILdCapture;
    FEncoder: ILdEncoder;
    FEncoderCodec: TLdCodec;
    FEncodeWorker: TLdEncodeWorker;
    FListener: ILdListener;
    FAuth: ILdAuthenticator;
    FPolicy: ILdAuthorization;
    FInput: ILdInputInjector;
    FSharedInput: ILdSharedInput;
    FClipboard: ILdClipboard;
    FSessions: array of TLdServerSession;
    FSeq, FNextFrame, FLastSourceSequence: QWord;
    FPeriod, FW, FH: Integer;
    FAllowUnprotected: Boolean;
    FDesktopGuard: ILdDesktopGuard;
    FDesktopRevision: ILdDesktopRevision;
    FShareRevision: ILdShareRevision;
    FObservedRevision, FObservedShareRevision, FResumeFloor: QWord;
    FDesktopPaused, FDiscardEncode: Boolean;
    FAllowUnverified, FStopped: Boolean;
    FLastCapture, FNoCaptureSince: QWord;
    FFormat: TLdPixelFormat;
    FPrevious: TLdFrame;
    FLayoutData: RawByteString;
    FDamage: ILdDamageDetector;
    FLastRefresh: QWord;
    FUseDamage, FUseTileCache: Boolean;
    FCursorProvider: ILdCursorProvider;
    FNextCursor: QWord;
    FRate: TLdAdaptiveRate;
    FQualityControl: ILdEncoderQuality;
    FStats: TLdServerStats;
    FRecorder: ILdSessionRecorder;
    FPeerCounter, FEncodeStarted: QWord;
    FTargetFPS, FPeerLimit: Integer;
    FVideoPaused, FInPeerEvent: Boolean;
    FOnDiagnostic: TLdSessionDiagnostic;
    FOnPeerAdded, FOnPeerAuthenticated, FOnPeerDisconnected,
      FOnPeerPermissionsChanged: TLdPeerEvent;
    function DescribePeer(Session: TLdServerSession): TLdPeerInfo;
    procedure EmitPeer(const Event: TLdPeerEvent; const Info: TLdPeerInfo);
    procedure DeletePeer(Index: Integer; const Reason: string);
    procedure CheckPeerMutation;
    procedure Diagnostic(const Message: string);
    procedure PollCursor(NowMs: QWord);
    function CheckDesktop: Boolean;
    procedure BeginDesktopEpoch(const Reason: string);
    procedure ObserveRate(NowMs: QWord; Congested: Boolean);
    function PublishVideo(Status: TLdStatus; const Video: TLdPreparedVideo): TLdStatus;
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

implementation

uses
  lazdesk.serialization;

const
  /// Maximum wait for application authentication, in milliseconds.
  AuthTimeout = 10000;
  /// Receive inactivity or blocked control-outbox deadline, in milliseconds.
  AliveTimeout = 10000;
  /// Maximum wait for a logical frame acknowledgement, in milliseconds.
  FrameTimeout = 10000;
  /// Maximum age of an acknowledged frame for input admission, in milliseconds.
  InputAckTimeout = 3000;
  /// Maximum number of queued control messages and flush iterations.
  MaxControlMessages = 128;
  /// Default peer limit; LDMaxPeers is the hard upper bound.
  MaxSessions = 8;
  /// Deadline for pending clipboard work, in milliseconds.
  ClipboardTimeout = 2000;
  /// Number of consecutive rejected frames before closing the session.
  MaxRejectedFrames = 3;
  /// Temporary capture-loss interval before pausing video, in milliseconds.
  CapturePauseDelay = 1000;
  /// Maximum temporary capture-loss interval before stopping, in milliseconds.
  CaptureRecoveryTimeout = 30000;

function SafeSend(const T: ILdTransport; const P: ILdProtocol; Kind: TLdMessageKind;
  const Data: RawByteString): TLdStatus;
var
  S: RawByteString;
begin
  S := P.Pack(Kind, Data);
  if (S = '') or (Length(S) > T.MaxMessage) then
    Exit(lsInvalid);
  try
    Result := T.Send(S);
  except
    Result := lsFailed;
  end;
end;

constructor TLdServerSession.Create(const Transport: ILdTransport; const Protocol: ILdProtocol;
  const Auth: ILdAuthenticator; const Policy: ILdAuthorization; Codec: TLdCodec;
  const Input: ILdInputInjector; const Clipboard: ILdClipboard; AllowUnprotected: Boolean);
begin
  inherited Create;
  FState := ssClosed;
  if not ChannelAllowed(Transport, AllowUnprotected) or (Protocol = nil) or (Auth = nil) or
    (Policy = nil) then
    raise ELazDesk.Create('Session needs authenticated protected transport and policy');
  FTransport := Transport;
  FProtocol := Protocol;
  FControlOutbox := CreateMailbox(MaxControlMessages, 2 * 1024 * 1024);
  FAuth := Auth;
  FPolicy := Policy;
  FCodec := Codec;
  FInput := Input;
  FClipboard := Clipboard;
  FStarted := GetTickCount64;
  FLastRx := FStarted;
  FState := ssWaiting;
  FInputBudget := 200;
  FLastBudget := FStarted;
end;

destructor TLdServerSession.Destroy;
begin
  Close;
  inherited Destroy;
end;

function TLdServerSession.Send(Kind: TLdMessageKind; const Data: RawByteString): TLdStatus;
begin
  Result := SafeSend(FTransport, FProtocol, Kind, Data);
end;

// Reliable control messages must not be lost just because the socket worker
// is holding the outgoing lock while writing a video frame. Preserve order
// and retry the head on the owner thread. No unbounded waits or queues.
function TLdServerSession.QueueControl(Kind: TLdMessageKind;
  const Data: RawByteString): TLdStatus;
var
  Raw: RawByteString;
begin
  if FControlCount >= MaxControlMessages then
    Exit(lsFull);
  Raw := FProtocol.Pack(Kind, Data);
  if (Raw = '') or (Length(Raw) > FTransport.MaxMessage) then
    Exit(lsInvalid);
  Result := FControlOutbox.Push(Raw);
  if Result = lsOk then
  begin
    if FControlCount = 0 then
      FControlSince := GetTickCount64;
    Inc(FControlCount);
  end;
end;

procedure TLdServerSession.FlushControl;
var
  S: TLdStatus;
  I: Integer;
begin
  for I := 1 to MaxControlMessages do
  begin
    if (FState = ssClosed) or (FControlCount = 0) then
      Exit;
    if FControlPending = '' then
      if FControlOutbox.Pop(FControlPending) <> lsOk then
      begin
        Fail('Control queue unavailable');
        Exit;
      end;
    S := FTransport.Send(FControlPending);
    case S of
      lsOk:
        begin
          FControlPending := '';
          Dec(FControlCount);
          if FControlCount = 0 then
            FControlSince := 0;
        end;
      lsAgain, lsFull:
        Exit;
    else
      Fail(TransportFailure(FTransport, 'Control send failed: ' + StatusText(S)));
      Exit;
    end;
  end;
end;

procedure TLdServerSession.ReleaseInputs;
begin
  try
    if FInput <> nil then
      FInput.ReleaseAll;
  finally
    FillChar(FHeldKeys, SizeOf(FHeldKeys), 0);
    FillChar(FHeldButtons, SizeOf(FHeldButtons), 0);
  end;
end;

procedure TLdServerSession.SuspendInput;
begin
  if not FInputSuspended then
  begin
    FInputSuspended := True;
    if Controls and (FInput <> nil) then
      ReleaseInputs;
  end;
end;

procedure TLdServerSession.RetryInputRelease;
var
  Recovery: ILdInputRecovery;
  NowMs: QWord;
begin
  NowMs := GetTickCount64;
  if not Controls or (NowMs < FNextReleaseRetry) then
    Exit;
  FNextReleaseRetry := NowMs + 50;
  if Supports(FInput, ILdInputRecovery, Recovery) then
    if Recovery.RetryRelease <> lsOk then
      FInputSuspended := True;
end;

procedure TLdServerSession.SetDesktopGuard(const Guard: ILdDesktopGuard; AllowUnverified: Boolean);
begin
  FDesktopGuard := Guard;
  FAllowUnverified := AllowUnverified;
  FDesktopRevision := nil;
  FExpectedRevision := 0;
  if Supports(Guard, ILdDesktopRevision, FDesktopRevision) then
    FExpectedRevision := FDesktopRevision.Revision;
end;

function TLdServerSession.RevisionCurrent: Boolean;
begin
  Result := ((FDesktopRevision = nil) or
    (FDesktopRevision.Revision = FExpectedRevision)) and
    ((FShareRevision = nil) or (FShareRevision.ShareRevision = FExpectedShareRevision));
end;

function TLdServerSession.AccessAllowed: Boolean;
begin
  Result := DesktopAccessAllowed(FDesktopGuard, FAllowUnverified);
  if Result and (FState = ssActive) then
    Result := (FPermissions - FPolicy.Grant(FPermissions)) = [];
end;

function TLdServerSession.Controls: Boolean;
begin
  Result := (FState = ssActive) and FControlEnabled and
    ((FPermissions * [lpMouse, lpKeyboard]) <> []);
end;

procedure TLdServerSession.ResetGeometry;
begin
  SuspendInput;
  FHaveFrame := False;
  FLastAckSeq := 0;
  FLastCursorData := '';
end;

// Protocol 9: cancel unsent fragments at an epoch. Fully sent frames
// still drain their final ACK (a decoder may already own the complete frame).
procedure TLdServerSession.BeginDesktopEpoch(FirstSequence: QWord);
begin
  if (FState = ssClosed) or (FirstSequence <= FResumeFloor) then
    Exit;
  FResumeFloor := FirstSequence;
  FLayoutSent := False;
  if FDesktopRevision <> nil then
    FExpectedRevision := FDesktopRevision.Revision;
  if FShareRevision <> nil then
    FExpectedShareRevision := FShareRevision.ShareRevision;
  ResetGeometry;
  FRejectedFrames := 0;
  if (FVideoTransfer.Data <> '') and
    (FVideoTransfer.Sent < Length(FVideoTransfer.Data)) then
  begin
    FCancelledThrough := FVideoTransfer.Sequence;
    FVideoTransfer := Default(TLdVideoTransfer);
    FWaitingAck := 0;
  end;
  if FState = ssActive then
  begin
    if FClipboardPending then
    begin
      CancelClipboard;
      ReplyClipboard(lsAgain, '');
    end;
    if QueueControl(mkDesktopEpoch, PackAck(FirstSequence)) <> lsOk then
      Fail('Unable to queue desktop epoch');
  end;
end;

procedure TLdServerSession.Fail(const Reason: string);
begin
  if FLastError = '' then
    FLastError := Reason;
  Close;
end;

procedure TLdServerSession.Close;
begin
  if FState = ssClosed then
    Exit;
  try
    if Controls and (FInput <> nil) then
      ReleaseInputs;
  except
  end;
  if (FState = ssActive) and (FRecorder <> nil) then
    try
      FRecorder.Notice(FPeerId, 'disconnected');
    except
    end;
  FState := ssClosed;
  FControlEnabled := False;
  FVideoTransfer := Default(TLdVideoTransfer);
  FPermissions := [];
  FLastTextRequest := '';
  FLastTextReply := '';
  FLastShortcutRequest := '';
  FLastShortcutReply := '';
  CancelClipboard;
  FControlPending := '';
  FControlCount := 0;
  FControlSince := 0;
  if FControlOutbox <> nil then
    FControlOutbox.Close;
  try
    if FTransport <> nil then
      FTransport.Close;
  except
  end;
end;

procedure TLdServerSession.Revoke;
begin
  Close;
end;

procedure TLdServerSession.ReplyClipboard(S: TLdStatus; const Text: RawByteString);
begin
  if QueueControl(mkClipboardReply, AnsiChar(Ord(S)) + Text) <> lsOk then
    Fail('Clipboard reply queue full or invalid');
end;

procedure TLdServerSession.CancelClipboard;
var
  Cancel: ILdClipboardCancel;
begin
  if not FClipboardPending then
    Exit;
  FClipboardPending := False;
  try
    if Supports(FClipboard, ILdClipboardCancel, Cancel) then
      Cancel.CancelRead;
  except
    // Do not prevent release of the session and transport.
  end;
end;

procedure TLdServerSession.PollClipboard;
var
  S: TLdStatus;
  Value: RawByteString;
  NowMs: QWord;
begin
  if not FClipboardPending then
    Exit;
  NowMs := GetTickCount64;
  if NowMs < FClipboardNextTry then
    Exit;
  if NowMs >= FClipboardDeadline then
  begin
    CancelClipboard;
    ReplyClipboard(lsAgain, '');
    Exit;
  end;
  if not AccessAllowed or not (lpClipboardRead in FPermissions) then
  begin
    Fail('Clipboard permission or desktop access revoked');
    Exit;
  end;
  if not RevisionCurrent or ((FResumeFloor <> 0) and not FHaveFrame) then
  begin
    CancelClipboard;
    ReplyClipboard(lsAgain, '');
    Exit;
  end;
  try
    S := FClipboard.ReadText(Value);
  except
    S := lsFailed;
  end;
  if S = lsAgain then
  begin
    FClipboardNextTry := NowMs + 20;
    Exit;
  end;
  if (S = lsOk) and not ValidText(Value) then
    S := lsInvalid;
  if S <> lsOk then
  begin
    CancelClipboard;
    Value := '';
  end;
  FClipboardPending := False;
  ReplyClipboard(S, Value);
end;

function TLdServerSession.ReserveInput(Count: Integer): Boolean;
var
  NowMs: QWord;
begin
  NowMs := GetTickCount64;
  if NowMs - FLastBudget >= 1000 then
  begin
    FLastBudget := NowMs;
    FInputBudget := 200;
  end;
  Result := (Count > 0) and (Count <= FInputBudget);
  if Result then
    Dec(FInputBudget, Count);
end;

function TLdServerSession.InputFresh(Sequence: QWord): Boolean;
begin
  Result := Controls and FHaveFrame and RevisionCurrent and not FInputSuspended and (Sequence <> 0) and
    (Sequence = FLastAckSeq) and (GetTickCount64 - FLastAck <= InputAckTimeout);
  if not Result and FHaveFrame and (not RevisionCurrent or
     (GetTickCount64 - FLastAck > InputAckTimeout)) then
    SuspendInput;
end;

function TLdServerSession.InjectInput(const Event: TLdInputEvent): TLdStatus;
begin
  if not AccessAllowed then
  begin
    Fail('Desktop or permission access denied');
    Exit(lsDenied);
  end;
  if not RevisionCurrent then
  begin
    SuspendInput;
    Exit(lsAgain);
  end;
  try
    Result := FInput.Inject(Event);
  except
    Result := lsFailed;
  end;
  if Result = lsOk then
    case Event.Kind of
      ikKey: FHeldKeys[Event.Code] := Event.Down;
      ikButton: FHeldButtons[Event.Code] := Event.Down;
    end;
  if FRecorder <> nil then
    FRecorder.Input(FPeerId, Event, Result);
  if Result <> lsOk then
  begin
    if not AccessAllowed then
    begin
      Fail('Desktop or permission access denied');
      Exit;
    end;
    // The native call may already have performed part of the operation.
    // Release held input and report the error; never replay it automatically.
    FInputWarning := 'Native input failed (kind ' + IntToStr(Ord(Event.Kind)) +
      '): ' + StatusText(Result);
    SuspendInput;
  end;
end;

procedure TLdServerSession.HandleText(const Data: RawByteString);
var
  Events: TLdInputEvents;
  Receipt: TLdTextReceipt;
  I: Integer;
  Sequence: QWord;
begin
  if (Length(Data) < 17) or (Length(Data) > 16 + 4 * LDMaxInputText) or
     not DecodeInputText(Copy(Data, 17, MaxInt), Events) or
     not (lpKeyboard in FPermissions) or (FInput = nil) then
  begin
    Fail('Invalid or unauthorized text request');
    Exit;
  end;
  Sequence := Get64(Data, 1);
  Receipt := Default(TLdTextReceipt);
  Receipt.RequestId := Get64(Data, 9);
  if (Receipt.RequestId <> 0) and (Receipt.RequestId = FLastTextId) and
     (Data = FLastTextRequest) then
  begin
    if QueueControl(mkTextReceipt, FLastTextReply) <> lsOk then
      Fail('Text receipt queue full');
    Exit;
  end;
  if (Receipt.RequestId = 0) or (Receipt.RequestId <= FLastTextId) or
     (Receipt.RequestId - FLastTextId <> 1) then
  begin
    Fail('Invalid text request sequence');
    Exit;
  end;
  Receipt.Requested := Length(Events);
  if not InputFresh(Sequence) then
    Receipt.Status := lsDenied
  else if not ReserveInput(Length(Events)) then
    Receipt.Status := lsAgain
  else
  begin
    Receipt.Status := lsOk;
    for I := 0 to High(Events) do
    begin
      Receipt.Status := InjectInput(Events[I]);
      if Receipt.Status <> lsOk then
        Break;
      Inc(Receipt.Injected);
    end;
  end;
  if FState = ssClosed then
    Exit;
  if FRecorder <> nil then
    FRecorder.Receipt(FPeerId, Receipt);
  FLastTextId := Receipt.RequestId;
  FLastTextRequest := Data;
  FLastTextReply := PackTextReceipt(Receipt);
  if (FLastTextReply = '') or (QueueControl(mkTextReceipt, FLastTextReply) <> lsOk) then
    Fail('Unable to queue text receipt');
end;

function TLdServerSession.ShortcutReady: TLdStatus;
var
  Gate: ILdInputShortcutGate;
  Recovery: ILdInputRecovery;
  I: Integer;
begin
  if Supports(FInput, ILdInputShortcutGate, Gate) then
    Exit(Gate.ShortcutReady);
  if Supports(FInput, ILdInputRecovery, Recovery) and (Recovery.RetryRelease <> lsOk) then
    Exit(lsAgain);
  for I := Low(FHeldKeys) to High(FHeldKeys) do
    if FHeldKeys[I] then
      Exit(lsAgain);
  for I := Low(FHeldButtons) to High(FHeldButtons) do
    if FHeldButtons[I] then
      Exit(lsAgain);
  Result := lsOk;
end;

procedure TLdServerSession.HandleShortcut(const Data: RawByteString);
var
  Keys: TLdShortcutKeys;
  Events: TLdInputEvents;
  Receipt: TLdShortcutReceipt;
  I: Integer;
begin
  if (Length(Data) < 17) or (Length(Data) > 16 + LDMaxShortcutKeys) or
     not UnpackShortcutKeys(Copy(Data, 17, MaxInt), Keys) or
     not BuildShortcut(Keys, Events) or not (lpKeyboard in FPermissions) or
     (FInput = nil) then
  begin
    Fail('Invalid or unauthorized shortcut request');
    Exit;
  end;
  Receipt := Default(TLdShortcutReceipt);
  Receipt.RequestId := Get64(Data, 9);
  if (Receipt.RequestId <> 0) and (Receipt.RequestId = FLastShortcutId) and
     (Data = FLastShortcutRequest) then
  begin
    if QueueControl(mkShortcutReceipt, FLastShortcutReply) <> lsOk then
      Fail('Shortcut receipt queue full');
    Exit;
  end;
  if (Receipt.RequestId = 0) or (Receipt.RequestId <= FLastShortcutId) or
     (Receipt.RequestId - FLastShortcutId <> 1) then
  begin
    Fail('Invalid shortcut request sequence');
    Exit;
  end;
  Receipt.Requested := Length(Events);
  if not InputFresh(Get64(Data, 1)) then
    Receipt.Status := lsDenied
  else
  begin
    Receipt.Status := ShortcutReady;
    if (Receipt.Status = lsOk) and not ReserveInput(Length(Events)) then
      Receipt.Status := lsAgain;
    if Receipt.Status = lsOk then
      for I := 0 to High(Events) do
      begin
        Receipt.Status := InjectInput(Events[I]);
        if Receipt.Status <> lsOk then
          Break;
        Inc(Receipt.Applied);
      end;
  end;
  if FState = ssClosed then
    Exit;
  if FRecorder <> nil then
    FRecorder.Notice(FPeerId, RawByteString('shortcut result=' + StatusText(Receipt.Status) +
      ' applied=' + IntToStr(Receipt.Applied) + '/' + IntToStr(Receipt.Requested)));
  FLastShortcutId := Receipt.RequestId;
  FLastShortcutRequest := Data;
  FLastShortcutReply := PackShortcutReceipt(Receipt);
  if (FLastShortcutReply = '') or (QueueControl(mkShortcutReceipt, FLastShortcutReply) <> lsOk) then
    Fail('Unable to queue shortcut receipt');
end;

procedure TLdServerSession.Handle(const Msg: TLdMessage;
  ControlAvailable, ClipboardAvailable: Boolean);
var
  Requested, Granted: TLdPermissions;
  E: TLdInputEvent;
  Seq: QWord;
  S: TLdStatus;
begin
  if not AccessAllowed then
  begin
    Fail('Desktop or permission access denied');
    Exit;
  end;
  if FState = ssWaiting then
  begin
    if (Msg.Kind <> mkHello) or (Length(Msg.Data) < 3) or
      (Length(Msg.Data) > 258) then
    begin
      Fail('Invalid Hello message');
      Exit;
    end;
    if Ord(Msg.Data[1]) <> Ord(FCodec) then
    begin
      Fail('Codec mismatch');
      Exit;
    end;
    // Bit 7 is initial view-only intent; the lower bits are permissions.
    if not ParsePermissions(Ord(Msg.Data[2]) and $7f, Requested) then
    begin
      Fail('Invalid requested permissions');
      Exit;
    end;
    if not FAuth.Authenticate(Copy(Msg.Data, 3, Length(Msg.Data) - 2), Granted) then
    begin
      // Never log the received token or other message contents.
      Fail('Authentication rejected (check token)');
      Exit;
    end;
    Granted := Granted * Requested;
    FPermissions := Granted * FPolicy.Grant(Granted);
    if (FInput = nil) or (not ControlAvailable and ((Ord(Msg.Data[2]) and $80) = 0)) then
      FPermissions := FPermissions - [lpKeyboard, lpMouse];
    FControlEnabled := ((Ord(Msg.Data[2]) and $80) = 0) and
      ((FPermissions * [lpKeyboard, lpMouse]) <> []);
    if FClipboard = nil then
      FPermissions := FPermissions - [lpClipboardRead, lpClipboardWrite];
    if not (lpView in FPermissions) then
    begin
      Fail('View permission denied');
      Exit;
    end;
    S := QueueControl(mkAccepted, AnsiChar(Ord(FCodec)) + AnsiChar(PermissionBits(FPermissions)));
    if S <> lsOk then
    begin
      Fail('Unable to send Accepted: ' + StatusText(S));
      Exit;
    end;
    FState := ssActive;
    FAuthenticatedAt := GetTickCount64;
    if FRecorder <> nil then
      FRecorder.Notice(FPeerId, RawByteString('connected control=' +
        BoolToStr(FControlEnabled, True)));
    if (FResumeFloor <> 0) and
       (QueueControl(mkDesktopEpoch, PackAck(FResumeFloor)) <> lsOk) then
      Fail('Unable to queue initial desktop epoch');
    Exit;
  end;
  case Msg.Kind of
    mkControlRequest:
      begin
        if (Length(Msg.Data) <> 1) or (Ord(Msg.Data[1]) > 1) then
        begin
          Fail('Invalid control request');
          Exit;
        end;
        if Msg.Data[1] = #0 then
        begin
          if Controls and (FInput <> nil) then
            ReleaseInputs;
          FControlEnabled := False;
        end
        else if ControlAvailable and (FInput <> nil) and
          ((FPermissions * [lpMouse, lpKeyboard]) <> []) then
          FControlEnabled := True;
        if FRecorder <> nil then
          FRecorder.Notice(FPeerId, RawByteString('control=' +
            BoolToStr(FControlEnabled, True)));
        // Authorization is distinct from intent; InputFresh still requires
        // current desktop revision and ACK. A paused viewer may opt out.
        if QueueControl(mkControlState, AnsiChar(Ord(FControlEnabled))) <> lsOk then
          Fail('Control state queue full');
      end;
    mkHeartbeat:
      if Msg.Data <> '' then
        Fail('Invalid heartbeat')
      else if QueueControl(mkHeartbeat, '') <> lsOk then
        Fail('Heartbeat reply queue full');
    mkVideoProgress:
      begin
        // Reverse-direction credits can already be in flight when an epoch
        // cancels the unsent suffix. They cannot replenish a new transfer.
        if (Length(Msg.Data) = 12) and (Get64(Msg.Data, 1) <> 0) and
           (Get64(Msg.Data, 1) <= FCancelledThrough) then
             Exit;
        if not AcceptVideoProgress(FVideoTransfer, Msg.Data) then
          Fail('Invalid video fragment acknowledgement')
        else
          FAckTime := GetTickCount64;
      end;
    mkFrameAck:
      begin
        if not UnpackAck(Msg.Data, Seq) or (FWaitingAck = 0) or
           (Seq <> FWaitingAck) or ((FVideoTransfer.Data <> '') and
           not VideoTransferComplete(FVideoTransfer)) then
        begin
          Fail('Invalid frame acknowledgement');
          Exit;
        end;
        FWaitingAck := 0;
        FVideoTransfer := Default(TLdVideoTransfer);
        if (Seq < FResumeFloor) or not RevisionCurrent then
          Exit;  // old authorized transfer drained, no input/reference restored
        FRejectedFrames := 0;
        FHaveFrame := True;
        FInputSuspended := False;
        FLastAck := GetTickCount64;
        Inc(FAckCount);
        FLastAckDuration := FLastAck - FVideoStarted;
        FLastAckSeq := Seq;
      end;
    mkFrameNack:
      begin
        if not UnpackAck(Msg.Data, Seq) or (FWaitingAck = 0) or
           (Seq <> FWaitingAck) or ((FVideoTransfer.Data <> '') and
           not VideoTransferComplete(FVideoTransfer)) then
        begin
          Fail('Invalid frame rejection');
          Exit;
        end;
        if (Seq < FResumeFloor) or not RevisionCurrent then
        begin
          FWaitingAck := 0;
          FVideoTransfer := Default(TLdVideoTransfer);
          Exit;
        end;
        Inc(FRejectedFrames);
        if FRejectedFrames >= MaxRejectedFrames then
        begin
          Fail('Repeated video decoding or presentation failures');
          Exit;
        end;
        FWaitingAck := 0;
        FVideoTransfer := Default(TLdVideoTransfer);
        ResetGeometry;
        // No valid base: the next publication must be a complete image.
      end;
    mkTextRequest:
      HandleText(Msg.Data);
    mkShortcutRequest:
      HandleShortcut(Msg.Data);
    mkResetInput:
      begin
        if Msg.Data <> '' then
        begin
          Fail('Invalid input reset');
          Exit;
        end;
        if Controls and (FInput <> nil) then
        begin
          ReleaseInputs;
          if FRecorder <> nil then
            FRecorder.Notice(FPeerId, 'input reset');
        end;
      end;
    mkInput:
      begin
        if (Length(Msg.Data) <> 22) or
           not UnpackInput(Copy(Msg.Data, 9, 14), E) or (FInput = nil) then
        begin
          Fail('Invalid input event');
          Exit;
        end;
        if ((E.Kind in [ikMove, ikButton, ikWheel]) and not (lpMouse in FPermissions)) or
           ((E.Kind in [ikKey, ikText]) and not (lpKeyboard in FPermissions)) then
        begin
          Fail('Input permission denied');
          Exit;
        end;
        if not InputFresh(Get64(Msg.Data, 1)) then
          Exit;
        if not ReserveInput(1) then
        begin
          // Motion is disposable; for other events release held input instead
          // of dropping an unmatched key-up or disconnecting for a short burst.
          if E.Kind <> ikMove then
            SuspendInput;
          Exit;
        end;
        InjectInput(E);
      end;
    mkClipboardRead:
      begin
        if (Msg.Data <> '') or not (lpClipboardRead in FPermissions) then
        begin
          Fail('Clipboard read denied or invalid');
          Exit;
        end;
        if FClipboardPending then
        begin
          Fail('Overlapping clipboard requests');
          Exit;
        end;
        if not ClipboardAvailable or not RevisionCurrent or
           ((FResumeFloor <> 0) and not FHaveFrame) then
          ReplyClipboard(lsAgain, '')
        else
        begin
          FClipboardPending := True;
          FClipboardDeadline := GetTickCount64 + ClipboardTimeout;
          FClipboardNextTry := 0;
          PollClipboard;
        end;
      end;
    mkClipboardWrite:
      begin
        if not (lpClipboardWrite in FPermissions) or not ValidText(Msg.Data) then
        begin
          Fail('Clipboard write denied or invalid');
          Exit;
        end;
        if FClipboardPending then
        begin
          Fail('Overlapping clipboard requests');
          Exit;
        end;
        if not ClipboardAvailable or not RevisionCurrent or
           ((FResumeFloor <> 0) and not FHaveFrame) then
          ReplyClipboard(lsAgain, '')
        else
        begin
          try
            S := FClipboard.WriteText(Msg.Data);
          except
            S := lsFailed;
          end;
          ReplyClipboard(S, '');
        end;
      end;
    mkClose:
      Fail('Client requested close');
  else
    Fail('Unexpected message kind ' + IntToStr(Ord(Msg.Kind)));
  end;
end;

procedure TLdServerSession.Poll(ControlAvailable, ClipboardAvailable: Boolean);
var
  I: Integer;
  Raw: RawByteString;
  M: TLdMessage;
  S: TLdStatus;
  NowMs: QWord;
begin
  if FState = ssClosed then
    Exit;
  try
    NowMs := GetTickCount64;
    if not AccessAllowed then
      Fail('Desktop or permission access denied')
    else if not FTransport.Connected then
      Fail(TransportFailure(FTransport, 'Transport disconnected'))
    else if (FState = ssWaiting) and (NowMs - FStarted > AuthTimeout) then
      Fail('Authentication timeout');
    if FState = ssClosed then
      Exit;
    FlushControl;
    if FState = ssClosed then
      Exit;
    RetryInputRelease;
    // Drain a bounded input burst before judging ACK/heartbeat deadlines.
    for I := 1 to 128 do
    begin
      S := FTransport.Receive(Raw);
      if S = lsAgain then
        Break;
      if (S <> lsOk) or not FProtocol.Unpack(Raw, M) then
      begin
        if S <> lsOk then
          Fail(TransportFailure(FTransport, 'Receive error: ' + StatusText(S)))
        else
          Fail('Invalid incoming message');
        Exit;
      end;
      FLastRx := GetTickCount64;
      Handle(M, ControlAvailable, ClipboardAvailable);
      if FState = ssClosed then
        Exit;
    end;
    PollClipboard;
    if FState = ssClosed then
      Exit;
    NowMs := GetTickCount64;
    if NowMs - FLastRx > AliveTimeout then
      Fail('Receive timeout')
    else if (FWaitingAck <> 0) and (NowMs - FAckTime > FrameTimeout) then
      Fail('Frame acknowledgement timeout')
    else if (FControlCount > 0) and (NowMs - FControlSince > AliveTimeout) then
      Fail('Control send timeout');
    if FState = ssClosed then
      Exit;
    // Release stale input even if the viewer sends no new keyboard event.
    if Controls and FHaveFrame and (not RevisionCurrent or
       (NowMs - FLastAck > InputAckTimeout)) then
      SuspendInput;
    FlushControl;
    FlushVideo;
  except
    on E: Exception do
      Fail('Exception while processing session (' + E.ClassName + ')');
  end;
end;

procedure TLdServerSession.FlushVideo;
var
  I, NextOffset: Integer;
  Body: RawByteString;
  S: TLdStatus;
begin
  if (FState <> ssActive) or (FControlCount <> 0) or (FVideoTransfer.Data = '') then
    Exit;
  if not AccessAllowed then
  begin
    Fail('Desktop or permission access denied');
    Exit;
  end;
  for I := 1 to LDVideoWindow do
  begin
    if not RevisionCurrent then
      Exit;
    S := NextVideoFragment(FVideoTransfer, Body, NextOffset);
    if S = lsAgain then
      Exit;
    if S = lsOk then
      S := Send(mkVideoFragment, Body);
    if S in [lsAgain, lsFull] then
      Exit;
    if S <> lsOk then
    begin
      Fail(TransportFailure(FTransport, 'Video fragment send failed: ' + StatusText(S)));
      Exit;
    end;
    FVideoTransfer.Sent := NextOffset;
  end;
end;

function TLdServerSession.ReadyForFrame: Boolean;
begin
  Result := (FState = ssActive) and (lpView in FPermissions) and
    (FWaitingAck = 0) and (FControlCount = 0);
end;

function TLdServerSession.PublishData(Kind: TLdMessageKind; Seq: QWord;
  const Data: RawByteString): TLdStatus;
begin
  if not ReadyForFrame then
    Exit(lsAgain);
  if not AccessAllowed then
  begin
    Close;
    Exit(lsDenied);
  end;
  if not RevisionCurrent then
    Exit(lsAgain);
  if (Seq = 0) or (Seq < FResumeFloor) or (Seq <= FLastAckSeq) or
     ((FResumeFloor <> 0) and not FHaveFrame and (Kind <> mkFrame)) or (Data = '') or
     (Length(Data) > LDMaxVideoBody) then
    Exit(lsInvalid);
  if (Length(Data) > LDVideoChunk) or (Length(Data) > FTransport.MaxMessage - 8) then
    Result := BeginVideoTransfer(Kind, Seq, Data, FTransport.MaxMessage, FVideoTransfer)
  else
    Result := Send(Kind, Data);
  if Result = lsOk then
  begin
    FWaitingAck := Seq;
    FAckTime := GetTickCount64;
    FVideoStarted := FAckTime;
  end
  else if not (Result in [lsFull, lsAgain]) then
    Fail(TransportFailure(FTransport, 'Video send failed: ' + StatusText(Result)));
end;

function TLdServerSession.Publish(const Encoded: TLdEncoded): TLdStatus;
begin
  if (Encoded.Codec <> FCodec) or not Encoded.KeyFrame then
    Exit(lsInvalid);
  Result := PublishData(mkFrame, Encoded.Info.Sequence, PackEncoded(Encoded));
end;

function TLdServerSession.PublishCursor(const Data: RawByteString): TLdStatus;
begin
  if (FState <> ssActive) or not FHaveFrame or (FControlCount <> 0) or
     (Data = FLastCursorData) then
    Exit(lsAgain);
  if not AccessAllowed then
  begin
    Close;
    Exit(lsDenied);
  end;
  if not RevisionCurrent then
    Exit(lsAgain);
  Result := Send(mkCursor, Data);
  if Result = lsOk then
    FLastCursorData := Data
  else if not (Result in [lsAgain, lsFull]) then
    Fail(TransportFailure(FTransport, 'Cursor send failed: ' + StatusText(Result)));
end;

constructor TLdRemoteServer.Create(const Capture: ILdCapture; const Encoder: ILdEncoder;
  const Auth: ILdAuthenticator; const Policy: ILdAuthorization; FPS: Integer;
  const Input: ILdInputInjector; const Clipboard: ILdClipboard; AllowUnprotected: Boolean);
begin
  inherited Create;
  if (Capture = nil) or (Encoder = nil) or (Auth = nil) or (Policy = nil) or (FPS < 1) or
    (FPS > 60) then
    raise ELazDesk.Create('Invalid server configuration');
  FCapture := Capture;
  FEncoder := Encoder;
  FEncoderCodec := Encoder.Codec;
  FAuth := Auth;
  FPolicy := Policy;
  FInput := Input;
  FClipboard := Clipboard;
  FPeriod := 1000 div FPS;
  FAllowUnprotected := AllowUnprotected;
  FTargetFPS := FPS;
  FPeerLimit := MaxSessions;
  FStats.FPS := FPS;
  if Supports(Encoder, ILdEncoderQuality, FQualityControl) then
    FStats.Quality := FQualityControl.Quality;
  // Native sources expose a guard; synthetic and custom sources may be host-guarded.
  Supports(Capture, ILdDesktopGuard, FDesktopGuard);
  if Supports(FDesktopGuard, ILdDesktopRevision, FDesktopRevision) then
    FObservedRevision := FDesktopRevision.Revision;
  if Supports(Capture, ILdShareRevision, FShareRevision) then
    FObservedShareRevision := FShareRevision.ShareRevision;
  FUseDamage := FEncoderCodec <> lcH264;
  FDamage := CreateDamageDetector(64);
end;

destructor TLdRemoteServer.Destroy;
begin
  StopSharing;
  FSharedInput := nil;
  FRate.Free;
  inherited Destroy;
end;

procedure TLdRemoteServer.EnableSharedControl;
begin
  if FStopped or (Length(FSessions) <> 0) or (FInput = nil) then
    raise ELazDesk.Create('Configure shared control before accepting peers');
  if FSharedInput = nil then
    FSharedInput := CreateSharedInput(FInput);
end;

procedure TLdRemoteServer.SetListener(const Listener: ILdListener);
begin
  if FStopped or (FListener <> nil) then
    raise ELazDesk.Create('Listener already assigned or sharing stopped');
  FListener := Listener;
end;

procedure TLdRemoteServer.SetDesktopGuard(const Guard: ILdDesktopGuard; AllowUnverified: Boolean);
begin
  if (Length(FSessions) <> 0) or FStopped then
    raise ELazDesk.Create('Set guard before accepting sessions');
  FDesktopGuard := Guard;
  FAllowUnverified := AllowUnverified;
  FDesktopRevision := nil;
  FObservedRevision := 0;
  if Supports(Guard, ILdDesktopRevision, FDesktopRevision) then
    FObservedRevision := FDesktopRevision.Revision;
end;

procedure TLdRemoteServer.BeginDesktopEpoch(const Reason: string);
var
  I: Integer;
  FirstSequence: QWord;
begin
  if FSeq = High(QWord) then
  begin
    StopSharing;
    Exit;
  end;
  FirstSequence := FSeq + 1;
  FPrevious := Default(TLdFrame);
  FLastSourceSequence := 0;
  FLastRefresh := 0;
  FNextFrame := 0;
  FDesktopPaused := True;
  if FEncodeWorker <> nil then
  begin
    if FEncodeWorker.Busy then
      FDiscardEncode := True;
    FEncodeWorker.ResetCache;
  end;
  if FirstSequence > FResumeFloor then
  begin
    FResumeFloor := FirstSequence;
    Inc(FStats.DesktopEpochs);
    if FRecorder <> nil then
    begin
      FRecorder.Notice(0, 'desktop paused');
      FRecorder.Cursor(Default(TLdCursor));
    end;
    Diagnostic('Desktop paused; new video epoch at sequence ' +
      IntToStr(FResumeFloor) + ': ' + Reason);
    for I := 0 to High(FSessions) do
      FSessions[I].BeginDesktopEpoch(FirstSequence);
  end
  else
    // No new capture has been submitted, but a further native revision may
    // have happened. Update each peer's revision without a duplicate marker.
    for I := 0 to High(FSessions) do
    begin
      FSessions[I].FExpectedRevision := FObservedRevision;
      FSessions[I].FExpectedShareRevision := FObservedShareRevision;
    end;
end;

function TLdRemoteServer.CheckDesktop: Boolean;
var
  NativeRevision, ShareRevision: QWord;
    Access: TLdDesktopAccessInfo;
begin
  if FStopped then
    Exit(False);
  Access := QueryDesktopAccess(FDesktopGuard);
  Result := (Access.Status = lsOk) or (FAllowUnverified and (Access.Status = lsUnsupported));
  if not Result then
  begin
    if Access.Diagnostic <> '' then
      Diagnostic('Desktop access: ' + Access.Diagnostic);
    Exit;
  end;
  NativeRevision := 0;
  ShareRevision := 0;
  if FDesktopRevision <> nil then
    NativeRevision := FDesktopRevision.Revision;
  if FShareRevision <> nil then
    ShareRevision := FShareRevision.ShareRevision;
  if (NativeRevision <> FObservedRevision) or (ShareRevision <> FObservedShareRevision) then
  begin
    FObservedRevision := NativeRevision;
    FObservedShareRevision := ShareRevision;
    BeginDesktopEpoch('Native desktop or applied share geometry changed');
    Result := not FStopped;
  end;
end;

procedure TLdRemoteServer.SetCursorProvider(const Provider: ILdCursorProvider);
begin
  if Length(FSessions) <> 0 then
    raise ELazDesk.Create('Set cursor provider before sessions');
  FCursorProvider := Provider;
  FNextCursor := 0;
end;

procedure TLdRemoteServer.PollCursor(NowMs: QWord);
var
  I: Integer;
  C: TLdCursor;
  S: TLdStatus;
  Data: RawByteString;
  Wanted: Boolean;
begin
  if FDesktopPaused or (FCursorProvider = nil) or (NowMs < FNextCursor) then
    Exit;
  Wanted := False;
  for I := 0 to High(FSessions) do
    if (FSessions[I].State = ssActive) and FSessions[I].FHaveFrame then
    begin
      Wanted := True;
      Break;
    end;
  if not Wanted then
    Exit;
  FNextCursor := NowMs + 33;
  try
    S := FCursorProvider.ReadCursor(C);
  except
    S := lsFailed;
  end;
  if S = lsDenied then
  begin
    StopSharing;
    Exit;
  end;
  if S <> lsOk then
    C := Default(TLdCursor);  // clear stale overlay on unsupported/transient status
  if not CheckDesktop then
  begin
    StopSharing;
    Exit;
  end;
  if FDesktopPaused then
    Exit;
  if FRecorder <> nil then
    FRecorder.Cursor(C);
  Data := PackCursor(C);
  if Data = '' then
    Data := PackCursor(Default(TLdCursor));
  for I := 0 to High(FSessions) do
    if FSessions[I].PublishCursor(Data) = lsOk then
      Inc(FStats.CursorUpdates);
end;

procedure TLdRemoteServer.EnableDamage(Enabled: Boolean);
begin
  if (FEncodeWorker <> nil) and FEncodeWorker.Busy then
    raise ELazDesk.Create('Cannot reconfigure damage during encoding');
  FUseDamage := Enabled and (FEncoderCodec <> lcH264);
  FPrevious := Default(TLdFrame);
  if FEncodeWorker <> nil then
    FEncodeWorker.ResetCache;
end;

procedure TLdRemoteServer.EnableAsyncEncoding(TileSize: Integer; const Budget: ILdQueueBudget);
begin
  if FStopped or (Length(FSessions) <> 0) or (FEncodeWorker <> nil) then
    raise ELazDesk.Create('Configure encoding worker before accepting peers');
  FEncodeWorker := TLdEncodeWorker.Create(FEncoder, FDamage, TileSize, Budget);
end;

procedure TLdRemoteServer.EnableTileCache;
begin
  if FStopped or (Length(FSessions) <> 0) or (FEncodeWorker = nil) or
     (FEncoderCodec = lcH264) then
    raise ELazDesk.Create('Configure tile cache and async encoding before accepting peers');
  FUseTileCache := True;
  FPrevious := Default(TLdFrame);
  FEncodeWorker.ResetCache;
end;

procedure TLdRemoteServer.EnableAdaptive(MinFPS: Integer; MinQuality: Integer);
var
  MaxQuality: Integer;
  NewRate: TLdAdaptiveRate;
begin
  if FStopped or (Length(FSessions) <> 0) then
    raise ELazDesk.Create('Configure adaptation before accepting peers');
  MaxQuality := 0;
  if MinQuality <> 0 then
  begin
    if FQualityControl = nil then
      raise ELazDesk.Create('Encoder does not support quality adjustment');
    MaxQuality := FQualityControl.Quality;
  end;
  NewRate := TLdAdaptiveRate.Create(MinFPS, FTargetFPS, MinQuality, MaxQuality);
  FRate.Free;
  FRate := NewRate;
end;

function TLdRemoteServer.Stats: TLdServerStats;
var
  I: Integer;
  Cache: TLdTileCacheStats;
begin
  Result := FStats;
  if FEncodeWorker <> nil then
  begin
    Cache := FEncodeWorker.TileStats;
    Result.TileCacheBytes := Cache.RetainedBytes;
    Result.TileCachePeakBytes := Cache.PeakBytes;
    Result.TileCacheBudgetDrops := Cache.BudgetDrops;
  end;
  for I := 0 to High(FSessions) do
    if FSessions[I].State = ssActive then
    begin
      Inc(Result.ActivePeers);
      if FSessions[I].FWaitingAck <> 0 then
        Inc(Result.OutstandingFrames);
    end;
end;

procedure TLdRemoteServer.SetRecorder(const Recorder: ILdSessionRecorder);
var
  I: Integer;
  Layout: TLdDisplayLayout;
begin
  if FRecorder = Recorder then
    Exit;
  if (Recorder <> nil) and not CheckDesktop then
    raise ELazDesk.Create('Cannot record a stopped or unauthorized desktop');
  FRecorder := Recorder;
  for I := 0 to High(FSessions) do
    FSessions[I].FRecorder := Recorder;
  if Recorder = nil then
    Exit;
  for I := 0 to High(FSessions) do
    if FSessions[I].State = ssActive then
      Recorder.Notice(FSessions[I].FPeerId, RawByteString('attached control=' +
        BoolToStr(FSessions[I].Controls, True)));
  if not FDesktopPaused and ValidFrame(FPrevious) and
     UnpackDisplayLayout(FLayoutData, Layout) then
    Recorder.Frame(FPrevious, Layout, FResumeFloor);
  FNextCursor := 0;
end;

procedure TLdRemoteServer.ObserveRate(NowMs: QWord; Congested: Boolean);
begin
  if Congested then
    Inc(FStats.CongestedTicks);
  if (FRate = nil) or not FRate.Observe(NowMs, Congested) then
    Exit;
  FStats.FPS := FRate.FPS;
  FPeriod := 1000 div FStats.FPS;
  if (FRate.Quality <> 0) and (FRate.Quality <> FStats.Quality) then
  begin
    Require(FQualityControl.SetQuality(FRate.Quality), 'Encoder quality');
    FStats.Quality := FRate.Quality;
    FPrevious := Default(TLdFrame);  // refresh entire image at the new quality
    if FEncodeWorker <> nil then
      FEncodeWorker.ResetCache;
  end;
end;

procedure TLdRemoteServer.StopSharing;
begin
  CheckPeerMutation;
  if FStopped then
    Exit;
  FStopped := True;
  RevokeAll;
  try
    if FListener <> nil then
      FListener.Close;
  except
  end;
  FListener := nil;
  // Revoke network access before waiting for any running codec operation.
  FreeAndNil(FEncodeWorker);
  FPrevious := Default(TLdFrame);
end;

procedure TLdRemoteServer.Diagnostic(const Message: string);
begin
  if Assigned(FOnDiagnostic) then
    try
      FOnDiagnostic(Message);
    except
      // An application log handler must not interrupt session cleanup.
    end;
end;

procedure TLdRemoteServer.CheckPeerMutation;
begin
  if FInPeerEvent then
    raise ELazDesk.Create('Peer callbacks are read-only');
end;

function TLdRemoteServer.DescribePeer(Session: TLdServerSession): TLdPeerInfo;
begin
  Result := Default(TLdPeerInfo);
  Result.ID := Session.FPeerId;
  Result.State := Session.State;
  Result.Permissions := Session.Permissions;
  Result.ConnectedAt := Session.FStarted;
  Result.AuthenticatedAt := Session.FAuthenticatedAt;
  Result.LastAckSequence := Session.LastAckSequence;
  Result.LastError := Session.LastError;
end;

procedure TLdRemoteServer.EmitPeer(const Event: TLdPeerEvent; const Info: TLdPeerInfo);
begin
  if not Assigned(Event) then
    Exit;
  FInPeerEvent := True;
  try
    try
      Event(Self, Info);
    except
    end;
  finally
    FInPeerEvent := False;
  end;
end;

procedure TLdRemoteServer.SetPeerLimit(Value: Integer);
begin
  CheckPeerMutation;
  // The fragment/encode cache supports at most LDMaxPeers concurrent bases.
  if (Value < 1) or (Value > LDMaxPeers) or (Value < Length(FSessions)) then
    raise ELazDesk.Create('Invalid peer limit');
  FPeerLimit := Value;
end;

procedure TLdRemoteServer.AddPeer(const Transport: ILdTransport);
var
  ID: QWord;
begin
  TryAddPeer(Transport, ID);
end;

function TLdRemoteServer.TryAddPeer(const Transport: ILdTransport; out PeerID: QWord): TLdStatus;
var
  S: TLdServerSession;
  PeerInput: ILdInputInjector;
  I: Integer;
begin
  CheckPeerMutation;
  PeerID := 0;
  if Transport = nil then
    Exit(lsInvalid);
  // Do not close an existing peer when its transport is submitted twice.
  for I := 0 to High(FSessions) do
    if FSessions[I].FTransport = Transport then
      Exit(lsInvalid);
  if FStopped or not Transport.Connected then
    Result := lsClosed
  else if not CheckDesktop then
    Result := lsDenied
  else if Length(FSessions) >= FPeerLimit then
    Result := lsFull
  else if not ChannelAllowed(Transport, FAllowUnprotected) then
    Result := lsDenied
  else if FPeerCounter = High(QWord) then
    Result := lsFull
  else
    Result := lsOk;
  if Result <> lsOk then
  begin
    Diagnostic('Peer rejected: ' + StatusText(Result));
    Transport.Close;
    Exit;
  end;
  PeerInput := FInput;
  if FSharedInput <> nil then
    PeerInput := FSharedInput.NewPeer;
  S := TLdServerSession.Create(Transport, CreateProtocol, FAuth, FPolicy,
    FEncoderCodec, PeerInput, FClipboard, FAllowUnprotected);
  try
    Inc(FPeerCounter);
    S.FPeerId := FPeerCounter;
    S.FRecorder := FRecorder;
    S.SetDesktopGuard(FDesktopGuard, FAllowUnverified);
    S.FShareRevision := FShareRevision;
    S.FExpectedShareRevision := FObservedShareRevision;
    if FResumeFloor <> 0 then
      S.BeginDesktopEpoch(FResumeFloor);
    SetLength(FSessions, Length(FSessions) + 1);
    FSessions[High(FSessions)] := S;
    PeerID := S.FPeerId;
  except
    S.Free;
    raise;
  end;
  Diagnostic('Transport accepted; waiting for LazDesk Hello');
  EmitPeer(FOnPeerAdded, DescribePeer(S));
end;

function TLdRemoteServer.ClientCount: Integer;
begin
  Result := Length(FSessions);
end;

function TLdRemoteServer.GetPeerInfo(PeerID: QWord; out Info: TLdPeerInfo): Boolean;
var
  I: Integer;
begin
  Info := Default(TLdPeerInfo);
  for I := 0 to High(FSessions) do
    if FSessions[I].FPeerId = PeerID then
    begin
      Info := DescribePeer(FSessions[I]);
      Exit(True);
    end;
  Result := False;
end;

function TLdRemoteServer.Peers: TLdPeerInfos;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(FSessions));
  for I := 0 to High(FSessions) do
    Result[I] := DescribePeer(FSessions[I]);
end;

procedure TLdRemoteServer.DeletePeer(Index: Integer; const Reason: string);
var
  I: Integer;
  Session: TLdServerSession;
  Info: TLdPeerInfo;
begin
  Session := FSessions[Index];
  Info := DescribePeer(Session);
  if Info.LastError = '' then
    Info.LastError := Reason;
  Info.State := ssClosed;
  Info.Permissions := [];
  for I := Index to High(FSessions) - 1 do
    FSessions[I] := FSessions[I + 1];
  SetLength(FSessions, Length(FSessions) - 1);
  try
    Session.Free;
  except
  end;
  // No consumer can use the differential base once the last peer leaves.
  // Keep the source/preview alive but release cached server-side pixels.
  if Length(FSessions) = 0 then
  begin
    FPrevious := Default(TLdFrame);
    FLastSourceSequence := 0;
    FLastRefresh := 0;
    FNextFrame := 0;
    if FEncodeWorker <> nil then
    begin
      if FEncodeWorker.Busy then
        FDiscardEncode := True;
      FEncodeWorker.ResetCache;
    end;
  end;
  EmitPeer(FOnPeerDisconnected, Info);
end;

function TLdRemoteServer.RemovePeer(PeerID: QWord): TLdStatus;
var
  I: Integer;
begin
  CheckPeerMutation;
  for I := 0 to High(FSessions) do
    if FSessions[I].FPeerId = PeerID then
    begin
      DeletePeer(I, 'Removed by host');
      Exit(lsOk);
    end;
  Result := lsInvalid;
end;

procedure TLdRemoteServer.RevokeAll;
begin
  CheckPeerMutation;
  while Length(FSessions) <> 0 do
    DeletePeer(High(FSessions), 'Sharing revoked');
end;

function TLdRemoteServer.StreamOptions: TLdStreamOptions;
begin
  Result.FPS := FTargetFPS;
  Result.Quality := FStats.Quality;
  Result.EnableDamage := FUseDamage;
  Result.EnableTileCache := FUseTileCache;
end;

function TLdRemoteServer.ValidateStreamOptions(const Options: TLdStreamOptions): TLdStatus;
begin
  if FStopped then
    Exit(lsClosed);
  if (Options.FPS < 1) or (Options.FPS > 60) or (Options.Quality < 0) or
    (Options.Quality > 100) then
      Exit(lsInvalid);
  if Options.EnableDamage and (FEncoderCodec = lcH264) then
    Exit(lsUnsupported);
  if Options.EnableTileCache and ((FEncodeWorker = nil) or not Options.EnableDamage) then
    Exit(lsUnsupported);
  if (Options.Quality <> 0) and (FQualityControl = nil) then
    Exit(lsUnsupported);
  Result := lsOk;
end;

function TLdRemoteServer.Configure(const Options: TLdStreamOptions): TLdStatus;
var
  ResetVideo: Boolean;
begin
  CheckPeerMutation;
  Result := ValidateStreamOptions(Options);
  if Result <> lsOk then
    Exit;
  if (FRate = nil) and (Options.FPS = FTargetFPS) and
    ((Options.Quality = 0) or (Options.Quality = FStats.Quality)) and
    (Options.EnableDamage = FUseDamage) and (Options.EnableTileCache = FUseTileCache) then
    Exit(lsOk);
  ResetVideo := ((Options.Quality <> 0) and (Options.Quality <> FStats.Quality)) or
    (Options.EnableDamage <> FUseDamage) or (Options.EnableTileCache <> FUseTileCache);
  // Cadence is owner-thread state. Only changes affecting encoding require a drained worker.
  if ResetVideo and (FEncodeWorker <> nil) and FEncodeWorker.Busy then
    Exit(lsAgain);
  if (Options.Quality <> 0) and (Options.Quality <> FStats.Quality) then
  begin
    Result := FQualityControl.SetQuality(Options.Quality);
    if Result <> lsOk then
      Exit;
    FStats.Quality := FQualityControl.Quality;
  end;
  FreeAndNil(FRate);  // explicit configuration replaces adaptive policy
  FTargetFPS := Options.FPS;
  FStats.FPS := Options.FPS;
  FPeriod := 1000 div Options.FPS;
  FUseDamage := Options.EnableDamage;
  FUseTileCache := Options.EnableTileCache;
  if ResetVideo then
    InvalidateVideo('Stream configuration changed');
  Result := lsOk;
end;

procedure TLdRemoteServer.InvalidateVideo(const Reason: string);
begin
  CheckPeerMutation;
  if not FStopped then
    BeginDesktopEpoch(Reason);
end;

procedure TLdRemoteServer.PauseVideo;
begin
  CheckPeerMutation;
  if FStopped or FVideoPaused then
    Exit;
  FVideoPaused := True;
  FNoCaptureSince := 0;
  BeginDesktopEpoch('Video paused by host');
end;

procedure TLdRemoteServer.ResumeVideo;
begin
  CheckPeerMutation;
  if FStopped or not FVideoPaused then
    Exit;
  FVideoPaused := False;
  FNoCaptureSince := 0;
  BeginDesktopEpoch('Video resumed by host');
end;

function TLdRemoteServer.NeedsCapture(NowMs: QWord): Boolean;
var
  I: Integer;
begin
  if FStopped or FVideoPaused or (NowMs < FNextFrame) then
    Exit(False);
  if (FEncodeWorker <> nil) and FEncodeWorker.Busy then
    Exit(False);
  for I := 0 to High(FSessions) do
    if FSessions[I].ReadyForFrame then
      Exit(True);
  Result := False;
end;

function TLdRemoteServer.Step: TLdStatus;
var
  Peer: ILdTransport;
  PendingCapture: ILdCapturePending;
  LayoutProvider: ILdCaptureLayout;
  Layout: TLdDisplayLayout;
  LayoutData: RawByteString;
  I, J: Integer;
  HasController, WantFrame, Active: Boolean;
  ClipboardOwner: TLdServerSession;
  PreviousState: TLdSessionState;
  PreviousPermissions: TLdPermissions;
  SampleSource: ILdCaptureSample;
  Sample: TLdCaptureSample;
  HasSample: Boolean;
  F: TLdFrame;
  Job: TLdEncodeJob;
  Video: TLdPreparedVideo;
  NowMs, RevisionBeforeCapture, ShareBeforeCapture, Started, AckCount: QWord;
  S: TLdStatus;
begin
  CheckPeerMutation;
  if FStopped then
    Exit(lsClosed);
  if not CheckDesktop then
  begin
    StopSharing;
    Exit(lsDenied);
  end;
  if FListener <> nil then
    if FListener.Accept(Peer) = lsOk then
      AddPeer(Peer);
  if FClipboard <> nil then
    FClipboard.Pump;
  if FSharedInput <> nil then
    FSharedInput.RetryRelease;
  ClipboardOwner := nil;
  for I := 0 to High(FSessions) do
  begin
    if FSessions[I].FClipboardPending then
      ClipboardOwner := FSessions[I];
  end;
  WantFrame := False;
  Active := False;
  I := 0;
  while I < Length(FSessions) do
  begin
    PreviousState := FSessions[I].State;
    PreviousPermissions := FSessions[I].Permissions;
    HasController := False;
    if FSharedInput = nil then
      for J := 0 to High(FSessions) do
        if (J <> I) and FSessions[J].Controls then
          HasController := True;
    AckCount := FSessions[I].FAckCount;
    FSessions[I].Poll(not FVideoPaused and not HasController,
      not FVideoPaused and ((ClipboardOwner = nil) or (ClipboardOwner = FSessions[I])));
    if FSessions[I].FAckCount <> AckCount then
      ObserveTiming(FStats.AckTime, FSessions[I].FLastAckDuration);
    if FSessions[I].FInputWarning <> '' then
    begin
      Diagnostic(FSessions[I].FInputWarning);
      FSessions[I].FInputWarning := '';
    end;
    if FSessions[I].FClipboardPending then
      ClipboardOwner := FSessions[I]
    else if ClipboardOwner = FSessions[I] then
      ClipboardOwner := nil;
    if FSessions[I].State = ssClosed then
    begin
      if FSessions[I].LastError <> '' then
        Diagnostic('Session closed: ' + FSessions[I].LastError)
      else
        Diagnostic('Session closed');
      DeletePeer(I, 'Session closed');
      Continue;
    end;
    if FSessions[I].State = ssActive then
    begin
      if PreviousState = ssWaiting then
      begin
        Diagnostic('LazDesk authentication accepted');
        EmitPeer(FOnPeerAuthenticated, DescribePeer(FSessions[I]));
      end
      else if PreviousPermissions <> FSessions[I].Permissions then
        EmitPeer(FOnPeerPermissionsChanged, DescribePeer(FSessions[I]));
      Active := True;
    end;
    if FSessions[I].ReadyForFrame then
      WantFrame := True;
    Inc(I);
  end;
  // Session polling may itself have observed a native revision.
  if not CheckDesktop then
  begin
    StopSharing;
    Exit(lsDenied);
  end;
  NowMs := GetTickCount64;
  PollCursor(NowMs);
  if not CheckDesktop then
  begin
    StopSharing;
    Exit(lsDenied);
  end;
  if (FEncodeWorker <> nil) and FEncodeWorker.Busy then
  begin
    if not FEncodeWorker.Take(S, Video) then
      Exit(lsAgain);
    ObserveTiming(FStats.EncodeTime, GetTickCount64 - FEncodeStarted);
    // A native transition invalidates work captured before the new epoch.
    if FDiscardEncode then
      FDiscardEncode := False
    else if Active and not FVideoPaused then
      Exit(PublishVideo(S, Video));
  end;
  if FVideoPaused then
    Exit(lsAgain);
  if not Active then
  begin
    if FRate <> nil then
      FRate.ResetWindow;
    FNoCaptureSince := 0;
    Exit(lsAgain);
  end;
  if NowMs < FNextFrame then
    Exit(lsAgain);
  FNextFrame := NowMs + QWord(FPeriod);
  if not WantFrame then
  begin
    ObserveRate(NowMs, True);
    Exit(lsAgain);
  end;
  RevisionBeforeCapture := FObservedRevision;
  ShareBeforeCapture := FObservedShareRevision;
  Started := GetTickCount64;
  HasSample := Supports(FCapture, ILdCaptureSample, SampleSource);
  if HasSample then
  begin
    Result := AcquireSample(FCapture, Sample, FAllowUnverified);
    F := Sample.Frame;
  end
  else
    Result := FCapture.Next(F);
  ObserveTiming(FStats.CaptureTime, GetTickCount64 - Started);
  if not CheckDesktop then
  begin
    StopSharing;
    Exit(lsDenied);
  end;
  if (Result = lsOk) and ((RevisionBeforeCapture <> FObservedRevision) or
    (ShareBeforeCapture <> FObservedShareRevision)) then
    Result := lsAgain;  // the capture crossed a revision boundary
  if Result <> lsOk then
  begin
    if (Result = lsAgain) and Supports(FCapture, ILdCapturePending, PendingCapture) and
       PendingCapture.Pending then
      FNextFrame := NowMs + 2;  // poll completion without halving capture cadence
    if FNoCaptureSince = 0 then
      FNoCaptureSince := NowMs;
    if (Result <> lsAgain) or (NowMs - FNoCaptureSince > CaptureRecoveryTimeout) then
    begin
      Diagnostic('Capture failed or recovery deadline exceeded: ' + StatusText(Result));
      StopSharing;
      Exit(lsDenied);
    end;
    if not FDesktopPaused and (NowMs - FNoCaptureSince >= CapturePauseDelay) then
      BeginDesktopEpoch('Capture temporarily unavailable');
    Exit;
  end;
  FNoCaptureSince := 0;
  FLastCapture := GetTickCount64;
  Inc(FStats.Captures);
  if not ValidFrame(F) then
  begin
    StopSharing;
    Exit(lsInvalid);
  end;
  if (F.Info.Width <> FW) or (F.Info.Height <> FH) or (F.Info.Format <> FFormat) then
  begin
    // The guard has verified that this is still the authorized desktop.
    // Invalidate all old geometry and require a new full frame before input.
    if (FW <> 0) or (FH <> 0) then
      BeginDesktopEpoch('Captured frame dimensions or pixel format changed');
    if FStopped then
      Exit(lsClosed);
    FW := F.Info.Width;
    FH := F.Info.Height;
    FFormat := F.Info.Format;
  end;
  // Snapshot the authorized layout on the capture owner thread. A change
  // with unchanged image size (e.g. monitor rearrangement) also needs an epoch.
  Layout := SurfaceLayout(F.Info.Width, F.Info.Height);
  if HasSample then
    Layout := Sample.Layout
  else if Supports(FCapture, ILdCaptureLayout, LayoutProvider) then
  begin
    S := LayoutProvider.DescribeLayout(F.Info, Layout);
    if S = lsUnsupported then
      Layout := SurfaceLayout(F.Info.Width, F.Info.Height)
    else if S = lsAgain then
    begin
      BeginDesktopEpoch('Capture layout changed during acquisition');
      Exit(lsAgain);
    end
    else if S <> lsOk then
    begin
      Diagnostic('Display layout unavailable: ' + StatusText(S));
      StopSharing;
      Exit(S);
    end;
  end;
  if not CheckDesktop then
  begin
    StopSharing;
    Exit(lsDenied);
  end;
  if (RevisionBeforeCapture <> FObservedRevision) or
    (ShareBeforeCapture <> FObservedShareRevision) then
      Exit(lsAgain);
  LayoutData := PackDisplayLayout(Layout);
  if (LayoutData = '') or (Layout.Width <> F.Info.Width) or
     (Layout.Height <> F.Info.Height) then
  begin
    Diagnostic('Invalid capture layout');
    StopSharing;
    Exit(lsInvalid);
  end;
  if (FLayoutData <> '') and (FLayoutData <> LayoutData) then
    BeginDesktopEpoch('Authorized display layout changed');
  FLayoutData := LayoutData;
  if FStopped then
    Exit(lsClosed);
  if FDesktopPaused then
  begin
    FDesktopPaused := False;
    Diagnostic('Capture available; waiting for fresh full frame acknowledgements');
  end;
  // A job owns immutable snapshots of the current and previous source.
  // The session owner can continue processing control while encoding runs.
  Job := Default(TLdEncodeJob);
  if HasSample and ValidDamage(Sample.Damage, Sample.Frame.Info) and
    (FLastSourceSequence <> 0) and (Sample.Damage.BaseSequence = FLastSourceSequence) then
  begin
    Job.Damage := Sample.Damage;
    Job.Damage.BaseSequence := FSeq;
  end;
  FLastSourceSequence := F.Info.Sequence;
  Inc(FSeq);
  F.Info.Sequence := FSeq;
  Job.Current := F;
  Job.Previous := FPrevious;
  Job.UseTileCache := FUseTileCache and FUseDamage;
  Job.ForceFull := not FUseDamage or not ValidFrame(FPrevious) or
    (not Job.UseTileCache and ((FLastRefresh = 0) or (NowMs - FLastRefresh >= 2000)));
  Job.NeedFull := Job.ForceFull;
  Job.MaxDeltaBytes := LDMaxPayload - 8;
  for I := 0 to High(FSessions) do
    if FSessions[I].ReadyForFrame then
    begin
      if Job.UseTileCache then
      begin
        J := Length(Job.Bases);
        SetLength(Job.Bases, J + 1);
        Job.Bases[J] := FSessions[I].LastAckSequence;
        if FSessions[I].FHaveFrame and
           (NowMs - FSessions[I].FLastAck >= 1500) then
        begin
          J := Length(Job.RefreshBases);
          SetLength(Job.RefreshBases, J + 1);
          Job.RefreshBases[J] := FSessions[I].LastAckSequence;
        end;
      end
      else if FSessions[I].LastAckSequence <> FPrevious.Info.Sequence then
        Job.NeedFull := True;
      // The fragment layer handles smaller transport message limits.
    end;
  if Job.MaxDeltaBytes < 64 then
  begin
    Job.ForceFull := True;
    Job.UseTileCache := False;
  end;
  FEncodeStarted := GetTickCount64;
  if FEncodeWorker <> nil then
  begin
    if not FEncodeWorker.Submit(Job) then
      Exit(lsAgain);
    Exit(lsAgain);
  end;
  try
    S := PrepareVideo(Job, FEncoder, FDamage, Video);
  except
    S := lsFailed;
  end;
  ObserveTiming(FStats.EncodeTime, GetTickCount64 - FEncodeStarted);
  Result := PublishVideo(S, Video);
end;

function TLdRemoteServer.PublishVideo(Status: TLdStatus;
  const Video: TLdPreparedVideo): TLdStatus;
var
  I, J: Integer;
  Data: RawByteString;
  Kind: TLdMessageKind;
  S: TLdStatus;
  UsingDelta, SentAny: Boolean;
  NowMs, PreviousFloor: QWord;
  Layout: TLdDisplayLayout;
  EncodedRecorder: ILdSessionEncodedRecorder;
  Full: TLdEncoded;
begin
  // Access may have changed while the worker was encoding.
  PreviousFloor := FResumeFloor;
  if not CheckDesktop then
  begin
    StopSharing;
    Exit(lsDenied);
  end;
  if (PreviousFloor <> FResumeFloor) or
     ((Status = lsOk) and (Video.Frame.Info.Sequence < FResumeFloor)) then
    Exit(lsAgain);
  NowMs := GetTickCount64;
  if Status = lsAgain then
  begin
    Inc(FStats.SkippedUnchanged);
    ObserveRate(NowMs, False);
    Exit(lsAgain);
  end;
  if Status <> lsOk then
  begin
    Diagnostic('Video preparation failed: ' + StatusText(Status));
    StopSharing;
    Exit(Status);
  end;
  if (FRecorder <> nil) and UnpackDisplayLayout(FLayoutData, Layout) then
  begin
    if (Video.FullData <> '') and Supports(FRecorder, ILdSessionEncodedRecorder, EncodedRecorder) and
      EncodedRecorder.ReuseNetworkFullFrames and UnpackEncoded(Video.FullData, Full) then
      EncodedRecorder.FrameWithFull(Video.Frame, Layout, FResumeFloor, Full)
    else
      FRecorder.Frame(Video.Frame, Layout, FResumeFloor);
  end;
  // Recording may be slow. Revalidate before any network publication.
  if not CheckDesktop then
  begin
    StopSharing;
    Exit(lsDenied);
  end;
  if PreviousFloor <> FResumeFloor then
    Exit(lsAgain);
  SentAny := False;
  for I := 0 to High(FSessions) do
    if FSessions[I].ReadyForFrame then
    begin
      Data := '';
      Kind := mkFrame;
      if Video.TileMode then
      begin
        J := 0;
        while (J < Length(Video.Variants)) and
          (Video.Variants[J].BaseSequence <> FSessions[I].LastAckSequence) do
          Inc(J);
        // The peer's base may have changed while the worker was encoding.
        // Never publish a delta prepared for a different base.
        if J >= Length(Video.Variants) then
          Continue;
        case Video.Variants[J].Status of
          lsOk:
            begin
              Data := Video.Variants[J].Data;
              Kind := mkDelta;
            end;
          lsFull:
            Data := Video.FullData;
        else
          Continue;
        end;
      end
      else if (Video.DeltaData <> '') and
        (FSessions[I].LastAckSequence = Video.BaseSequence) then
      begin
        Data := Video.DeltaData;
        Kind := mkDelta;
      end
      else
        Data := Video.FullData;
      if Data = '' then
        Continue;
      // Publish geometry before the first full image of this epoch. Send it
      // through the same ordered transport, never before authentication.
      if not FSessions[I].FLayoutSent then
      begin
        if not FSessions[I].AccessAllowed then
        begin
          FSessions[I].Close;
          Continue;
        end;
        if not FSessions[I].RevisionCurrent or (Kind <> mkFrame) then
          Continue;
        S := FSessions[I].Send(mkDisplayLayout,
          PackAck(Video.Frame.Info.Sequence) + FLayoutData);
        if S <> lsOk then
        begin
          if not (S in [lsAgain, lsFull]) then
            FSessions[I].Fail('Display layout send failed: ' + StatusText(S));
          Continue;
        end;
        FSessions[I].FLayoutSent := True;
      end;
      UsingDelta := Kind = mkDelta;
      S := FSessions[I].PublishData(Kind, Video.Frame.Info.Sequence, Data);
      if S = lsOk then
      begin
        SentAny := True;
        if UsingDelta then
        begin
          Inc(FStats.DeltaFrames);
          Inc(FStats.VideoBytes, Length(Data) + 8);
        end
        else
        begin
          Inc(FStats.FullFrames);
          Inc(FStats.VideoBytes, Length(Data) + 8);
        end;
      end
      else if not (S in [lsAgain, lsFull]) and (FSessions[I].State <> ssClosed) then
        FSessions[I].Fail('Video publish failed: ' + StatusText(S));
    end;
  if SentAny then
  begin
    FPrevious := Video.Frame;
    if Video.ForceFull then
      FLastRefresh := NowMs;
    Result := lsOk;
  end
  else
    Result := lsAgain;
  ObserveRate(NowMs, not SentAny);
end;

end.

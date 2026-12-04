unit lazdesk.session;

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
  lazdesk.metrics;

type
  TLdSessionState = (ssWaiting, ssActive, ssClosed);
  TLdSessionDiagnostic = procedure(const Message: string);
  TLdServerStats = record
    Captures, FullFrames, DeltaFrames, CursorUpdates, VideoBytes, SkippedUnchanged,
      CongestedTicks, DesktopEpochs: QWord;
    FPS, Quality: Integer;
    CaptureTime, EncodeTime, AckTime: TLdTiming;
    ActivePeers, OutstandingFrames: Integer;
  end;
  TLdClientStats = record
    DecodedFrames, RejectedFrames, VideoBytes: QWord;
    DecodeTime, PresentTime: TLdTiming;
    QueuedMessages: Integer;
  end;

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
    FExpectedRevision, FResumeFloor: QWord;
    FAllowUnverified: Boolean;
    FLastError: string;
    FRecorder: ILdSessionRecorder;
    FPeerId, FVideoStarted, FAckCount, FLastAckDuration: QWord;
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
    FSeq, FNextFrame: QWord;
    FPeriod, FW, FH: Integer;
    FAllowUnprotected: Boolean;
    FDesktopGuard: ILdDesktopGuard;
    FDesktopRevision: ILdDesktopRevision;
    FObservedRevision, FResumeFloor: QWord;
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
    FTargetFPS: Integer;
    FOnDiagnostic: TLdSessionDiagnostic;
    procedure Diagnostic(const Message: string);
    procedure PollCursor(NowMs: QWord);
    function CheckDesktop: Boolean;
    procedure BeginDesktopEpoch(const Reason: string);
    procedure ObserveRate(NowMs: QWord; Congested: Boolean);
    function PublishVideo(Status: TLdStatus; const Video: TLdPreparedVideo): TLdStatus;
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
    // Attach/detach on the session owner thread, including active peers.
    // Detach before caller finalizes. A new recorder gets a current base.
    procedure SetRecorder(const Recorder: ILdSessionRecorder);
    procedure SetCursorProvider(const Provider: ILdCursorProvider);
    property Stopped: Boolean read FStopped;
    procedure AddPeer(const Transport: ILdTransport);
    function Step: TLdStatus;
    procedure RevokeAll;
    function ClientCount: Integer;
    property OnDiagnostic: TLdSessionDiagnostic read FOnDiagnostic write FOnDiagnostic;
  end;

  TLdRemoteClient = class
  private
    FTransport: ILdTransport;
    FProtocol: ILdProtocol;
    FSink: ILdFrameSink;
    FDecoder: ILdDecoder;
    FBaseFrame: TLdFrame;
    FLayout: TLdDisplayLayout;
    FLayoutFloor: QWord;
    FDecodeWorker: TLdDecodeWorker;
    FDecodeSequence, FDecodeBaseSequence: QWord;
    FDecodeAreas: TLdRects;
    FPresentation: TLdPresentationQueue;
    FVideoAssembly: TLdVideoAssembly;
    FLastFragment: QWord;
    FState: TLdSessionState;
    FPermissions: TLdPermissions;
    FRequested: TLdPermissions;
    FControlEnabled, FControlPendingRequest, FStartControl: Boolean;
    FCodec: TLdCodec;
    FCursorSink: ILdCursorSink;
    FCursor: TLdCursor;
    FLastRx, FLastTx, FLastSeq, FHighestVideoSeq, FResumeFloor: QWord;
    FOutgoing: ILdMailbox;
    FOutgoingPending: RawByteString;
    FOutgoingCount: Integer;
    FOutgoingSince: QWord;
    FTextSent, FTextReceived, FTextTaken: QWord;
    FTextCounts: array[0..LDMaxTextReceipts - 1] of Word;
    FTextReceipts: array[0..LDMaxTextReceipts - 1] of TLdTextReceipt;
    FShortcutSent, FShortcutReceived, FShortcutTaken: QWord;
    FShortcutCounts: array[0..LDMaxShortcutReceipts - 1] of Word;
    FShortcutReceipts: array[0..LDMaxShortcutReceipts - 1] of TLdShortcutReceipt;
    FRejectedFrames: Integer;
    FClipWaiting, FClipReady: Boolean;
    FClipStatus: TLdStatus;
    FClipText: RawByteString;
    FLastError: string;
    FRecorder: ILdSessionRecorder;
    FStats: TLdClientStats;
    FDecodeStarted: QWord;
    procedure Fail(const Reason: string);
    function Send(Kind: TLdMessageKind; const Data: RawByteString): TLdStatus;
    procedure FlushOutgoing;
    procedure RejectVideo(Sequence: QWord; const Reason: string);
    procedure StartDecode(const Job: TLdDecodeJob; Sequence: QWord);
    procedure CompleteDecode(Status: TLdStatus; Sequence: QWord; const Frame: TLdFrame);
    procedure PollDecode;
    procedure Handle(const M: TLdMessage);
    function DiscardObsoleteVideo(Sequence: QWord): Boolean;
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
    function Stats: TLdClientStats;
    // Attach/detach on the owner thread; caller finalizes after detaching.
    procedure SetRecorder(const Recorder: ILdSessionRecorder);
    function SendInput(const E: TLdInputEvent): TLdStatus;
    function RequestControl(Enable: Boolean): TLdStatus;
    function ControlEnabled: Boolean;
    property ControlPending: Boolean read FControlPendingRequest;
    // Acceptance into the local FIFO, not confirmation of native injection.
    function SendText(const UTF8: RawByteString): TLdStatus;
    function TakeTextReceipt(out Receipt: TLdTextReceipt): Boolean;
    // One ordered request, contiguous press/reverse release on the server.
    // The logical keyboard/mouse must be idle. Native failure may be partial.
    function SendShortcut(const Keys: array of Word): TLdStatus;
    function TakeShortcutReceipt(out Receipt: TLdShortcutReceipt): Boolean;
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

implementation

uses
  lazdesk.serialization;

const
  AuthTimeout = 10000;
  AliveTimeout = 10000;
  FrameTimeout = 10000;
  InputAckTimeout = 3000;
  MaxControlMessages = 128;
  MaxSessions = 8;
  MaxOutgoingMessages = 512;
  InputQueueReserve = 64;
  ClipboardTimeout = 2000;
  MaxRejectedFrames = 3;
  CapturePauseDelay = 1000;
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
    if FInput <> nil then FInput.ReleaseAll;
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
  Result := (FDesktopRevision = nil) or
    (FDesktopRevision.Revision = FExpectedRevision);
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

// Keep an already committed transfer drainable. Its ACK is still required,
// but cannot authorize input or become the base of a new desktop epoch.
procedure TLdServerSession.BeginDesktopEpoch(FirstSequence: QWord);
begin
  if (FState = ssClosed) or (FirstSequence <= FResumeFloor) then
    Exit;
  FResumeFloor := FirstSequence;
  FLayoutSent := False;
  if FDesktopRevision <> nil then
    FExpectedRevision := FDesktopRevision.Revision;
  ResetGeometry;
  FRejectedFrames := 0;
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
  if Supports(FInput, ILdInputShortcutGate, Gate) then Exit(Gate.ShortcutReady);
  if Supports(FInput, ILdInputRecovery, Recovery) and (Recovery.RetryRelease <> lsOk) then
    Exit(lsAgain);
  for I := Low(FHeldKeys) to High(FHeldKeys) do
    if FHeldKeys[I] then Exit(lsAgain);
  for I := Low(FHeldButtons) to High(FHeldButtons) do
    if FHeldButtons[I] then Exit(lsAgain);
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
        if Receipt.Status <> lsOk then Break;
        Inc(Receipt.Applied);
      end;
  end;
  if FState = ssClosed then Exit;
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
          Exit; // old authorized transfer drained, no input/reference restored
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
  FStats.FPS := FPS;
  if Supports(Encoder, ILdEncoderQuality, FQualityControl) then
    FStats.Quality := FQualityControl.Quality;
  // Native sources expose a guard; synthetic and custom sources may be host-guarded.
  Supports(Capture, ILdDesktopGuard, FDesktopGuard);
  if Supports(FDesktopGuard, ILdDesktopRevision, FDesktopRevision) then
    FObservedRevision := FDesktopRevision.Revision;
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
  FLastRefresh := 0;
  FNextFrame := 0;
  FDesktopPaused := True;
  if (FEncodeWorker <> nil) and FEncodeWorker.Busy then
    FDiscardEncode := True;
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
      FSessions[I].FExpectedRevision := FObservedRevision;
end;

function TLdRemoteServer.CheckDesktop: Boolean;
var
  Revision: QWord;
begin
  Result := not FStopped and DesktopAccessAllowed(FDesktopGuard, FAllowUnverified);
  if not Result then
    Exit;
  if FDesktopRevision <> nil then
  begin
    Revision := FDesktopRevision.Revision;
    if Revision <> FObservedRevision then
    begin
      FObservedRevision := Revision;
      BeginDesktopEpoch('Native desktop geometry/backend changed');
      Result := not FStopped;
    end;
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
    C := Default(TLdCursor); // clear stale overlay on unsupported/transient status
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
end;

procedure TLdRemoteServer.EnableAsyncEncoding(TileSize: Integer);
begin
  if FStopped or (Length(FSessions) <> 0) or (FEncodeWorker <> nil) then
    raise ELazDesk.Create('Configure encoding worker before accepting peers');
  FEncodeWorker := TLdEncodeWorker.Create(FEncoder, FDamage, TileSize);
end;

procedure TLdRemoteServer.EnableTileCache;
begin
  if FStopped or (Length(FSessions) <> 0) or (FEncodeWorker = nil) or
     (FEncoderCodec = lcH264) then
    raise ELazDesk.Create('Configure tile cache and async encoding before accepting peers');
  FUseTileCache := True;
  FPrevious := Default(TLdFrame);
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
begin
  Result := FStats;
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
  if FRecorder = Recorder then Exit;
  if (Recorder <> nil) and not CheckDesktop then
    raise ELazDesk.Create('Cannot record a stopped or unauthorized desktop');
  FRecorder := Recorder;
  for I := 0 to High(FSessions) do
    FSessions[I].FRecorder := Recorder;
  if Recorder = nil then Exit;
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
    FPrevious := Default(TLdFrame); // refresh entire image at the new quality
  end;
end;

procedure TLdRemoteServer.StopSharing;
begin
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

procedure TLdRemoteServer.AddPeer(const Transport: ILdTransport);
var
  S: TLdServerSession;
  PeerInput: ILdInputInjector;
begin
  if Transport = nil then
    Exit;
  if not CheckDesktop or
    (Length(FSessions) >= MaxSessions) or not ChannelAllowed(Transport, FAllowUnprotected) then
  begin
    Diagnostic('Peer rejected: desktop access, session limit or channel policy');
    Transport.Close;
    Exit;
  end;
  PeerInput := FInput;
  if FSharedInput <> nil then
    PeerInput := FSharedInput.NewPeer;
  S := TLdServerSession.Create(Transport, CreateProtocol, FAuth, FPolicy, FEncoderCodec, PeerInput,
    FClipboard, FAllowUnprotected);
  Inc(FPeerCounter);
  S.FPeerId := FPeerCounter;
  S.FRecorder := FRecorder;
  S.SetDesktopGuard(FDesktopGuard, FAllowUnverified);
  if FResumeFloor <> 0 then
    S.BeginDesktopEpoch(FResumeFloor);
  SetLength(FSessions, Length(FSessions) + 1);
  FSessions[High(FSessions)] := S;
  Diagnostic('Transport accepted; waiting for LazDesk Hello');
end;

function TLdRemoteServer.ClientCount: Integer;
begin
  Result := Length(FSessions);
end;

procedure TLdRemoteServer.RevokeAll;
var
  I: Integer;
begin
  for I := 0 to High(FSessions) do
  try
    FSessions[I].Free;
  except
  end;
  SetLength(FSessions, 0);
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
  F: TLdFrame;
  Job: TLdEncodeJob;
  Video: TLdPreparedVideo;
  NowMs, RevisionBeforeCapture, Started, AckCount: QWord;
  S: TLdStatus;
begin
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
    HasController := False;
    if FSharedInput = nil then
      for J := 0 to High(FSessions) do
        if (J <> I) and FSessions[J].Controls then
          HasController := True;
    AckCount := FSessions[I].FAckCount;
    FSessions[I].Poll(not HasController,
      (ClipboardOwner = nil) or (ClipboardOwner = FSessions[I]));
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
      FSessions[I].Free;
      for J := I to High(FSessions) - 1 do
        FSessions[J] := FSessions[J + 1];
      SetLength(FSessions, Length(FSessions) - 1);
      Continue;
    end;
    if FSessions[I].State = ssActive then
    begin
      if PreviousState = ssWaiting then
        Diagnostic('LazDesk authentication accepted');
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
    else if Active then
      Exit(PublishVideo(S, Video));
  end;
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
  Started := GetTickCount64;
  Result := FCapture.Next(F);
  ObserveTiming(FStats.CaptureTime, GetTickCount64 - Started);
  if not CheckDesktop then
  begin
    StopSharing;
    Exit(lsDenied);
  end;
  if (Result = lsOk) and (RevisionBeforeCapture <> FObservedRevision) then
    Result := lsAgain; // the capture crossed a revision boundary
  if Result <> lsOk then
  begin
    if (Result = lsAgain) and Supports(FCapture, ILdCapturePending, PendingCapture) and
       PendingCapture.Pending then
      FNextFrame := NowMs + 2; // poll completion without halving capture cadence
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
  if Supports(FCapture, ILdCaptureLayout, LayoutProvider) then
  begin
    S := LayoutProvider.DescribeLayout(F.Info, Layout);
    if S = lsUnsupported then
      Layout := SurfaceLayout(F.Info.Width, F.Info.Height)
    else if S <> lsOk then
    begin
      Diagnostic('Display layout unavailable: ' + StatusText(S));
      StopSharing;
      Exit(S);
    end;
  end;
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
  Inc(FSeq);
  F.Info.Sequence := FSeq;
  Job := Default(TLdEncodeJob);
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
    FRecorder.Frame(Video.Frame, Layout, FResumeFloor);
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

constructor TLdRemoteClient.Create(const Transport: ILdTransport; const Protocol: ILdProtocol;
  const Sink: ILdFrameSink; const Token: RawByteString; Codec: TLdCodec; Requested: TLdPermissions;
  AllowUnprotected, StartControl: Boolean);
begin
  inherited Create;
  FState := ssClosed;
  if not ChannelAllowed(Transport, AllowUnprotected) or (Protocol = nil) or (Sink = nil) or
    (Length(Token) < 32) or (Length(Token) > 256) or not (lpView in Requested) then
    raise ELazDesk.Create('Invalid client settings');
  FTransport := Transport;
  FProtocol := Protocol;
  FSink := Sink;
  FCodec := Codec;
  FRequested := Requested;
  FStartControl := StartControl;
  FDecoder := CreateDecoder(Codec);
  FOutgoing := CreateMailbox(MaxOutgoingMessages, 2 * 1024 * 1024);
  Supports(Sink, ILdCursorSink, FCursorSink);
  FState := ssWaiting;
  FLastRx := GetTickCount64;
  FLastTx := FLastRx;
  Require(Send(mkHello, AnsiChar(Ord(Codec)) +
    AnsiChar(PermissionBits(Requested) or (Ord(not StartControl) shl 7)) + Token),
    'Handshake send');
end;

destructor TLdRemoteClient.Destroy;
begin
  Close;
  FreeAndNil(FPresentation);
  inherited Destroy;
end;

function TLdRemoteClient.Send(Kind: TLdMessageKind; const Data: RawByteString): TLdStatus;
var
  Raw: RawByteString;
begin
  if FState = ssClosed then
    Exit(lsClosed);
  Raw := FProtocol.Pack(Kind, Data);
  if (Raw = '') or (Length(Raw) > FTransport.MaxMessage) then
    Exit(lsInvalid);
  if FOutgoingCount = 0 then
  begin
    try
      Result := FTransport.Send(Raw);
    except
      Result := lsFailed;
    end;
    if Result = lsOk then
    begin
      FLastTx := GetTickCount64;
      Exit;
    end;
    if not (Result in [lsAgain, lsFull]) then
      Exit;
  end;
  if FOutgoingCount >= MaxOutgoingMessages then
    Exit(lsFull);
  Result := FOutgoing.Push(Raw);
  if Result = lsOk then
  begin
    if FOutgoingCount = 0 then
      FOutgoingSince := GetTickCount64;
    Inc(FOutgoingCount);
    FLastTx := GetTickCount64;
  end;
end;

procedure TLdRemoteClient.FlushOutgoing;
var
  I: Integer;
  S: TLdStatus;
begin
  for I := 1 to 128 do
  begin
    if (FState = ssClosed) or (FOutgoingCount = 0) then
      Exit;
    if FOutgoingPending = '' then
      if FOutgoing.Pop(FOutgoingPending) <> lsOk then
      begin
        Fail('Client send queue unavailable');
        Exit;
      end;
    S := FTransport.Send(FOutgoingPending);
    case S of
      lsOk:
        begin
          FOutgoingPending := '';
          Dec(FOutgoingCount);
          FLastTx := GetTickCount64;
          FOutgoingSince := FLastTx;
        end;
      lsAgain, lsFull:
        Exit;
    else
      Fail(TransportFailure(FTransport, 'Client send failed: ' + StatusText(S)));
      Exit;
    end;
  end;
end;

procedure TLdRemoteClient.RejectVideo(Sequence: QWord; const Reason: string);
begin
  Inc(FRejectedFrames);
  Inc(FStats.RejectedFrames);
  if FRejectedFrames >= MaxRejectedFrames then
  begin
    Fail(Reason + ' (repeated failure)');
    Exit;
  end;
  FLastSeq := 0;
  FBaseFrame := Default(TLdFrame);
  if FPresentation <> nil then
  begin
    FPresentation.Reset;
    FPresentation.SubmitCursor(FCursor);
  end;
  if Send(mkFrameNack, PackAck(Sequence)) <> lsOk then
    Fail(TransportFailure(FTransport, 'Frame rejection send failed'));
end;

procedure TLdRemoteClient.EnableAsyncDecoding;
begin
  if (FState <> ssWaiting) or (FDecodeWorker <> nil) then
    raise ELazDesk.Create('Configure decoder worker before polling');
  FDecodeWorker := TLdDecodeWorker.Create(FDecoder);
end;

procedure TLdRemoteClient.EnableDeferredPresentation;
begin
  if (FState <> ssWaiting) or (FPresentation <> nil) then
    raise ELazDesk.Create('Configure presentation before polling');
  FPresentation := TLdPresentationQueue.Create(FSink);
end;

function TLdRemoteClient.PresentPending: TLdStatus;
var
  Started: QWord;
begin
  if FState = ssClosed then
    Exit(lsClosed);
  if FPresentation = nil then
    Exit(lsAgain);
  Started := GetTickCount64;
  try
    Result := FPresentation.Drain;
  except
    Result := lsFailed;
  end;
  if Result = lsOk then
    ObserveTiming(FStats.PresentTime, GetTickCount64 - Started);
  // Presentation is a local consumer error, never a request to resend an
  // already decoded frame. A fatal sink error closes the local session.
  if not (Result in [lsOk, lsAgain, lsFull]) then
    Fail('Local presentation failed: ' + StatusText(Result));
end;

function TLdRemoteClient.PresentationStats: TLdPresentationStats;
begin
  Result := Default(TLdPresentationStats);
  if FPresentation <> nil then
    Result := FPresentation.Stats;
end;

function TLdRemoteClient.Stats: TLdClientStats;
begin
  Result := FStats;
  Result.QueuedMessages := FOutgoingCount;
end;

procedure TLdRemoteClient.SetRecorder(const Recorder: ILdSessionRecorder);
var
  Layout: TLdDisplayLayout;
begin
  if FRecorder = Recorder then Exit;
  if (Recorder <> nil) and (FState = ssClosed) then
    raise ELazDesk.Create('Cannot record a closed session');
  FRecorder := Recorder;
  if (Recorder = nil) or (FState <> ssActive) then Exit;
  Recorder.Notice(0, 'viewer recording attached');
  if DisplayLayout(Layout) then
  begin
    Recorder.Frame(FBaseFrame, Layout, FResumeFloor);
    Recorder.Cursor(FCursor);
  end;
end;

procedure TLdRemoteClient.StartDecode(const Job: TLdDecodeJob; Sequence: QWord);
var
  Frame: TLdFrame;
  S: TLdStatus;
  I: Integer;
begin
  if FDecodeSequence <> 0 then
  begin
    Fail('Unexpected video before acknowledgement');
    Exit;
  end;
  FDecodeStarted := GetTickCount64;
  FDecodeSequence := Sequence;
  FDecodeBaseSequence := 0;
  FDecodeAreas := nil;
  if Job.IsDelta then
  begin
    FDecodeBaseSequence := Job.Delta.BaseSequence;
    SetLength(FDecodeAreas, Length(Job.Delta.Patches));
    for I := 0 to High(FDecodeAreas) do
      FDecodeAreas[I] := Job.Delta.Patches[I].Area;
  end;
  if FDecodeWorker <> nil then
  begin
    if not FDecodeWorker.Submit(Job) then
      Fail('Decoder worker busy');
  end
  else
  begin
    S := DecodeVideo(Job, FDecoder, Frame);
    CompleteDecode(S, Sequence, Frame);
  end;
end;

function TLdRemoteClient.DiscardObsoleteVideo(Sequence: QWord): Boolean;
begin
  Result := (FResumeFloor <> 0) and (Sequence < FResumeFloor);
  if Result then
    if Send(mkFrameAck, PackAck(Sequence)) <> lsOk then
      Fail('Unable to acknowledge obsolete video transfer');
end;

function TLdRemoteClient.DesktopPaused: Boolean;
begin
  Result := (FState = ssActive) and (FResumeFloor <> 0) and
    ((FLastSeq < FResumeFloor) or ((FPresentation <> nil) and
     (FPresentation.PresentedSequence < FResumeFloor)));
end;

procedure TLdRemoteClient.CompleteDecode(Status: TLdStatus; Sequence: QWord;
  const Frame: TLdFrame);
var
  Layout: TLdDisplayLayout;
  Started: QWord;
begin
  ObserveTiming(FStats.DecodeTime, GetTickCount64 - FDecodeStarted);
  FDecodeSequence := 0;
  if FState <> ssActive then
    Exit;
  if DiscardObsoleteVideo(Sequence) then
  begin
    FDecodeAreas := nil;
    FDecodeBaseSequence := 0;
    Exit;
  end;
  if (Status = lsOk) and (FLayoutFloor <> 0) and
     ((Sequence < FLayoutFloor) or (Frame.Info.Width <> FLayout.Width) or
      (Frame.Info.Height <> FLayout.Height)) then
  begin
    Fail('Video does not match the authorized display layout');
    Exit;
  end;
  Started := GetTickCount64;
  if Status = lsOk then
    try
      if FPresentation <> nil then
        Status := FPresentation.Submit(Frame, FDecodeBaseSequence, FDecodeAreas)
      else
        Status := DeliverFrame(FSink, Frame, FDecodeBaseSequence, FDecodeAreas);
    except
      Status := lsFailed;
    end;
  if (Status = lsOk) and (FPresentation = nil) then
    ObserveTiming(FStats.PresentTime, GetTickCount64 - Started);
  FDecodeAreas := nil;
  FDecodeBaseSequence := 0;
  if Status <> lsOk then
  begin
    RejectVideo(Sequence, 'Video decoding or presentation submission failed: ' + StatusText(Status));
    Exit;
  end;
  FBaseFrame := Frame;
  FLastSeq := Sequence;
  FRejectedFrames := 0;
  Inc(FStats.DecodedFrames);
  if Send(mkFrameAck, PackAck(Sequence)) <> lsOk then
    Fail(TransportFailure(FTransport, 'Frame acknowledgement send failed'))
  else if FRecorder <> nil then
  begin
    if FLayoutFloor = 0 then
      Layout := SurfaceLayout(Frame.Info.Width, Frame.Info.Height)
    else
      Layout := FLayout;
    FRecorder.Frame(Frame, Layout, FResumeFloor);
  end;
end;

procedure TLdRemoteClient.PollDecode;
var
  Frame: TLdFrame;
  S: TLdStatus;
begin
  if (FDecodeWorker <> nil) and (FDecodeSequence <> 0) and
     FDecodeWorker.Take(S, Frame) then
    CompleteDecode(S, FDecodeSequence, Frame);
end;

procedure TLdRemoteClient.Handle(const M: TLdMessage);
var
  Job: TLdDecodeJob;
  P: TLdPermissions;
  Receipt: TLdTextReceipt;
  Shortcut: TLdShortcutReceipt;
  Index: Integer;
  Sequence: QWord;
  Complete: TLdMessage;
  Progress: RawByteString;
  S: TLdStatus;
begin
  if FState = ssWaiting then
  begin
    if (M.Kind <> mkAccepted) or (Length(M.Data) <> 2) or (Ord(M.Data[1]) <> Ord(FCodec)) or
      not ParsePermissions(Ord(M.Data[2]), P) or not (lpView in P) or ((P - FRequested) <> []) then
    begin
      Fail('Invalid LazDesk Accepted message');
      Exit;
    end;
    FPermissions := P;
    FControlEnabled := FStartControl and ((P * [lpKeyboard, lpMouse]) <> []);
    FState := ssActive;
    if FRecorder <> nil then
      FRecorder.Notice(0, 'viewer connected');
    Exit;
  end;
  case M.Kind of
    mkControlState:
      begin
        if not FControlPendingRequest or (Length(M.Data) <> 1) or
           (Ord(M.Data[1]) > 1) or ((M.Data[1] = #1) and
           ((FPermissions * [lpKeyboard, lpMouse]) = [])) then
        begin
          Fail('Invalid control state');
          Exit;
        end;
        FControlEnabled := M.Data[1] = #1;
        FControlPendingRequest := False;
        if FRecorder <> nil then
          FRecorder.Notice(0, RawByteString('control=' + BoolToStr(FControlEnabled, True)));
      end;
    mkDesktopEpoch:
      begin
        if not UnpackAck(M.Data, Sequence) or (Sequence = 0) or
           (Sequence <= FResumeFloor) or (Sequence <= FHighestVideoSeq) then
        begin
          Fail('Invalid desktop epoch');
          Exit;
        end;
        FResumeFloor := Sequence;
        if FRecorder <> nil then
        begin
          FRecorder.Notice(0, 'desktop paused');
          FRecorder.Cursor(Default(TLdCursor));
        end;
        FLastSeq := 0;
        FRejectedFrames := 0;
        FBaseFrame := Default(TLdFrame);
        FLayout := Default(TLdDisplayLayout);
        FLayoutFloor := 0;
        FCursor := Default(TLdCursor);
        if FPresentation <> nil then
          FPresentation.Reset;
        if FCursorSink <> nil then
          FCursorSink.ConsumeCursor(FCursor);
        // Do not cancel an in-flight fragment assembly or decoder job.
        // It must be drained/ACKed before the sender can publish the new base.
      end;
    mkDisplayLayout:
      begin
        if (FLayoutFloor <> 0) or (FLastSeq <> 0) or (Length(M.Data) < 8) or
           (FDecodeSequence <> 0) or (FVideoAssembly.Data <> '') then
        begin
          Fail('Unexpected display layout');
          Exit;
        end;
        Sequence := Get64(M.Data, 1);
        if (Sequence = 0) or (Sequence <= FHighestVideoSeq) or
           (Sequence < FResumeFloor) or
           not UnpackDisplayLayout(Copy(M.Data, 9, MaxInt), FLayout) then
        begin
          Fail('Invalid display layout');
          Exit;
        end;
        FLayoutFloor := Sequence;
      end;
    mkHeartbeat:
      if M.Data <> '' then
        Close;
    mkVideoFragment:
      begin
        if (FDecodeSequence <> 0) or not VideoFragmentSequence(M.Data, Sequence) or
           (Sequence <= FHighestVideoSeq) then
        begin
          Fail('Unexpected video fragment');
          Exit;
        end;
        S := ReceiveVideoFragment(FVideoAssembly, M.Data, Complete, Progress);
        if not (S in [lsOk, lsAgain]) then
        begin
          Fail('Invalid video fragment');
          Exit;
        end;
        FLastFragment := GetTickCount64;
        if Send(mkVideoProgress, Progress) <> lsOk then
        begin
          Fail('Video progress send failed');
          Exit;
        end;
        if S = lsOk then
          Handle(Complete);
      end;
    mkFrame:
      begin
        if (FVideoAssembly.Data <> '') or not UnpackEncoded(M.Data, Job.Full) or (Job.Full.Codec <> FCodec) or
           not Job.Full.KeyFrame or (Job.Full.Info.Sequence <= FHighestVideoSeq) then
        begin
          Fail('Invalid full frame message');
          Exit;
        end;
        FHighestVideoSeq := Job.Full.Info.Sequence;
        if DiscardObsoleteVideo(FHighestVideoSeq) then
          Exit;
        Inc(FStats.VideoBytes, Length(M.Data));
        Job.IsDelta := False;
        StartDecode(Job, FHighestVideoSeq);
      end;
    mkDelta:
      begin
        if (FVideoAssembly.Data <> '') or not UnpackDelta(M.Data, Job.Delta) or
           (Job.Delta.Sequence <= FHighestVideoSeq) then
        begin
          Fail('Invalid delta frame message');
          Exit;
        end;
        FHighestVideoSeq := Job.Delta.Sequence;
        if DiscardObsoleteVideo(FHighestVideoSeq) then
          Exit;
        if (FResumeFloor <> 0) and (FLastSeq < FResumeFloor) then
        begin
          RejectVideo(FHighestVideoSeq, 'Desktop epoch requires a full frame');
          Exit;
        end;
        Inc(FStats.VideoBytes, Length(M.Data));
        Job.IsDelta := True;
        Job.Base := FBaseFrame;
        StartDecode(Job, FHighestVideoSeq);
      end;
    mkTextReceipt:
      begin
        if not UnpackTextReceipt(M.Data, Receipt) or
           (Receipt.RequestId > FTextSent) then
        begin
          Fail('Invalid text receipt');
          Exit;
        end;
        if Receipt.RequestId <= FTextReceived then
          Exit; // duplicate receipt, never apply text again
        Index := Integer((Receipt.RequestId - 1) mod LDMaxTextReceipts);
        if (Receipt.RequestId - FTextReceived <> 1) or
           (Receipt.Requested <> FTextCounts[Index]) then
        begin
          Fail('Unexpected text receipt sequence or count');
          Exit;
        end;
        FTextReceipts[Index] := Receipt;
        FTextReceived := Receipt.RequestId;
        if FRecorder <> nil then
          FRecorder.Receipt(0, Receipt);
      end;
    mkShortcutReceipt:
      begin
        if not UnpackShortcutReceipt(M.Data, Shortcut) or (Shortcut.RequestId > FShortcutSent) then
        begin
          Fail('Invalid shortcut receipt');
          Exit;
        end;
        if Shortcut.RequestId <= FShortcutReceived then Exit;
        Index := Integer((Shortcut.RequestId - 1) mod LDMaxShortcutReceipts);
        if (Shortcut.RequestId - FShortcutReceived <> 1) or
           (Shortcut.Requested <> FShortcutCounts[Index]) then
        begin
          Fail('Unexpected shortcut receipt sequence or count');
          Exit;
        end;
        FShortcutReceipts[Index] := Shortcut;
        FShortcutReceived := Shortcut.RequestId;
        if FRecorder <> nil then
          FRecorder.Notice(0, RawByteString('shortcut result=' + StatusText(Shortcut.Status) +
            ' applied=' + IntToStr(Shortcut.Applied) + '/' + IntToStr(Shortcut.Requested)));
      end;
    mkCursor:
      begin
        if not UnpackCursor(M.Data, FCursor) then
        begin
          Close;
          Exit;
        end;
        if (FResumeFloor <> 0) and (FLastSeq < FResumeFloor) then
          Exit;
        if (FRecorder <> nil) and (FLastSeq <> 0) then
          FRecorder.Cursor(FCursor);
        if FPresentation <> nil then
        begin
          if FPresentation.SubmitCursor(FCursor) <> lsOk then
            Close;
        end
        else if (FLastSeq <> 0) and (FCursorSink <> nil) and
                (FCursorSink.ConsumeCursor(FCursor) <> lsOk) then
          Close;
      end;
    mkClipboardReply:
      begin
        if not FClipWaiting or (Length(M.Data) < 1) or (Ord(M.Data[1]) > Ord(High(TLdStatus))) then
        begin
          Close;
          Exit;
        end;
        FClipText := Copy(M.Data, 2, Length(M.Data) - 1);
        FClipStatus := TLdStatus(Ord(M.Data[1]));
        if not ValidText(FClipText) or ((FClipStatus <> lsOk) and (FClipText <> '')) then
        begin
          Close;
          Exit;
        end;
        FClipWaiting := False;
        FClipReady := True;
      end;
    mkClose:
      Close;
  else
    Close;
  end;
end;

function TLdRemoteClient.Poll: TLdStatus;
var
  I: Integer;
  Raw: RawByteString;
  M: TLdMessage;
  S: TLdStatus;
begin
  if FState = ssClosed then
    Exit(lsClosed);
  try
    if not FTransport.Connected then
    begin
      if FState = ssWaiting then
        Fail(TransportFailure(FTransport, 'Transport closed before authentication; check server diagnostics'))
      else
        Fail(TransportFailure(FTransport, 'Transport disconnected'));
      Exit(lsClosed);
    end;
    FlushOutgoing;
    PollDecode;
    if FState = ssClosed then
      Exit(lsClosed);
    for I := 1 to 32 do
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
        Exit(lsInvalid);
      end;
      FLastRx := GetTickCount64;
      Handle(M);
      if FState = ssClosed then
      begin
        if FLastError = '' then
          FLastError := 'Session closed while handling message ' + IntToStr(Ord(M.Kind));
        Exit(lsClosed);
      end;
    end;
    FlushOutgoing;
    if FState = ssClosed then
      Exit(lsClosed);
    if (FOutgoingCount > 0) and (GetTickCount64 - FOutgoingSince > AliveTimeout) then
    begin
      Fail('Client send queue timeout');
      Exit(lsClosed);
    end;
    if (FVideoAssembly.Data <> '') and
       (GetTickCount64 - FLastFragment > FrameTimeout) then
    begin
      Fail('Video fragment timeout');
      Exit(lsClosed);
    end;
    if GetTickCount64 - FLastRx > AliveTimeout then
    begin
      if FState = ssWaiting then
        Fail('LazDesk authentication timeout')
      else
        Fail('Receive timeout');
      Exit(lsClosed);
    end;
    if (FState = ssActive) and (FOutgoingCount = 0) and
       (GetTickCount64 - FLastTx >= 1000) then
      if Send(mkHeartbeat, '') <> lsOk then
      begin
        Fail(TransportFailure(FTransport, 'Heartbeat send failed'));
        Exit(lsClosed);
      end;
    Result := lsOk;
  except
    on E: Exception do
    begin
      Fail('Exception while processing session (' + E.ClassName + ')');
      Result := lsFailed;
    end;
  end;
end;

function TLdRemoteClient.ControlEnabled: Boolean;
begin
  Result := (FState = ssActive) and FControlEnabled and not FControlPendingRequest;
end;

function TLdRemoteClient.RequestControl(Enable: Boolean): TLdStatus;
begin
  if (FState <> ssActive) or ((FPermissions * [lpKeyboard, lpMouse]) = []) then
    Exit(lsDenied);
  if FControlPendingRequest then
    Exit(lsAgain);
  if Enable = FControlEnabled then
    Exit(lsOk);
  Result := Send(mkControlRequest, AnsiChar(Ord(Enable)));
  if Result = lsOk then
    FControlPendingRequest := True;
end;

function TLdRemoteClient.SendInput(const E: TLdInputEvent): TLdStatus;
var
  Raw: RawByteString;
begin
  if not ControlEnabled or DesktopPaused or (FLastSeq = 0) or
     ((FPresentation <> nil) and (FPresentation.PresentedSequence = 0)) then
    Exit(lsDenied);
  if ((E.Kind in [ikMove, ikButton, ikWheel]) and not (lpMouse in FPermissions)) or
    ((E.Kind in [ikKey, ikText]) and not (lpKeyboard in FPermissions)) then
    Exit(lsDenied);
  // Preserve space for keys, releases, ACKs and control messages. A move
  // can be discarded without replaying an old pointer trajectory.
  if (E.Kind = ikMove) and (FOutgoingCount >= MaxOutgoingMessages - InputQueueReserve) then
    Exit(lsAgain);
  Raw := PackInput(E);
  if Raw = '' then
    Exit(lsInvalid);
  Result := Send(mkInput, PackAck(FLastSeq) + Raw);
  if Result <> lsOk then
    Fail(TransportFailure(FTransport, 'Input send failed: ' + StatusText(Result)))
  else if FRecorder <> nil then
    FRecorder.Input(0, E, lsOk); // local FIFO acceptance, not native result
end;

function TLdRemoteClient.SendText(const UTF8: RawByteString): TLdStatus;
var
  Events: TLdInputEvents;
  RequestId: QWord;
  Index, I: Integer;
begin
  if not ControlEnabled or DesktopPaused or (FLastSeq = 0) or not (lpKeyboard in FPermissions) or
     ((FPresentation <> nil) and (FPresentation.PresentedSequence = 0)) then
    Exit(lsDenied);
  if not DecodeInputText(UTF8, Events) then
    Exit(lsInvalid);
  if (FTextSent = High(QWord)) or (FTextSent - FTextTaken >= LDMaxTextReceipts) or
     (FOutgoingCount >= MaxOutgoingMessages - InputQueueReserve) then
    Exit(lsFull);
  RequestId := FTextSent + 1;
  Result := Send(mkTextRequest, PackAck(FLastSeq) + PackAck(RequestId) + UTF8);
  if Result = lsOk then
  begin
    Index := Integer((RequestId - 1) mod LDMaxTextReceipts);
    FTextCounts[Index] := Length(Events);
    FTextSent := RequestId;
    if FRecorder <> nil then
      for I := 0 to High(Events) do
        FRecorder.Input(0, Events[I], lsOk);
  end
  else if not (Result in [lsAgain, lsFull]) then
    Fail(TransportFailure(FTransport, 'Text request send failed'));
end;

function TLdRemoteClient.TakeTextReceipt(out Receipt: TLdTextReceipt): Boolean;
begin
  Result := FTextTaken < FTextReceived;
  Receipt := Default(TLdTextReceipt);
  if Result then
  begin
    Receipt := FTextReceipts[Integer(FTextTaken mod LDMaxTextReceipts)];
    Inc(FTextTaken);
  end;
end;

function TLdRemoteClient.SendShortcut(const Keys: array of Word): TLdStatus;
var
  Data: RawByteString;
  Events: TLdInputEvents;
  RequestId: QWord;
  Index, I: Integer;
begin
  if not ControlEnabled or DesktopPaused or (FLastSeq = 0) or not (lpKeyboard in FPermissions) or
     ((FPresentation <> nil) and (FPresentation.PresentedSequence = 0)) then
    Exit(lsDenied);
  Data := PackShortcutKeys(Keys);
  if (Data = '') or not BuildShortcut(Keys, Events) then Exit(lsInvalid);
  if (FShortcutSent = High(QWord)) or (FShortcutSent - FShortcutTaken >= LDMaxShortcutReceipts) or
     (FOutgoingCount >= MaxOutgoingMessages - InputQueueReserve) then Exit(lsFull);
  RequestId := FShortcutSent + 1;
  Result := Send(mkShortcutRequest, PackAck(FLastSeq) + PackAck(RequestId) + Data);
  if Result = lsOk then
  begin
    Index := Integer((RequestId - 1) mod LDMaxShortcutReceipts);
    FShortcutCounts[Index] := Length(Events);
    FShortcutSent := RequestId;
    if FRecorder <> nil then
      for I := 0 to High(Events) do FRecorder.Input(0, Events[I], lsOk);
  end
  else if not (Result in [lsAgain, lsFull]) then
    Fail(TransportFailure(FTransport, 'Shortcut request send failed'));
end;

function TLdRemoteClient.TakeShortcutReceipt(out Receipt: TLdShortcutReceipt): Boolean;
begin
  Result := FShortcutTaken < FShortcutReceived;
  Receipt := Default(TLdShortcutReceipt);
  if Result then
  begin
    Receipt := FShortcutReceipts[Integer(FShortcutTaken mod LDMaxShortcutReceipts)];
    Inc(FShortcutTaken);
  end;
end;

function TLdRemoteClient.CursorSnapshot(out Cursor: TLdCursor): Boolean;
begin
  Cursor := FCursor;
  Result := (FState = ssActive) and Cursor.VisibilityKnown;
end;

function TLdRemoteClient.DisplayLayout(out Layout: TLdDisplayLayout): Boolean;
begin
  Layout := Default(TLdDisplayLayout);
  Result := (FState = ssActive) and ValidFrame(FBaseFrame) and not DesktopPaused;
  if Result and (FPresentation <> nil) then
    Result := (FPresentation.PresentedSequence <> 0) and
      (FPresentation.PresentedSequence >= FLayoutFloor);
  if not Result then
    Exit;
  if FLayoutFloor = 0 then
    Layout := SurfaceLayout(FBaseFrame.Info.Width, FBaseFrame.Info.Height)
  else
  begin
    Result := (FLastSeq >= FLayoutFloor) and
      (FBaseFrame.Info.Width = FLayout.Width) and (FBaseFrame.Info.Height = FLayout.Height);
    if Result then
    begin
      Layout := FLayout;
      Layout.Items := Copy(FLayout.Items, 0, Length(FLayout.Items));
    end;
  end;
end;

procedure TLdRemoteClient.ResetInput;
begin
  if FState = ssActive then
    if Send(mkResetInput, '') <> lsOk then
      Fail(TransportFailure(FTransport, 'Input reset send failed'));
end;

function TLdRemoteClient.RequestClipboardRead: TLdStatus;
begin
  if (FState <> ssActive) or DesktopPaused or not (lpClipboardRead in FPermissions) then
    Exit(lsDenied);
  if FClipWaiting or FClipReady then
    Exit(lsAgain);
  Result := Send(mkClipboardRead, '');
  FClipWaiting := Result = lsOk;
  if Result <> lsOk then
    Fail(TransportFailure(FTransport, 'Clipboard read request failed: ' + StatusText(Result)));
end;

function TLdRemoteClient.RequestClipboardWrite(const Text: RawByteString): TLdStatus;
begin
  if (FState <> ssActive) or DesktopPaused or not (lpClipboardWrite in FPermissions) then
    Exit(lsDenied);
  if not ValidText(Text) then
    Exit(lsInvalid);
  if FClipWaiting or FClipReady then
    Exit(lsAgain);
  Result := Send(mkClipboardWrite, Text);
  FClipWaiting := Result = lsOk;
  if Result <> lsOk then
    Fail(TransportFailure(FTransport, 'Clipboard write request failed: ' + StatusText(Result)));
end;

function TLdRemoteClient.ClipboardReply(out Status: TLdStatus; out Text: RawByteString): Boolean;
begin
  Result := FClipReady;
  Status := lsAgain;
  Text := '';
  if Result then
  begin
    Status := FClipStatus;
    Text := FClipText;
    FClipText := '';
    FClipReady := False;
  end;
end;

procedure TLdRemoteClient.Fail(const Reason: string);
begin
  if FLastError = '' then
    FLastError := Reason;
  Close;
end;

procedure TLdRemoteClient.Close;
begin
  if FState = ssClosed then
    Exit;
  if (FState = ssActive) and (FRecorder <> nil) then
    try
      FRecorder.Notice(0, 'viewer disconnected');
    except
    end;
  FState := ssClosed;
  FControlEnabled := False;
  FControlPendingRequest := False;
  FPermissions := [];
  FClipWaiting := False;
  FClipReady := False;
  FClipText := '';
  if FOutgoing <> nil then
    FOutgoing.Close;
  FOutgoingPending := '';
  FOutgoingCount := 0;
  // Close the transport before joining a slow decoder.
  try
    if FTransport <> nil then
      FTransport.Close;
  except
  end;
  FreeAndNil(FDecodeWorker);
  FDecodeSequence := 0;
  FDecodeBaseSequence := 0;
  FDecodeAreas := nil;
  if FPresentation <> nil then
    FPresentation.Reset;
  FVideoAssembly := Default(TLdVideoAssembly);
  FBaseFrame := Default(TLdFrame);
  FLayout := Default(TLdDisplayLayout);
  FLayoutFloor := 0;
  FCursor := Default(TLdCursor);
  try
    if FCursorSink <> nil then
      FCursorSink.ConsumeCursor(FCursor);
  except
  end;
end;

end.

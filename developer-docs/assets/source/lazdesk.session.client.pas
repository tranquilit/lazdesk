unit lazdesk.session.client;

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

implementation

uses
  lazdesk.serialization;

const
  /// Receive inactivity or blocked outgoing-queue deadline, in milliseconds.
  AliveTimeout = 10000;
  /// Maximum interval between received video fragments, in milliseconds.
  FrameTimeout = 10000;
  /// Maximum queued outgoing protocol messages.
  MaxOutgoingMessages = 512;
  /// Queue capacity reserved from ordinary input events for critical messages.
  InputQueueReserve = 64;
  /// Number of consecutive rejected video frames before closing the session.
  MaxRejectedFrames = 3;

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
  if FRecorder = Recorder then
    Exit;
  if (Recorder <> nil) and (FState = ssClosed) then
    raise ELazDesk.Create('Cannot record a closed session');
  FRecorder := Recorder;
  if (Recorder = nil) or (FState <> ssActive) then
    Exit;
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
        ClearFrameSink(FSink);
        if FCursorSink <> nil then
          FCursorSink.ConsumeCursor(FCursor);
        // Ordered transport: all old accepted fragments precede this marker.
        // Drop a partial assembly immediately. A fully submitted decoder job
        // still drains its ACK and is discarded by CompleteDecode.
        FVideoAssembly := Default(TLdVideoAssembly);
        FLastFragment := 0;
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
          Exit;  // duplicate receipt, never apply text again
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
        if Shortcut.RequestId <= FShortcutReceived then
          Exit;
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
    FRecorder.Input(0, E, lsOk);  // local FIFO acceptance, not native result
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
  if (Data = '') or not BuildShortcut(Keys, Events) then
    Exit(lsInvalid);
  if (FShortcutSent = High(QWord)) or (FShortcutSent - FShortcutTaken >= LDMaxShortcutReceipts) or
     (FOutgoingCount >= MaxOutgoingMessages - InputQueueReserve) then
       Exit(lsFull);
  RequestId := FShortcutSent + 1;
  Result := Send(mkShortcutRequest, PackAck(FLastSeq) + PackAck(RequestId) + Data);
  if Result = lsOk then
  begin
    Index := Integer((RequestId - 1) mod LDMaxShortcutReceipts);
    FShortcutCounts[Index] := Length(Events);
    FShortcutSent := RequestId;
    if FRecorder <> nil then
      for I := 0 to High(Events) do
        FRecorder.Input(0, Events[I], lsOk);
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
  ClearFrameSink(FSink);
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

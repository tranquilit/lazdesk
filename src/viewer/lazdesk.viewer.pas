unit lazdesk.viewer;

{$mode objfpc}{$H+}{$B-}

interface

uses
  SysUtils,
  lazdesk.core,
  lazdesk.metrics,
  lazdesk.render,
  lazdesk.cursor,
  lazdesk.transport,
  lazdesk.protocol,
  lazdesk.codec,
  lazdesk.compositor,
  lazdesk.video.fragments,
  lazdesk.input;

type
  TLdStreamState = (lvsLive, lvsPaused, lvsSuspended);

  TLdViewerMetrics = record
    StepTime, StepInterval, SendTime, VideoTime, DecodeTime, CompositionTime,
      DeltaTime, PresentTime, AssemblyTime: TLdTiming;
    CursorMessages, DecodeJobs: QWord;
    ReceivedBytes, SentBytes, FragmentsReceived, FullFrames, DeltaFrames,
      PresentedFrames, AckedFrames, NackedFrames: QWord;
  end;

  /// Viewer state, distinct from permission to inject input.
  TLdViewerState = (vsDisconnected, vsAuthenticating, vsConnected);

  /// Portable owner-thread viewer. Its ACK is issued only after the sink
  // accepts the decoded image; input refers to that displayed sequence.
  TLdViewer = class
  private
    fMetrics: TLdViewerMetrics;
    fLastStepAt: QWord;
    fHasStep: Boolean;
    fSink: ILdFrameSink;
    fConnection: ILdConnection;
    fTransport: ILdTransport;
    fProtocol: ILdProtocol;
    fDecoder: ILdDecoder;
    fWorker: TObject;
    fAccelerated, fDecodePending, fHideControlCursor: Boolean;
    fStream: TLdStreamState;
    fStreamInfo: TLdStreamInfo;
    fCursor: TLdCursor;

    fAssembly: TLdVideoAssembly;
    fState: TLdViewerState;
    fPermissions: TLdPermissions;
    fLayoutGeneration, fLastSeq, fLastWireSeq, fEpoch, fLastSeen, fLastPing, fAssemblyAt: QWord;
    fControl, fControlPending, fBusy, fClipboardPending, fClipboardReady: Boolean;
    fAllowUnprotected: Boolean;
    fClipboardStatus: TLdStatus;
    fClipboardText: RawByteString;
    fLayout: TLdDisplayLayout;
    fLastError: string;
    function GetLayout: TLdDisplayLayout;
    procedure CheckOwnerOperation;
    procedure SetAllowUnprotected(Value: Boolean);
    procedure DisconnectInternal;
    function Send(Kind: TLdMessageKind; const Data: RawByteString): TLdStatus;
    procedure ResetVideo;
    function Handle(const Msg: TLdMessage): Boolean;
    function ApplyVideo(const Msg: TLdMessage): Boolean;
    function FinishVideo: Boolean;
    procedure PresentCursor;
    procedure SetHideControlCursor(Value: Boolean);
  public
    /// Owner-thread snapshot; cumulative until ResetMetrics.
    function Metrics: TLdViewerMetrics;
    procedure ResetMetrics;
    function AcceleratedRegionDecode: Boolean;
    /// The sink must accept complete frames and support immediate clearing.
    constructor Create(const Sink: ILdFrameSink);
    /// Disconnect before releasing the rendering resources.
    destructor Destroy; override;
    /// Attach an established transport meeting the channel policy and send the token.
    procedure Connect(const Transport: ILdTransport; const Token: RawByteString); overload;
    /// Attach an owning connection; no extra WebSocket is opened.
    procedure Connect(const Connection: ILdConnection; const Token: RawByteString); overload;
    /// Clear the image and close the logical connection.
    procedure Disconnect;
    /// Progress reception, decoding and presentation on the owner thread.
    function Step: TLdStatus;
    /// Ask the assisted host for consent (False releases control).
    function RequestControl(Enable: Boolean = True): TLdStatus;
    /// Send a normalized input event against the last accepted presentation.
    function SendInput(const E: TLdInputEvent): TLdStatus;
    /// Send a UTF-8 text commit, without logging its contents on the host.
    function SendText(const Text: RawByteString): TLdStatus;
    /// Send an explicitly requested shortcut.
    function SendShortcut(const Keys: array of Word): TLdStatus;
    /// Release held keys/buttons without withdrawing the control grant.
    // RequestControl(False) explicitly withdraws control.
    procedure ResetInput;
    /// Resolve a shared display ID to its transmitted pixel rectangle.
    function DisplayBounds(ID: QWord; out Area: TLdRect): Boolean;
    /// Request text from the remote clipboard, subject to local consent.
    function RequestClipboardRead: TLdStatus;
    /// Request replacement of the remote clipboard text.
    function RequestClipboardWrite(const Text: RawByteString): TLdStatus;
    /// Retrieve the result of the single outstanding clipboard request.
    function TakeClipboardReply(out Status: TLdStatus; out Text: RawByteString): Boolean;
    /// Explicit opt-in for unencrypted tests. Change only when disconnected.
    property AllowUnprotected: Boolean read fAllowUnprotected write SetAllowUnprotected;
    /// Current connection state.
    property State: TLdViewerState read fState;
    /// Last host-reported public settings, refreshed after each epoch.
    property StreamInfo: TLdStreamInfo read fStreamInfo;
    property StreamState: TLdStreamState read fStream;
    property DecodePending: Boolean read fDecodePending;
    property DisplayedSequence: QWord read fLastSeq;
    /// Local counter, including disconnects and reuse of a remote epoch.
    property LayoutGeneration: QWord read fLayoutGeneration;
    property Epoch: QWord read fEpoch;
    property RemoteCursor: TLdCursor read fCursor;
    /// Hide only the remote overlay while the local user controls this desktop.
    property HideCursorDuringControl: Boolean read fHideControlCursor write SetHideControlCursor;
    /// True only after explicit local control consent.
    property ControlEnabled: Boolean read fControl;
    /// True while the assisted host has a pending consent request.
    property ControlPending: Boolean read fControlPending;
    /// Last effective permission set received from the assisted host.
    property Permissions: TLdPermissions read fPermissions;
    /// Current transmitted pixel geometry (not the whole physical desktop).
    property Layout: TLdDisplayLayout read GetLayout;
    /// Latest local failure message.
    property LastError: string read fLastError;
  end;

implementation

uses
  Classes, SyncObjs,
  lazdesk.serialization,
  lazdesk.codec.jpeg,
  lazdesk.delta,
  lazdesk.presentation,
  lazdesk.clipboard;

const
  /// Hard upper bounds shared with the server's admission/heartbeat policy.
  PingInterval = 5000;
  PeerTimeout = 20000;
  AuthTimeout = 10000;
  AssemblyTimeout = 15000;
  MaxMessagesPerStep = 16;

type
  TLdDecodeJob = record
    Generation, LastSeq: QWord;
    Width, Height: Integer;
    Msg: TLdMessage;
  end;
  TLdDecodeResult = record
    Kind: TLdMessageKind;
    Valid, Success: Boolean;
    Frame: TLdFrame;
    Areas: TLdRects;
    Seq, Base, DecodeMs, ComposeMs, VideoMs: QWord;
  end;
  // One logical frame outstanding. Cancellation never touches codec state on
  // the owner thread. A job already decoding can finish but cannot publish.
  TLdDecodeThread = class(TThread)
  private
    Lock: TRTLCriticalSection;
    Wake: TEvent;
    Generation: QWord;
    Ready, Queued, StartedWorker: Boolean;
    Pending: TLdDecodeJob;
    Completed: TLdDecodeResult;
    Decoder: ILdDecoder;
    Compositor: ILdCompositor;
    function Decode(const Job: TLdDecodeJob; out Output: TLdDecodeResult): Boolean;
  protected
    procedure Execute; override;
  public
    constructor Create(const ADecoder: ILdDecoder);
    destructor Destroy; override;
    procedure Submit(const Job: TLdDecodeJob);
    procedure Cancel;
    function Collect(out Value: TLdDecodeResult): Boolean;
  end;

constructor TLdDecodeThread.Create(const ADecoder: ILdDecoder);
begin
  inherited Create(True);
  InitCriticalSection(Lock);
  Decoder := ADecoder;
  Wake := TEvent.Create(nil,False,False,'');
  Start;
  StartedWorker := True;
end;

destructor TLdDecodeThread.Destroy;
begin
  if StartedWorker then
  begin
    Terminate;
    Wake.SetEvent;
    WaitFor;
  end;
  Wake.Free;
  DoneCriticalSection(Lock);
  inherited Destroy;
end;

procedure TLdDecodeThread.Cancel;
begin
  EnterCriticalSection(Lock);
  try
    Inc(Generation);
    Queued := False;
    Ready := False;
    Pending := Default(TLdDecodeJob);
    Completed := Default(TLdDecodeResult);
    Wake.SetEvent;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

procedure TLdDecodeThread.Submit(const Job: TLdDecodeJob);
begin
  EnterCriticalSection(Lock);
  try
    Pending := Job;
    Pending.Generation := Generation;
    Queued := True;
    Wake.SetEvent;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

function TLdDecodeThread.Collect(out Value: TLdDecodeResult): Boolean;
begin
  EnterCriticalSection(Lock);
  try
    Result := Ready;
    if not Ready then Exit;
    Value := Completed;
    Completed := Default(TLdDecodeResult);
    Ready := False;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

procedure TLdDecodeThread.Execute;
var
  J: TLdDecodeJob;
  R: TLdDecodeResult;
  Active, T, Cur: QWord;
begin
  Active := High(QWord);
  while not Terminated do
  begin
    Wake.WaitFor(High(Cardinal));
    if Terminated then Break;
    J := Default(TLdDecodeJob);
    EnterCriticalSection(Lock);
    try
      Cur := Generation;
      if Queued then J := Pending;
      Queued := False;
      Pending := Default(TLdDecodeJob);
    finally
      LeaveCriticalSection(Lock);
    end;
    try
      if Active <> Cur then
      begin
        Compositor := nil;
        Decoder.Reset;
        Active := Cur;
      end;
      if J.Msg.Data = '' then Continue;
      T := GetTickCount64;
      if Compositor = nil then Compositor := CreateCompositor;
      R.Valid := Decode(J,R);
      R.VideoMs := GetTickCount64 - T;
    except
      R := Default(TLdDecodeResult);
    end;
    EnterCriticalSection(Lock);
    try
      if Generation = J.Generation then
      begin
        Completed := R;
        Ready := True;
      end;
    finally
      LeaveCriticalSection(Lock);
    end;
    R := Default(TLdDecodeResult);
    J := Default(TLdDecodeJob);
  end;
  Compositor := nil;
  Decoder := nil;
end;

function TLdDecodeThread.Decode(const Job: TLdDecodeJob; out Output: TLdDecodeResult): Boolean;
var
  StageAt, Seq, Base: QWord;
  Msg: TLdMessage;
  E: TLdEncoded;
  U: TLdEncodedUpdate;
  F: TLdFrame;
  Areas: TLdRects;
  I: Integer;
  S: TLdStatus;
begin
  Output := Default(TLdDecodeResult);
  Result := False;
  Msg := Job.Msg;
  Base := 0;
  if Msg.Kind = mkFrame then
  begin
    if not UnpackEncoded(Msg.Data, E) or (E.Codec <> lcJpeg) or not E.KeyFrame then Exit;
    Seq := E.Info.Sequence;
    if Seq <= Job.LastSeq then Exit;
    if (Job.Width <> E.Info.Width) or (Job.Height <> E.Info.Height) then Exit;
    StageAt := GetTickCount64;
    try
      S := Decoder.Decode(E,F);
    finally
      Output.DecodeMs := GetTickCount64 - StageAt;
    end;
    if S = lsOk then
    begin
      StageAt := GetTickCount64;
      try
        S := Compositor.Reset(F);
      finally
        Output.ComposeMs := GetTickCount64 - StageAt;
      end;
    end;
  end
  else if Msg.Kind = mkDelta then
  begin
    if not UnpackDelta(Msg.Data,U) or (U.Sequence <= Job.LastSeq) then Exit;
    Seq := U.Sequence;
    Base := U.BaseSequence;
    SetLength(Areas, Length(U.Patches));
    for I := 0 to High(U.Patches) do
    begin
      if (U.Patches[I].Encoded.Codec <> lcJpeg) or not U.Patches[I].Encoded.KeyFrame then Exit;
      Areas[I] := U.Patches[I].Area;
    end;
    StageAt := GetTickCount64;
    try
      S := ApplyEncodedDelta(U,Decoder,Compositor);
    finally
      Output.DecodeMs := GetTickCount64 - StageAt;
    end;
  end
  else Exit;
  Output.Kind := Msg.Kind;
  Output.Seq := Seq;
  Output.Base := Base;
  Output.Areas := Areas;
  Output.Success := (S = lsOk) and Compositor.Snapshot(Output.Frame);
  if Output.Success and ((Output.Frame.Info.Sequence <> Seq) or
    (Output.Frame.Info.Width <> Job.Width) or (Output.Frame.Info.Height <> Job.Height)) then Exit;
  Result := True;
end;

constructor TLdViewer.Create(const Sink: ILdFrameSink);
var
  Region: ILdRegionDecoder;
  Clearable: ILdFrameClearSink;
begin
  inherited Create;
  if (Sink = nil) or not Supports(Sink, ILdFrameClearSink, Clearable) then
    raise ELazDesk.Create('Viewer requires a clearable sink');
  fSink := Sink;
  fProtocol := CreateProtocol;
  fDecoder := CreateJpegDecoder;
  fAccelerated := Supports(fDecoder, ILdRegionDecoder, Region) and Region.CanDecodeRegions;
  fHideControlCursor := True;
end;

destructor TLdViewer.Destroy;
begin
  DisconnectInternal;
  fWorker.Free;
  inherited Destroy;
end;

procedure TLdViewer.CheckOwnerOperation;
begin
  if fBusy then
    raise ELazDesk.Create('Viewer callbacks must not mutate the viewer');
end;

procedure TLdViewer.SetAllowUnprotected(Value: Boolean);
begin
  CheckOwnerOperation;
  if fState <> vsDisconnected then
    raise ELazDesk.Create('Change transport policy only while disconnected');
  fAllowUnprotected := Value;
end;

function TLdViewer.Send(Kind: TLdMessageKind; const Data: RawByteString): TLdStatus;
var
  MetricStarted: QWord;
  Wire: RawByteString;
begin
  MetricStarted := GetTickCount64;
  try
    if (fTransport = nil) or not fTransport.Connected then
      Exit(lsClosed);
    Wire := fProtocol.Pack(Kind, Data);
    if (Wire = '') or (Length(Wire) > fTransport.MaxMessage) then
      Exit(lsInvalid);
    Result := fTransport.Send(Wire);
    if Result = lsOk then Inc(fMetrics.SentBytes, Length(Wire));
  finally
    ObserveTiming(fMetrics.SendTime, GetTickCount64 - MetricStarted);
  end;
end;

procedure TLdViewer.Connect(const Transport: ILdTransport; const Token: RawByteString);
begin
  if (Transport <> nil) and (Transport = fTransport) then
    raise ELazDesk.Create('Transport already attached');
  Connect(OwnTransport(Transport), Token);
end;

procedure TLdViewer.Connect(const Connection: ILdConnection; const Token: RawByteString);
var
  T: ILdTransport;
begin
  CheckOwnerOperation;
  if (Connection = nil) or not Connection.Connected or (Length(Token) < 32) or
    (Length(Token) > 256) then
    raise ELazDesk.Create('Missing connection or invalid invitation token');
  T := Connection.Transport;
  if (T = fTransport) or not ChannelAllowed(T, fAllowUnprotected) or (T.MaxMessage < 1024) then
    raise ELazDesk.Create('Protected unused transport required');
  DisconnectInternal;
  fLastError := '';
  fConnection := Connection;
  fTransport := T;
  fState := vsAuthenticating;
  fLastSeen := GetTickCount64;
  fLastPing := fLastSeen;
  try
    Require(Send(mkHello, Token), 'Send authentication');
  except
    DisconnectInternal;
    raise;
  end;
end;

function TLdViewer.GetLayout: TLdDisplayLayout;
begin
  Result := fLayout;
  Result.Items := Copy(fLayout.Items);
end;

function TLdViewer.DisplayBounds(ID: QWord; out Area: TLdRect): Boolean;
var
  I: Integer;
begin
  Area := Default(TLdRect);
  for I := 0 to High(fLayout.Items) do
    if fLayout.Items[I].Id = ID then
      Exit(DisplayArea(fLayout, I, Area));
  Result := False;
end;

procedure TLdViewer.ResetVideo;
begin
  fAssembly := Default(TLdVideoAssembly);
  fAssemblyAt := 0;
  fLastSeq := 0;
  Inc(fLayoutGeneration);
  fLayout := Default(TLdDisplayLayout);
  if fWorker <> nil then TLdDecodeThread(fWorker).Cancel;
  fDecodePending := False;
  fCursor := Default(TLdCursor);
  fStream := lvsLive;
  fStreamInfo := Default(TLdStreamInfo);
  ClearFrameSink(fSink);
end;

procedure TLdViewer.DisconnectInternal;
begin
  fState := vsDisconnected;
  fControl := False;
  fControlPending := False;
  fPermissions := [];
  fEpoch := 0;
  fLastWireSeq := 0;
  fClipboardPending := False;
  fClipboardReady := False;
  fClipboardText := '';
  AbortTransport(fTransport);
  ResetVideo;
  try
    if fConnection <> nil then
      fConnection.Close;
  finally
    fTransport := nil;
    fConnection := nil;
  end;
end;

procedure TLdViewer.Disconnect;
begin
  CheckOwnerOperation;
  DisconnectInternal;
end;

function TLdViewer.ApplyVideo(const Msg: TLdMessage): Boolean;
var
  J: TLdDecodeJob;
begin
  Result := False;
  if fDecodePending or (fStream <> lvsLive) then Exit;
  if fWorker = nil then
  begin
    fWorker := TLdDecodeThread.Create(fDecoder);
    fDecoder := nil;
  end;
  J := Default(TLdDecodeJob);
  J.Msg := Msg;
  J.Width := fLayout.Width;
  J.Height := fLayout.Height;
  J.LastSeq := fLastWireSeq;
  TLdDecodeThread(fWorker).Submit(J);
  fDecodePending := True;
  Inc(fMetrics.DecodeJobs);
  Result := True;
end;

function TLdViewer.FinishVideo: Boolean;
var
  R: TLdDecodeResult;
  T: QWord;
  S: TLdStatus;
begin
  if not fDecodePending or not TLdDecodeThread(fWorker).Collect(R) then Exit(True);
  fDecodePending := False;
  if not R.Valid then Exit(False);
  ObserveTiming(fMetrics.VideoTime,R.VideoMs);
  if R.Kind = mkFrame then
  begin
    ObserveTiming(fMetrics.DecodeTime,R.DecodeMs);
    ObserveTiming(fMetrics.CompositionTime,R.ComposeMs);
  end
  else ObserveTiming(fMetrics.DeltaTime,R.DecodeMs);
  fLastWireSeq := R.Seq;
  if R.Success then
  begin
    T := GetTickCount64;
    S := DeliverFrame(fSink,R.Frame,R.Base,R.Areas);
    ObserveTiming(fMetrics.PresentTime, GetTickCount64 - T);
    if S = lsOk then
    begin
      Inc(fMetrics.PresentedFrames);
      if R.Kind = mkFrame then Inc(fMetrics.FullFrames) else Inc(fMetrics.DeltaFrames);
      if Send(mkFrameAck,PackAck(R.Seq)) <> lsOk then Exit(False);
      Inc(fMetrics.AckedFrames);
      if (fLastSeq = 0) and fCursor.Visible then PresentCursor;
      fLastSeq := R.Seq;
      Exit(True);
    end;
  end;
  fLastSeq := 0;
  TLdDecodeThread(fWorker).Cancel;
  ClearFrameSink(fSink);
  Result := Send(mkFrameNack,PackAck(R.Seq)) = lsOk;
  if Result then Inc(fMetrics.NackedFrames);
end;

procedure TLdViewer.PresentCursor;
var
  Sink: ILdCursorSink;
begin
  if Supports(fSink, ILdCursorSink, Sink) then
    if fHideControlCursor and fControl then Sink.ConsumeCursor(Default(TLdCursor))
    else Sink.ConsumeCursor(fCursor);
end;

procedure TLdViewer.SetHideControlCursor(Value: Boolean);
begin
  CheckOwnerOperation;
  fHideControlCursor := Value;
  PresentCursor;
end;

function TLdViewer.Handle(const Msg: TLdMessage): Boolean;
var
  Seq: QWord;
  Complete: TLdMessage;
  Progress: RawByteString;
  S: TLdStatus;
  P: TLdPermissions;
begin
  Result := False;
  if (fState = vsAuthenticating) and (Msg.Kind <> mkAccepted) then Exit;
  case Msg.Kind of
    mkAccepted:
      begin
        if (Length(Msg.Data) <> 1) or not ParsePermissions(Ord(Msg.Data[1]),P) or not (lpView in P) then Exit;
        fPermissions := P;
        fState := vsConnected;
        if [lpKeyboard,lpMouse] * P <> [lpKeyboard,lpMouse] then fControl := False;
      end;
    mkDesktopEpoch:
      begin
        if not UnpackAck(Msg.Data,Seq) or (Seq <= fEpoch) then Exit;
        fEpoch := Seq;
        fControl := False;
        fControlPending := False;
        ResetVideo;
      end;
    mkStreamState:
      begin
        if (fEpoch = 0) or (Length(Msg.Data) <> 10) or
          (Ord(Msg.Data[1]) > Ord(High(TLdStreamState))) or
          (fStreamInfo.Available and (Ord(fStream) <> Ord(Msg.Data[1]))) or
          not UnpackStreamInfo(Copy(Msg.Data,2,9), fStreamInfo) then Exit;
        fStream := TLdStreamState(Ord(Msg.Data[1]));
        if not fStreamInfo.SeparateCursor and fCursor.Visible then
        begin
          fCursor := Default(TLdCursor);
          PresentCursor;
        end;
      end;
    mkCursor:
      begin
        if (fStream <> lvsLive) or not fStreamInfo.SeparateCursor or
           not ValidDisplayLayout(fLayout) or (Msg.Data = '') then Exit;
        case Msg.Data[1] of
          #0: if not UnpackCursor(Copy(Msg.Data,2,MaxInt),fCursor) then Exit;
          #1:
            begin
              if not fCursor.Visible or not UnpackAck(Copy(Msg.Data,2,MaxInt),Seq) or
                 (Seq > High(Cardinal)) then Exit;
              fCursor.X := Word(Seq and 65535);
              fCursor.Y := Word(Seq shr 16);
            end;
        else Exit;
        end;
        Inc(fMetrics.CursorMessages);
        PresentCursor;
      end;
    mkDisplayLayout:
      begin
        if (fStream <> lvsLive) or not fStreamInfo.Available then Exit;
        if (fEpoch = 0) or (fAssembly.Data <> '') or ValidDisplayLayout(fLayout) or
           not UnpackDisplayLayout(Msg.Data, fLayout) then Exit;
        Inc(fLayoutGeneration);
        if (fLayout.Bounds.X <> 0) or (fLayout.Bounds.Y <> 0) or
           (fLayout.Bounds.W <> fLayout.Width) or
           (fLayout.Bounds.H <> fLayout.Height) then Exit;
      end;
    mkControlState:
      begin
        if (Length(Msg.Data) <> 1) or not (Msg.Data[1] in [#0,#1,#2]) then Exit;
        fControl := Msg.Data[1] = #1;
        fControlPending := Msg.Data[1] = #2;
        PresentCursor;
      end;
    mkHeartbeat: if Msg.Data <> '' then Exit;
    mkVideoFragment:
      begin
        if fDecodePending or (fEpoch = 0) or not ValidDisplayLayout(fLayout) or
          not VideoFragmentSequence(Msg.Data,Seq) or (Seq <= fLastWireSeq) then Exit;
        if fAssembly.Data = '' then fAssemblyAt := GetTickCount64;
        S := ReceiveVideoFragment(fAssembly,Msg.Data,Complete,Progress);
        if S in [lsAgain, lsOk] then Inc(fMetrics.FragmentsReceived);
        if not (S in [lsAgain,lsOk]) or (Send(mkVideoProgress,Progress) <> lsOk) then Exit;
        if S = lsOk then
        begin
          ObserveTiming(fMetrics.AssemblyTime, GetTickCount64 - fAssemblyAt);
          fAssemblyAt := 0;
          Exit(ApplyVideo(Complete));
        end;
      end;
    mkClipboardReply:
      begin
        if not fClipboardPending or (Length(Msg.Data) < 1) or (Ord(Msg.Data[1]) > Ord(High(TLdStatus))) then Exit;
        fClipboardText := Copy(Msg.Data,2,MaxInt);
        if not ValidText(fClipboardText) then Exit;
        fClipboardStatus := TLdStatus(Ord(Msg.Data[1]));
        fClipboardPending := False;
        fClipboardReady := True;
      end;
  else
    Exit;
  end;
  Result := True;
end;

function TLdViewer.Step: TLdStatus;
var
  MetricStarted: QWord;
  I: Integer;
  Wire: RawByteString;
  Msg: TLdMessage;
  NowMs: QWord;
begin
  CheckOwnerOperation;
  if fState = vsDisconnected then Exit(lsClosed);
  MetricStarted := GetTickCount64;
  if fHasStep then ObserveTiming(fMetrics.StepInterval, MetricStarted - fLastStepAt);
  fLastStepAt := MetricStarted;
  fHasStep := True;
  try
    fBusy := True;
    try
      try
        NowMs := GetTickCount64;
        if not fConnection.Connected or not ChannelAllowed(fTransport, fAllowUnprotected) or
          ((fState = vsAuthenticating) and (NowMs-fLastSeen > AuthTimeout)) or
          (NowMs-fLastSeen > PeerTimeout) or ((fAssemblyAt <> 0) and (NowMs-fAssemblyAt > AssemblyTimeout)) then
          raise ELazDesk.Create('Connection or assembly timeout');
        for I := 1 to MaxMessagesPerStep do
        begin
          Result := fTransport.Receive(Wire);
          if Result = lsOk then Inc(fMetrics.ReceivedBytes, Length(Wire));
          if Result = lsAgain then Break;
          if (Result <> lsOk) or (Length(Wire) > LDVideoChunk + LDVideoFragmentHeader + 8) or
            not fProtocol.Unpack(Wire,Msg) or not Handle(Msg) then
            raise ELazDesk.Create('Invalid or closed session');
          fLastSeen := NowMs;
        end;
        if not FinishVideo then raise ELazDesk.Create('Video decoding or ACK failed');
        if (fState = vsConnected) and (NowMs-fLastPing >= PingInterval) then
        begin
          Require(Send(mkHeartbeat,''),'Heartbeat');
          fLastPing := NowMs;
        end;
        Result := lsOk;
      except
        on E: Exception do
        begin
          fLastError := 'Viewer operation failed: ' + E.ClassName;
          DisconnectInternal;
          Result := lsClosed;
        end;
      end;
    finally
      fBusy := False;
    end;
  finally
    ObserveTiming(fMetrics.StepTime, GetTickCount64 - MetricStarted);
  end;
end;

function TLdViewer.RequestControl(Enable: Boolean): TLdStatus;
begin
  CheckOwnerOperation;
  if fState <> vsConnected then Exit(lsClosed);
  if Enable and (fLastSeq = 0) then Exit(lsAgain);
  if not Enable then begin fControl := False; fControlPending := False; PresentCursor; end;
  Result := Send(mkControlRequest,AnsiChar(Ord(Enable)));
  if (Result = lsOk) and Enable then fControlPending := True;
  if (Result <> lsOk) and not Enable then DisconnectInternal;
end;

function TLdViewer.SendInput(const E: TLdInputEvent): TLdStatus;
begin
  CheckOwnerOperation;
  if (fState <> vsConnected) or not fControl or (fLastSeq = 0) then Exit(lsDenied);
  if not ValidInput(E) then Exit(lsInvalid);
  if ((E.Kind in [ikMove,ikButton,ikWheel]) and not (lpMouse in fPermissions)) or
    ((E.Kind in [ikKey,ikText]) and not (lpKeyboard in fPermissions)) then Exit(lsDenied);
  Result := Send(mkInput,PackAck(fLastSeq) + lazdesk.serialization.PackInput(E));
end;

function TLdViewer.SendText(const Text: RawByteString): TLdStatus;
var Events: TLdInputEvents;
begin
  CheckOwnerOperation;
  if not fControl or (fLastSeq = 0) or not (lpKeyboard in fPermissions) then Exit(lsDenied);
  if not DecodeInputText(Text,Events) then Exit(lsInvalid);
  Result := Send(mkTextRequest,PackAck(fLastSeq) + Text);
end;

function TLdViewer.SendShortcut(const Keys: array of Word): TLdStatus;
var Body: RawByteString;
begin
  CheckOwnerOperation;
  if not fControl or (fLastSeq = 0) or not (lpKeyboard in fPermissions) then Exit(lsDenied);
  Body := PackShortcutKeys(Keys);
  if Body = '' then Exit(lsInvalid);
  Result := Send(mkShortcutRequest,PackAck(fLastSeq) + Body);
end;

procedure TLdViewer.ResetInput;
begin
  CheckOwnerOperation;
  if (fState = vsConnected) and fControl then
    if Send(mkResetInput, '') <> lsOk then
      DisconnectInternal;
end;

function TLdViewer.RequestClipboardRead: TLdStatus;
begin
  CheckOwnerOperation;
  if not (lpClipboardRead in fPermissions) then Exit(lsDenied);
  if fClipboardPending or fClipboardReady then Exit(lsAgain);
  Result := Send(mkClipboardRead,'');
  fClipboardPending := Result = lsOk;
end;

function TLdViewer.RequestClipboardWrite(const Text: RawByteString): TLdStatus;
begin
  CheckOwnerOperation;
  if not (lpClipboardWrite in fPermissions) then Exit(lsDenied);
  if fClipboardPending or fClipboardReady then Exit(lsAgain);
  if not ValidText(Text) then Exit(lsInvalid);
  Result := Send(mkClipboardWrite,Text);
  fClipboardPending := Result = lsOk;
end;

function TLdViewer.TakeClipboardReply(out Status: TLdStatus; out Text: RawByteString): Boolean;
begin
  CheckOwnerOperation;
  Result := fClipboardReady;
  Status := fClipboardStatus;
  Text := fClipboardText;
  fClipboardReady := False;
  fClipboardText := '';
end;

function TLdViewer.Metrics: TLdViewerMetrics;
begin
  CheckOwnerOperation;
  Result := fMetrics;
end;

procedure TLdViewer.ResetMetrics;
begin
  CheckOwnerOperation;
  fMetrics := Default(TLdViewerMetrics);
  fHasStep := False;
end;

function TLdViewer.AcceleratedRegionDecode: Boolean;
begin
  CheckOwnerOperation;
  Result := fAccelerated;
end;

end.

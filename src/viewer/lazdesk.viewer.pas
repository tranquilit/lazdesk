unit lazdesk.viewer;

{$mode objfpc}{$H+}{$B-}

interface

uses
  SysUtils,
  lazdesk.core,
  lazdesk.metrics,
  lazdesk.render,
  lazdesk.presentation,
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
      DeltaTime, PresentTime, AssemblyTime, PresentationLagTime: TLdTiming;
    CursorMessages, DecodeJobs, AppliedFrames, CoalescedFrames, SubmittedFrames, ParallelFullFrames, DisplayFrames, MoveFrames, FeedbackRetries: QWord;
    ReceivedBytes, SentBytes, FragmentsReceived, FullFrames, DeltaFrames,
      PresentedFrames, AckedFrames, NackedFrames: QWord;
  end;

  /// Viewer state, distinct from permission to inject input.
  TLdViewerState = (vsDisconnected, vsAuthenticating, vsConnected);

  /// Portable owner-thread viewer. Its ACK confirms successful composition;
  // a separate message confirms the renderer accepted the displayed sequence.
  TLdViewer = class
  private
    fMetrics: TLdViewerMetrics;
    fNetwork: TLdNetworkMeter;
    fProbe: TLdRttProbe;
    fLastStepAt: QWord;
    fHasStep: Boolean;
    fSink: ILdFrameSink;
    fPresentation: ILdPresentationFeedback;
    fLastPublished,fLastReported: QWord;
    fAppliedHistory, fAppliedAt: array[0..LDPresentationHistory-1] of QWord;
    fAppliedIndex: Integer;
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
    // The owner retains compressed bodies only. One worker owns the compositor.
    fPendingCount, fPendingBytes: Integer;
    // Ordered mandatory feedback (fragment credits, composition and presentation).
    fFeedback: array[0..127] of TLdMessage;
    fFeedbackCount: Integer;
    fState: TLdViewerState;
    fPermissions: TLdPermissions;
    fLayoutGeneration, fLastSeq, fLastWireSeq, fEpoch, fLastSeen, fAssemblyAt: QWord;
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
    function SendDirect(Kind: TLdMessageKind; const Data: RawByteString): TLdStatus;
    function Send(Kind: TLdMessageKind; const Data: RawByteString): TLdStatus;
    function SendFeedback(Kind: TLdMessageKind; const Data: RawByteString): TLdStatus;
    function FlushFeedback: TLdStatus;
    procedure ResetVideo;
    function Handle(const Msg: TLdMessage): Boolean;
    function PendingVideoCount: Integer;
    function ApplyVideo(const Msg: TLdMessage): Boolean;
    function FinishVideo: Boolean;
    function ReportPresentation: Boolean;
    procedure PresentCursor;
    procedure SetHideControlCursor(Value: Boolean);
  public
    /// Owner-thread snapshot; cumulative until ResetMetrics.
    function Metrics: TLdViewerMetrics;
    /// Current connection only. Reconnect starts a new network sample series.
    function NetworkMetrics: TLdNetworkMetrics;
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
    /// Optional delivery subscription in IndependentDisplays mode. An empty
    // list stops new video updates; subscriptions reset with desktop epochs.
    function SubscribeDisplays(const IDs: array of QWord): TLdStatus;
    function SubscribeAllDisplays: TLdStatus;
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
    /// Complete bodies decoding or queued for decoding, excluding partial assembly.
    property PendingVideoFrames: Integer read PendingVideoCount;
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
  lazdesk.clipboard;

const
  /// Hard upper bounds shared with the server's admission/heartbeat policy.
  PeerTimeout = 20000;
  AuthTimeout = 10000;
  AssemblyTimeout = 15000;
  MaxMessagesPerStep = 16;

type
  TLdDecodeJob = record
    Generation, LastSeq: QWord;
    Width, Height: Integer;
    Layout: TLdDisplayLayout;
    Msg: TLdMessage;
  end;
  TLdDecodeResult = record
    Kind: TLdMessageKind;
    Valid, Success: Boolean;
    Frame: TLdFrame;
    Areas: TLdRects;
    Seq, Base, DecodeMs, ComposeMs, VideoMs: QWord;
    Bytes: Integer;
  end;
  TLdDecodeResults = array of TLdDecodeResult;
  // Bounded FIFO of compressed jobs; the worker drains it independently of Step.
  // Completion metadata is FIFO; at most one completed pixel snapshot is retained.
  TLdDecodeThread = class(TThread)
  private
    Lock: TRTLCriticalSection;
    Wake: TEvent;
    Generation: QWord;
    StartedWorker: Boolean;
    Jobs: array[0..LDMaxFramesInFlight-1] of TLdDecodeJob;
    JobCount: Integer;
    Completed: TLdDecodeResults;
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
    function Collect(out Value: TLdDecodeResults): Boolean;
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
var I: Integer;
begin
  EnterCriticalSection(Lock);
  try
    Inc(Generation);
    for I := 0 to JobCount-1 do Jobs[I] := Default(TLdDecodeJob);
    JobCount := 0;
    Completed := nil;
    Wake.SetEvent;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

procedure TLdDecodeThread.Submit(const Job: TLdDecodeJob);
begin
  EnterCriticalSection(Lock);
  try
    if JobCount >= Length(Jobs) then
      raise ELazDesk.Create('Decode queue overflow');
    Jobs[JobCount] := Job;
    Jobs[JobCount].Generation := Generation;
    Inc(JobCount);
    Wake.SetEvent;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

function TLdDecodeThread.Collect(out Value: TLdDecodeResults): Boolean;
begin
  EnterCriticalSection(Lock);
  try
    Value := Completed;
    Completed := nil;
    Result := Length(Value) <> 0;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

procedure TLdDecodeThread.Execute;
var
  J: TLdDecodeJob;
  R: TLdDecodeResult;
  Active, T, WorkerGeneration, LastApplied: QWord;
  I, N: Integer;
begin
  Active := High(QWord);
  LastApplied := 0;
  while not Terminated do
  begin
    J := Default(TLdDecodeJob);
    EnterCriticalSection(Lock);
    try
      WorkerGeneration := Generation;
      if JobCount > 0 then
      begin
        J := Jobs[0];
        Dec(JobCount);
        for I := 0 to JobCount-1 do Jobs[I] := Jobs[I+1];
        Jobs[JobCount] := Default(TLdDecodeJob);
      end;
    finally
      LeaveCriticalSection(Lock);
    end;
    // Cancellation must also release the old canonical pixels when
    // the connection remains idle and no new job will arrive.
    if Active <> WorkerGeneration then
    begin
      Compositor := nil;
      Decoder.Reset;
      Active := WorkerGeneration;
      LastApplied := 0;
    end;
    if J.Msg.Data = '' then
    begin
      Wake.WaitFor(High(Cardinal));
      Continue;
    end;
    try
      J.LastSeq := LastApplied;
      T := GetTickCount64;
      if Compositor = nil then Compositor := CreatePooledCompositor;
      R.Valid := Decode(J,R);
      R.VideoMs := GetTickCount64 - T;
      if R.Valid and R.Success then LastApplied := R.Seq
      else
      begin
        LastApplied := 0;
        Compositor := nil;
        Decoder.Reset;
      end;
    except
      R := Default(TLdDecodeResult);
      Compositor := nil;
      LastApplied := 0;
    end;
    R.Bytes := Length(J.Msg.Data);
    EnterCriticalSection(Lock);
    try
      if Generation = J.Generation then
      begin
        N := Length(Completed);
        // ACK metadata survives coalescing. A skipped patch is already
        // applied to the canonical surface; only presentation is skipped.
        if N > 0 then
        begin
          Completed[N-1].Frame := Default(TLdFrame);
          Completed[N-1].Areas := nil;
        end;
        SetLength(Completed,N+1);
        Completed[N] := R;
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
  I,J: Integer;
  A, Hit: TLdRect;
  TotalArea: Int64;
  Found: Boolean;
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
  else if Msg.Kind in [mkFrameSet,mkDisplayFrame] then
  begin
    if not UnpackDelta(Msg.Data,U,True) or (U.Sequence <= Job.LastSeq) then Exit;
    Seq := U.Sequence;
    TotalArea := 0;
    SetLength(Areas,Length(U.Patches));
    // Full sets must exactly partition the surface. Display updates may
    // cover a subset, but every patch must match one authorized output.
    for I := 0 to High(U.Patches) do
    begin
      A := U.Patches[I].Area;
      if not ValidRect(A,Job.Width,Job.Height) or
        (U.Patches[I].Encoded.Codec <> lcJpeg) or
        not U.Patches[I].Encoded.KeyFrame then Exit;
      for J := 0 to I-1 do
        if IntersectArea(A,Areas[J],Hit) then Exit;
      if Msg.Kind = mkDisplayFrame then
      begin
        Found := False;
        for J := 0 to High(Job.Layout.Items) do
          if DisplayArea(Job.Layout,J,Hit) and (A.X=Hit.X) and (A.Y=Hit.Y) and
             (A.W=Hit.W) and (A.H=Hit.H) then
          begin
            Found := True;
            Break;
          end;
        if not Found then Exit;
      end;
      Areas[I] := A;
      Inc(TotalArea,Int64(A.W)*A.H);
    end;
    if (Msg.Kind = mkFrameSet) and (TotalArea <> Int64(Job.Width)*Job.Height) then Exit;
    if Msg.Kind = mkDisplayFrame then Base := Job.LastSeq;
    U.BaseSequence := Base;
    StageAt := GetTickCount64;
    S := lsOk;
    if Base = 0 then
    begin
      F := NewFrame(Job.Width,Job.Height,pfBGR24,0,U.TimeMs);
      S := Compositor.Reset(F);
      F := Default(TLdFrame);
    end;
    if S = lsOk then S := ApplyEncodedDelta(U,Decoder,Compositor);
    Output.DecodeMs := GetTickCount64-StageAt;
    if Msg.Kind = mkFrameSet then Areas := nil;
  end
  else if Msg.Kind in [mkDelta,mkMoveDelta] then
  begin
    if Msg.Kind = mkDelta then Found := UnpackDelta(Msg.Data,U)
    else Found := UnpackMoveDelta(Msg.Data,U);
    if not Found or (U.Sequence <= Job.LastSeq) then Exit;
    Seq := U.Sequence;
    Base := U.BaseSequence;
    SetLength(Areas, Length(U.Patches)+Length(U.Moves));
    for I := 0 to High(U.Moves) do
      Areas[Length(U.Patches)+I] := U.Moves[I].Area;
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
    if Length(Areas) > LDMaxPatches then Areas := nil; // present the whole surface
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
  Supports(Sink,ILdPresentationFeedback,fPresentation);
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

function TLdViewer.SendDirect(Kind: TLdMessageKind; const Data: RawByteString): TLdStatus;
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
    if Result = lsOk then
    begin
      Inc(fMetrics.SentBytes, Length(Wire));
      fNetwork.Sent(Length(Wire));
    end;
  finally
    ObserveTiming(fMetrics.SendTime, GetTickCount64 - MetricStarted);
  end;
end;

function TLdViewer.FlushFeedback: TLdStatus;
var
  I,N: Integer;
begin
  for N := 1 to 32 do
  begin
    if fFeedbackCount=0 then Exit(lsOk);
    Result := SendDirect(fFeedback[0].Kind,fFeedback[0].Data);
    if Result in [lsAgain,lsFull] then
    begin
      Inc(fMetrics.FeedbackRetries);
      Exit(lsAgain);
    end;
    if Result<>lsOk then Exit;
    Dec(fFeedbackCount);
    for I := 0 to fFeedbackCount-1 do fFeedback[I] := fFeedback[I+1];
    fFeedback[fFeedbackCount] := Default(TLdMessage);
  end;
  if fFeedbackCount=0 then Result := lsOk else Result := lsAgain;
end;

function TLdViewer.SendFeedback(Kind: TLdMessageKind; const Data: RawByteString): TLdStatus;
begin
  if fFeedbackCount=0 then
  begin
    Result := SendDirect(Kind,Data);
    if not (Result in [lsAgain,lsFull]) then Exit;
    Inc(fMetrics.FeedbackRetries);
  end;
  if fFeedbackCount>=Length(fFeedback) then Exit(lsFull);
  fFeedback[fFeedbackCount].Kind := Kind;
  fFeedback[fFeedbackCount].Data := Data;
  Inc(fFeedbackCount);
  Result := lsOk;
end;

function TLdViewer.Send(Kind: TLdMessageKind; const Data: RawByteString): TLdStatus;
begin
  // Input and consent messages may not overtake presentation acknowledgements.
  Result := FlushFeedback;
  if Result=lsOk then Result := SendDirect(Kind,Data);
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
  fNetwork.Reset(fLastSeen);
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

function TLdViewer.SubscribeDisplays(const IDs: array of QWord): TLdStatus;
var
  I,J: Integer;
  A: TLdRect;
  Body: RawByteString;
begin
  CheckOwnerOperation;
  if (fState <> vsConnected) or (fStream <> lvsLive) or not fStreamInfo.IndependentDisplays then
    Exit(lsUnsupported);
  if Length(IDs) > LDMaxDisplays then Exit(lsInvalid);
  Body := PackAck(fEpoch) + AnsiChar(Length(IDs));
  for I := 0 to High(IDs) do
  begin
    if not DisplayBounds(IDs[I],A) then Exit(lsInvalid);
    for J := 0 to I-1 do if IDs[I]=IDs[J] then Exit(lsInvalid);
    Body := Body+PackAck(IDs[I]);
  end;
  Result := Send(mkDisplaySubscription,Body);
end;

function TLdViewer.SubscribeAllDisplays: TLdStatus;
begin
  CheckOwnerOperation;
  if (fState <> vsConnected) or (fStream <> lvsLive) or not fStreamInfo.IndependentDisplays then
    Exit(lsUnsupported);
  Result := Send(mkDisplaySubscription,PackAck(fEpoch)+#255);
end;

procedure TLdViewer.ResetVideo;
var I: Integer;
begin
  for I := 0 to fFeedbackCount-1 do fFeedback[I] := Default(TLdMessage);
  fFeedbackCount := 0;
  fAssembly := Default(TLdVideoAssembly);
  fAssemblyAt := 0;
  fPendingCount := 0;
  fPendingBytes := 0;
  fLastSeq := 0;
  fLastPublished := 0;
  fLastReported := 0;
  fAppliedIndex := 0;
  FillChar(fAppliedHistory,SizeOf(fAppliedHistory),0);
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
  fProbe.Cancel;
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

function TLdViewer.PendingVideoCount: Integer;
begin
  Result := fPendingCount;
end;

function TLdViewer.ApplyVideo(const Msg: TLdMessage): Boolean;
var
  J: TLdDecodeJob;
begin
  Result := False;
  if (fStream <> lvsLive) or (fPendingCount >= LDMaxFramesInFlight) or
    (Length(Msg.Data) > LDMaxVideoBody-fPendingBytes) then Exit;
  if fWorker = nil then
  begin
    fWorker := TLdDecodeThread.Create(fDecoder);
    fDecoder := nil;
  end;
  J := Default(TLdDecodeJob);
  J.Msg := Msg;
  J.Width := fLayout.Width;
  J.Height := fLayout.Height;
  J.Layout := fLayout;
  TLdDecodeThread(fWorker).Submit(J);
  Inc(fPendingCount);
  Inc(fPendingBytes, Length(Msg.Data));
  fDecodePending := True;
  Inc(fMetrics.DecodeJobs);
  Result := True;
end;

function TLdViewer.FinishVideo: Boolean;
var
  Batch: TLdDecodeResults;
  R: TLdDecodeResult;
  T: QWord;
  I: Integer;
begin
  if not fDecodePending or not TLdDecodeThread(fWorker).Collect(Batch) then Exit(True);
  for I := 0 to High(Batch) do
  begin
    R := Batch[I];
    Dec(fPendingCount);
    Dec(fPendingBytes,R.Bytes);
    if not R.Valid then Exit(False);
    ObserveTiming(fMetrics.VideoTime,R.VideoMs);
    if R.Kind in [mkFrame,mkFrameSet] then
    begin
      ObserveTiming(fMetrics.DecodeTime,R.DecodeMs);
      ObserveTiming(fMetrics.CompositionTime,R.ComposeMs);
    end
    else ObserveTiming(fMetrics.DeltaTime,R.DecodeMs);
    if R.Success then
    begin
      // ACK composition, not the potentially expensive GUI sink.
      if SendFeedback(mkFrameAck,PackAck(R.Seq)) <> lsOk then Exit(False);
      Inc(fMetrics.AckedFrames);
      Inc(fMetrics.AppliedFrames);
      fAppliedHistory[fAppliedIndex] := R.Seq;
      fAppliedAt[fAppliedIndex] := GetTickCount64;
      fAppliedIndex := (fAppliedIndex+1) mod Length(fAppliedHistory);
      case R.Kind of
        mkFrame: Inc(fMetrics.FullFrames);
        mkFrameSet: begin Inc(fMetrics.FullFrames); Inc(fMetrics.ParallelFullFrames); end;
        mkDisplayFrame: Inc(fMetrics.DisplayFrames);
        mkDelta: Inc(fMetrics.DeltaFrames);
        mkMoveDelta: begin Inc(fMetrics.DeltaFrames); Inc(fMetrics.MoveFrames); end;
      end;
      if I < High(Batch) then Inc(fMetrics.CoalescedFrames);
    end
    else
    begin
      if SendFeedback(mkFrameNack,PackAck(R.Seq)) <> lsOk then Exit(False);
      Inc(fMetrics.NackedFrames);
      fLastSeq := 0;
      fLastPublished := 0;
      fLastReported := 0;
      fAppliedIndex := 0;
      FillChar(fAppliedHistory,SizeOf(fAppliedHistory),0);
      ClearFrameSink(fSink);
    end;
  end;
  fDecodePending := fPendingCount > 0;
  if not R.Success then
  begin
    ClearFrameSink(fSink);
    Exit(True);
  end;
  // A skipped intermediate delta makes its dirty rectangles insufficient
  // for the presentation sink. Publish the entire newest composited surface.
  if R.Base <> fLastPublished then
  begin
    R.Base := 0;
    R.Areas := nil;
  end;
  T := GetTickCount64;
  if DeliverFrame(fSink,R.Frame,R.Base,R.Areas) <> lsOk then Exit(False);
  ObserveTiming(fMetrics.PresentTime,GetTickCount64-T);
  fLastPublished := R.Seq;
  Inc(fMetrics.SubmittedFrames);
  if fPresentation = nil then
  begin
    if SendFeedback(mkFramePresented,PackAck(R.Seq)) <> lsOk then Exit(False);
    Inc(fMetrics.PresentedFrames);
    ObserveTiming(fMetrics.PresentationLagTime,GetTickCount64-fAppliedAt[(fAppliedIndex+LDPresentationHistory-1) mod LDPresentationHistory]);
    if (fLastSeq = 0) and fCursor.Visible then PresentCursor;
    fLastSeq := R.Seq;
    fLastReported := R.Seq;
  end;
  Result := True;
end;

function TLdViewer.ReportPresentation: Boolean;
var
  Seq: QWord;
  Found: Boolean;
  I: Integer;
begin
  Result := True;
  if fPresentation=nil then Exit;
  Seq := fPresentation.PresentedSequence;
  if Seq=0 then
  begin
    fLastSeq := 0;
    Exit;
  end;
  if Seq=fLastSeq then Exit;
  Found := False;
  for I := Low(fAppliedHistory) to High(fAppliedHistory) do
    if fAppliedHistory[I]=Seq then begin Found := True; Break; end;
  // A blocked GUI can outlive the bounded acknowledgement history. Do
  // not grant input against such an old snapshot; wait for its next image.
  if not Found or (Seq<fLastReported) then
  begin
    fLastSeq := 0;
    Exit;
  end;
  if Seq>fLastReported then
  begin
    if SendFeedback(mkFramePresented,PackAck(Seq))<>lsOk then Exit(False);
    Inc(fMetrics.PresentedFrames);
    ObserveTiming(fMetrics.PresentationLagTime,GetTickCount64-fAppliedAt[I]);
    fLastReported := Seq;
  end;
  fLastSeq := Seq;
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
  Seq, ReceivedAt, RttMs: QWord;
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
        if (fEpoch = 0) or (Length(Msg.Data) <> 22) or
          (Ord(Msg.Data[1]) > Ord(High(TLdStreamState))) or
          (fStreamInfo.Available and (Ord(fStream) <> Ord(Msg.Data[1]))) or
          not UnpackStreamInfo(Copy(Msg.Data,2,21), fStreamInfo) then Exit;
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
    mkPing, mkPong:
      begin
        if not UnpackProbe(Msg.Data, Seq) then Exit;
        if Msg.Kind = mkPing then
        begin
          S := Send(mkPong, Msg.Data);
          if not (S in [lsOk, lsAgain, lsFull]) then Exit;
        end
        else
        begin
          ReceivedAt := GetTickCount64;
          if fProbe.Accept(Seq, ReceivedAt, RttMs) then
            fNetwork.Reply(ReceivedAt, RttMs);
        end;
      end;
    mkVideoFragment:
      begin
        if (fStream <> lvsLive) or (fEpoch = 0) or not ValidDisplayLayout(fLayout) or
          not VideoFragmentSequence(Msg.Data,Seq) or (Seq <= fLastWireSeq) then Exit;
        if fAssembly.Data = '' then
        begin
          // Enforce limits before ReceiveVideoFragment allocates the body.
          if (PendingVideoCount >= fStreamInfo.MaxFramesInFlight) or
             (Get32(Msg.Data,10) > Cardinal(LDMaxVideoBody-fPendingBytes)) then Exit;
          fAssemblyAt := GetTickCount64;
        end;
        S := ReceiveVideoFragment(fAssembly,Msg.Data,Complete,Progress);
        if S in [lsAgain, lsOk] then
        begin
          Inc(fMetrics.FragmentsReceived);
          fNetwork.VideoReceived(Length(Msg.Data) - LDVideoFragmentHeader);
          if S = lsOk then fNetwork.Frame;
        end;
        if not (S in [lsAgain,lsOk]) or (SendFeedback(mkVideoProgress,Progress) <> lsOk) then Exit;
        if S = lsOk then
        begin
          ObserveTiming(fMetrics.AssemblyTime, GetTickCount64 - fAssemblyAt);
          fAssemblyAt := 0;
          fLastWireSeq := Seq;
          if ((Complete.Kind = mkDisplayFrame) and not fStreamInfo.IndependentDisplays) or
            ((Complete.Kind = mkFrameSet) and not fStreamInfo.ParallelFullFrames) then Exit;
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
  NowMs, ID: QWord;
begin
  CheckOwnerOperation;
  if fState = vsDisconnected then Exit(lsClosed);
  MetricStarted := GetTickCount64;
  fNetwork.Tick(MetricStarted);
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
        Result := FlushFeedback;
        if not (Result in [lsOk,lsAgain]) then raise ELazDesk.Create('Feedback transport closed');
        for I := 1 to MaxMessagesPerStep do
        begin
          if fFeedbackCount >= Length(fFeedback)-2*LDMaxFramesInFlight then Break;
          Result := fTransport.Receive(Wire);
          if Result = lsOk then
          begin
            Inc(fMetrics.ReceivedBytes, Length(Wire));
            fNetwork.Received(Length(Wire));
          end;
          if Result = lsAgain then Break;
          if (Result <> lsOk) or (Length(Wire) > LDVideoChunk + LDVideoFragmentHeader + 8) or
            not fProtocol.Unpack(Wire,Msg) or not Handle(Msg) then
            raise ELazDesk.Create('Invalid or closed session');
          fLastSeen := NowMs;
        end;
        if not FinishVideo or not ReportPresentation then
          raise ELazDesk.Create('Video decoding, presentation or ACK failed');
        Result := FlushFeedback;
        if not (Result in [lsOk,lsAgain]) then raise ELazDesk.Create('Feedback transport closed');
        NowMs := GetTickCount64;
        if fProbe.Expire(NowMs) then fNetwork.Timeout;
        if (fState = vsConnected) and fProbe.Due(NowMs, ID) then
        begin
          Result := Send(mkPing, PackAck(ID));
          if Result = lsOk then
          begin
            fProbe.Sent(NowMs);
            fNetwork.PingSent;
          end
          else if not (Result in [lsAgain, lsFull]) then
            raise ELazDesk.Create('Ping failed');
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

function TLdViewer.NetworkMetrics: TLdNetworkMetrics;
begin
  CheckOwnerOperation;
  Result := fNetwork.Snapshot(GetTickCount64, Ord(fProbe.Pending), fState <> vsDisconnected);
end;

procedure TLdViewer.ResetMetrics;
begin
  CheckOwnerOperation;
  fMetrics := Default(TLdViewerMetrics);
  fNetwork.Reset(GetTickCount64);
  fProbe.Cancel;
  fHasStep := False;
end;

function TLdViewer.AcceleratedRegionDecode: Boolean;
begin
  CheckOwnerOperation;
  Result := fAccelerated;
end;

end.

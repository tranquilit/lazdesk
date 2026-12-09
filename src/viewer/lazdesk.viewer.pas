unit lazdesk.viewer;

{$mode objfpc}{$H+}{$B-}

interface

uses
  SysUtils,
  lazdesk.core,
  lazdesk.render,
  lazdesk.transport,
  lazdesk.protocol,
  lazdesk.codec,
  lazdesk.compositor,
  lazdesk.video.fragments,
  lazdesk.input;

type
  /// Viewer state, distinct from permission to inject input.
  TLdViewerState = (vsDisconnected, vsAuthenticating, vsConnected);

  /// Portable owner-thread viewer. Its ACK is issued only after the sink
  // accepts the decoded image; input refers to that displayed sequence.
  TLdViewer = class
  private
    fSink: ILdFrameSink;
    fConnection: ILdConnection;
    fTransport: ILdTransport;
    fProtocol: ILdProtocol;
    fDecoder: ILdDecoder;
    fCompositor: ILdCompositor;
    fAssembly: TLdVideoAssembly;
    fState: TLdViewerState;
    fPermissions: TLdPermissions;
    fLastSeq, fLastWireSeq, fEpoch, fLastSeen, fLastPing, fAssemblyAt: QWord;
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
  public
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

constructor TLdViewer.Create(const Sink: ILdFrameSink);
var
  Clearable: ILdFrameClearSink;
begin
  inherited Create;
  if (Sink = nil) or not Supports(Sink, ILdFrameClearSink, Clearable) then
    raise ELazDesk.Create('Viewer requires a clearable sink');
  fSink := Sink;
  fProtocol := CreateProtocol;
  fDecoder := CreateJpegDecoder;
  fCompositor := CreateCompositor;
end;

destructor TLdViewer.Destroy;
begin
  DisconnectInternal;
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
  Wire: RawByteString;
begin
  if (fTransport = nil) or not fTransport.Connected then
    Exit(lsClosed);
  Wire := fProtocol.Pack(Kind, Data);
  if (Wire = '') or (Length(Wire) > fTransport.MaxMessage) then
    Exit(lsInvalid);
  Result := fTransport.Send(Wire);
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
  fLayout := Default(TLdDisplayLayout);
  fCompositor := CreateCompositor;
  if fDecoder <> nil then
    fDecoder.Reset;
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
  E: TLdEncoded;
  U: TLdEncodedUpdate;
  F: TLdFrame;
  Areas: TLdRects;
  I: Integer;
  Seq, Base: QWord;
  S: TLdStatus;
begin
  Result := False;
  Base := 0;
  if Msg.Kind = mkFrame then
  begin
    if not UnpackEncoded(Msg.Data, E) or (E.Codec <> lcJpeg) or not E.KeyFrame then Exit;
    Seq := E.Info.Sequence;
    if Seq <= fLastWireSeq then Exit;
    if (fLayout.Width <> E.Info.Width) or (fLayout.Height <> E.Info.Height) then Exit;
    S := fDecoder.Decode(E,F);
    if S = lsOk then S := fCompositor.Reset(F);
  end
  else if Msg.Kind = mkDelta then
  begin
    if not UnpackDelta(Msg.Data,U) or (U.Sequence <= fLastWireSeq) then Exit;
    Seq := U.Sequence;
    Base := U.BaseSequence;
    SetLength(Areas, Length(U.Patches));
    for I := 0 to High(U.Patches) do
    begin
      if (U.Patches[I].Encoded.Codec <> lcJpeg) or not U.Patches[I].Encoded.KeyFrame then Exit;
      Areas[I] := U.Patches[I].Area;
    end;
    S := ApplyEncodedDelta(U,fDecoder,fCompositor);
  end
  else Exit;
  fLastWireSeq := Seq;
  if (S = lsOk) and fCompositor.Snapshot(F) then
  begin
    if (F.Info.Sequence <> Seq) or (F.Info.Width <> fLayout.Width) or (F.Info.Height <> fLayout.Height) then Exit;
    S := DeliverFrame(fSink,F,Base,Areas);
    if S = lsOk then
    begin
      // ACK after presentation acceptance, never after decode alone.
      if Send(mkFrameAck,PackAck(Seq)) <> lsOk then Exit;
      fLastSeq := Seq;
      Exit(True);
    end;
  end;
  fLastSeq := 0;
  fCompositor := CreateCompositor;
  ClearFrameSink(fSink);
  Result := Send(mkFrameNack,PackAck(Seq)) = lsOk;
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
    mkDisplayLayout:
      begin
        if (fEpoch = 0) or (fAssembly.Data <> '') or ValidDisplayLayout(fLayout) or
           not UnpackDisplayLayout(Msg.Data, fLayout) then Exit;
        if (fLayout.Bounds.X <> 0) or (fLayout.Bounds.Y <> 0) or
           (fLayout.Bounds.W <> fLayout.Width) or
           (fLayout.Bounds.H <> fLayout.Height) then Exit;
      end;
    mkControlState:
      begin
        if (Length(Msg.Data) <> 1) or not (Msg.Data[1] in [#0,#1,#2]) then Exit;
        fControl := Msg.Data[1] = #1;
        fControlPending := Msg.Data[1] = #2;
      end;
    mkHeartbeat: if Msg.Data <> '' then Exit;
    mkVideoFragment:
      begin
        if (fEpoch = 0) or not ValidDisplayLayout(fLayout) or
          not VideoFragmentSequence(Msg.Data,Seq) or (Seq <= fLastWireSeq) then Exit;
        if fAssembly.Data = '' then fAssemblyAt := GetTickCount64;
        S := ReceiveVideoFragment(fAssembly,Msg.Data,Complete,Progress);
        if not (S in [lsAgain,lsOk]) or (Send(mkVideoProgress,Progress) <> lsOk) then Exit;
        if S = lsOk then
        begin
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
  I: Integer;
  Wire: RawByteString;
  Msg: TLdMessage;
  NowMs: QWord;
begin
  CheckOwnerOperation;
  if fState = vsDisconnected then Exit(lsClosed);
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
        if Result = lsAgain then Break;
        if (Result <> lsOk) or (Length(Wire) > LDVideoChunk + LDVideoFragmentHeader + 8) or
          not fProtocol.Unpack(Wire,Msg) or not Handle(Msg) then
          raise ELazDesk.Create('Invalid or closed session');
        fLastSeen := NowMs;
      end;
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
end;

function TLdViewer.RequestControl(Enable: Boolean): TLdStatus;
begin
  CheckOwnerOperation;
  if fState <> vsConnected then Exit(lsClosed);
  if Enable and (fLastSeq = 0) then Exit(lsAgain);
  if not Enable then begin fControl := False; fControlPending := False; end;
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

end.

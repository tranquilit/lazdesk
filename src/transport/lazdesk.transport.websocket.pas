unit lazdesk.transport.websocket;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  lazdesk.transport;

/// TLS is default and verified. Cleartext requires explicit UseTLS=False.
// Binding and connecting use the same address policy in both modes.
function ConnectWebSocket(const Host, Port, CAFile: string; UseTLS: Boolean = True;
  const Budget: ILdQueueBudget = nil): ILdTransport;
/// Create a LazDesk WebSocket listener using the configured bind and security settings.
function ListenWebSocket(const Bind, Port, CertFile, KeyFile: string;
  const KeyPassword: RawByteString = ''; MaxClients: Integer = 4; UseTLS: Boolean =
  True; const Budget: ILdQueueBudget = nil): ILdListener;

implementation

uses
  SysUtils,
  lazdesk.core,
  mormot.core.base,
  mormot.net.sock,
  mormot.net.http,
  mormot.net.client,
  mormot.net.server,
  mormot.net.ws.core,
  mormot.net.ws.server,
  mormot.net.ws.client,
  kvm_tls_policy,
  kvm_transport;

const
  SubProtocol = 'lazdesk-16';
  Route = 'lazdesk';
  Path = '/lazdesk';

type
  TLdWsClient = class(TInterfacedObject, ILdTransport, ILdTransportDiagnostics, ILdTransportAbort)
  private
    FSocket: THttpClientWebSockets;
    FInbox: ILdMailbox;
    FUseTLS: Boolean;
    procedure Incoming(Sender: TWebSocketProcess; const Frame: TWebSocketFrame);
    procedure Closed(Sender: TObject);
  public
    constructor Create(const Host, Port, CAFile: string; UseTLS: Boolean; const Budget: ILdQueueBudget);
    destructor Destroy; override;
    function Send(const Data: RawByteString): TLdStatus;
    function Receive(out Data: RawByteString): TLdStatus;
    function Connected: Boolean;
    function DisconnectReason: string;
    function Security: TLdChannelSecurity;
    function MaxMessage: Integer;
    procedure Abort;
    procedure Close;
  end;

  TLdWsPeer = class(TInterfacedObject, ILdTransport, ILdTransportDiagnostics, ILdTransportAbort)
  private
    FServer: TKvmWebSocketServer;
    FId: THttpServerConnectionID;
    FInbox: ILdMailbox;
    FUseTLS: Boolean;
  public
    constructor Create(Server: TKvmWebSocketServer; Id: THttpServerConnectionID; UseTLS: Boolean; const Budget: ILdQueueBudget);
    destructor Destroy; override;
    function Send(const Data: RawByteString): TLdStatus;
    function Receive(out Data: RawByteString): TLdStatus;
    function Connected: Boolean;
    function DisconnectReason: string;
    function Security: TLdChannelSecurity;
    function MaxMessage: Integer;
    procedure Abort;
    procedure Close;
    procedure RemoteClosed(const Reason: string = 'WebSocket peer closed');
    procedure Detach;
  end;

  TLdWsEntry = record
    Obj: TLdWsPeer;
    Keep: ILdTransport;
    Accepted: Boolean;
  end;

  TLdWsListener = class(TInterfacedObject, ILdListener)
  private
    FServer: TKvmWebSocketServer;
    FGuard: TRTLCriticalSection;
    FEntries: array of TLdWsEntry;
    FClosed, FUseTLS: Boolean;
    FBudget: ILdQueueBudget;
    function Upgrade(Protocol: TWebSocketProtocol): Integer;
    procedure RemoteClosed(Protocol: TWebSocketProtocol);
    procedure Incoming(Sender: TWebSocketProcess; const Frame: TWebSocketFrame);
  public
    constructor Create(const Bind, Port, CertFile, KeyFile: string;
      const KeyPassword: RawByteString; MaxClients: Integer; UseTLS: Boolean; const Budget: ILdQueueBudget);
    destructor Destroy; override;
    function Accept(out Peer: ILdTransport): TLdStatus;
    procedure Close;
  end;

constructor TLdWsClient.Create(const Host, Port, CAFile: string; UseTLS: Boolean; const Budget: ILdQueueBudget);
var
  Proto: TWebSocketProtocolChat;
  Uri: TUri;
  Options: THttpRequestExtendedOptions;
  ErrorMessage: RawUtf8;
  P: Integer;
begin
  inherited Create;
  // Video is ACK-limited; leave room for cursor and control bursts.
  FInbox := CreateMailbox(64, 32 * 1024 * 1024, Budget);
  FUseTLS := UseTLS;
  if not TryStrToInt(Port, P) or (P < 1) or (P > 65535) then
    raise ELazDesk.Create('Invalid port');
  Options.InitDefault;
  // Keep the previous direct-connection policy and timeout.
  Options.Proxy := 'none';
  Options.CreateTimeoutMS := 10000;
  if UseTLS then
    PrepareClientTls(CAFile, Options.TLS);
  if not Uri.FromScheme(WS_SCHEME[UseTLS], RawUtf8(Host),
    RawUtf8(IntToStr(P)), RawUtf8(Path)) then
    raise ELazDesk.Create('Invalid WebSocket host');

  // The host owns global WebSocket limits. LazDesk validates each message.
  Proto := TWebSocketProtocolChat.Create(SubProtocol, Route, @Incoming);
  // The factory takes ownership of Proto, also on connection failure.
  FSocket := THttpClientWebSockets.WebSocketsConnect(Uri, Options, Proto,
    nil, '', '', @ErrorMessage);
  if FSocket = nil then
  begin
    if ErrorMessage = '' then
      ErrorMessage := 'No details returned by mORMot2';
    raise ELazDesk.CreateFmt('WebSocket connection to %s failed: %s',
      [string(Uri.URI), string(ErrorMessage)]);
  end;
  FSocket.OnWebSocketsClosed := @Closed;
  FSocket.WebSockets.Settings^.ClientAutoUpgrade := False;
  FSocket.WebSockets.Settings^.NotifyAllFrames := True;
  FSocket.WebSockets.Settings^.LoopDelay := 20;
end;

destructor TLdWsClient.Destroy;
begin
  Close;
  FInbox := nil;
  inherited Destroy;
end;

procedure ReceiveFrame(const Inbox: ILdMailbox; const Frame: TWebSocketFrame);
var
  S: TLdStatus;
  Reason: string;
begin
  case Frame.opcode of
    focBinary:
      begin
        S := Inbox.Push(Frame.payload);
        if S <> lsOk then
          Inbox.CloseWithReason('WebSocket receive queue: ' + StatusText(S));
      end;
    focText:
      Inbox.CloseWithReason('Unexpected WebSocket text frame');
    focConnectionClose:
      begin
        Reason := 'Remote WebSocket close';
        if Length(Frame.payload) >= 2 then
          Reason := Reason + ' (code ' + IntToStr(
            Ord(Frame.payload[1]) * 256 + Ord(Frame.payload[2])) + ')';
        Inbox.CloseWithReason(Reason);
      end;
  end;
end;

procedure TLdWsClient.Incoming(Sender: TWebSocketProcess;
  const Frame: TWebSocketFrame);
begin
  ReceiveFrame(FInbox, Frame);
end;

procedure TLdWsClient.Closed(Sender: TObject);
begin
  FInbox.CloseWithReason('mORMot2 WebSocket receive loop ended');
end;

function TLdWsClient.DisconnectReason: string;
begin
  Result := FInbox.DisconnectReason;
  if (Result = '') and (FSocket <> nil) and (FSocket.WebSockets <> nil) and
     (FSocket.WebSockets.State <> wpsRun) then
    Result := 'mORMot2 WebSocket process stopped';
end;

function TLdWsClient.Connected: Boolean;
begin
  Result := FInbox.Open and (FSocket <> nil) and (FSocket.WebSockets <> nil) and
    (FSocket.WebSockets.State = wpsRun);
end;

function TLdWsClient.Send(const Data: RawByteString): TLdStatus;
var
  Frame: TWebSocketFrame;
begin
  if (Data = '') or (Length(Data) > LDMaxPayload) then
    Exit(lsInvalid);
  if not Connected then
    Exit(lsClosed);
  Frame.opcode := focBinary;
  Frame.content := [];
  Frame.tix := 0;
  Frame.payload := Data;
  UniqueString(Frame.payload);
  try
    if FSocket.WebSockets.SendFrame(Frame) then
      Exit(lsOk);
  except
  end;
  FInbox.CloseWithReason('WebSocket send failed');
  Result := lsClosed;
end;

function TLdWsClient.Receive(out Data: RawByteString): TLdStatus;
begin
  Result := FInbox.Pop(Data);
end;

function TLdWsClient.Security: TLdChannelSecurity;
begin
  if FUseTLS then
    Result := csTLS
  else
    Result := csUnprotected;
end;

function TLdWsClient.MaxMessage: Integer;
begin
  Result := LDMaxPayload;
end;

procedure TLdWsClient.Abort;
begin
  if FInbox <> nil then FInbox.Close;
end;

procedure TLdWsClient.Close;
begin
  if FInbox <> nil then
    FInbox.Close;
  FreeAndNil(FSocket);
end;

constructor TLdWsPeer.Create(Server: TKvmWebSocketServer; Id: THttpServerConnectionID;
  UseTLS: Boolean; const Budget: ILdQueueBudget);
begin
  inherited Create;
  FServer := Server;
  FId := Id;
  FUseTLS := UseTLS;
  // A capture/encode step may take longer than a burst of input events.
  // Keep reliable ordered input; never drop a key-up to recover space.
  FInbox := CreateMailbox(512, 16 * 1024 * 1024, Budget);
end;

destructor TLdWsPeer.Destroy;
begin
  if FInbox <> nil then
    FInbox.Close;
  inherited Destroy;
end;

function TLdWsPeer.Send(const Data: RawByteString): TLdStatus;
var
  Frames: TWebSocketFrameDynArray;
begin
  if (Data = '') or (Length(Data) > LDMaxPayload) then
    Exit(lsInvalid);
  if not Connected or (FServer = nil) then
    Exit(lsClosed);
  SetLength(Frames, 1);
  Frames[0].opcode := focBinary;
  Frames[0].content := [];
  Frames[0].tix := 0;
  Frames[0].payload := Data;
  case FServer.TryQueueEx(FId, Frames) of
    kqrQueued:
      Result := lsOk;
    kqrBusy:
      Result := lsAgain;
    kqrFull:
      Result := lsFull;
    kqrClosed:
      Result := lsClosed;
  else
    Result := lsInvalid;
  end;
end;

function TLdWsPeer.Receive(out Data: RawByteString): TLdStatus;
begin
  Result := FInbox.Pop(Data);
end;

function TLdWsPeer.Connected: Boolean;
begin
  Result := FInbox.Open;
end;

function TLdWsPeer.DisconnectReason: string;
begin
  Result := FInbox.DisconnectReason;
end;

function TLdWsPeer.Security: TLdChannelSecurity;
begin
  if FUseTLS then
    Result := csTLS
  else
    Result := csUnprotected;
end;

function TLdWsPeer.MaxMessage: Integer;
begin
  Result := LDMaxPayload;
end;

procedure TLdWsPeer.RemoteClosed(const Reason: string);
begin
  FInbox.CloseWithReason(Reason);
end;

procedure TLdWsPeer.Detach;
begin
  RemoteClosed;
  FServer := nil;
end;

procedure TLdWsPeer.Abort;
begin
  if FInbox <> nil then FInbox.Close;
end;

procedure TLdWsPeer.Close;
begin
  RemoteClosed;
  if FServer <> nil then
    FServer.AbortConnection(FId);
end;

constructor TLdWsListener.Create(const Bind, Port, CertFile, KeyFile: string;
  const KeyPassword: RawByteString; MaxClients: Integer; UseTLS: Boolean; const Budget: ILdQueueBudget);
var
  Proto: TWebSocketProtocolChat;
  Opt: THttpServerOptions;
  P: Integer;
begin
  inherited Create;
  InitCriticalSection(FGuard);
  FBudget := Budget;
  FUseTLS := UseTLS;
  if (MaxClients < 1) or (MaxClients > LDMaxPeers) then
    raise ELazDesk.Create('Invalid client limit');
  if not TryStrToInt(Port, P) or (P < 1) or (P > 65535) then
    raise ELazDesk.Create('Invalid port');
  Opt := [];
  if UseTLS then
  begin
    if not FileExists(CertFile) or not FileExists(KeyFile) then
      raise ELazDesk.Create('TLS certificate/key required');
    Include(Opt, hsoEnableTls);
  end;
  SetLength(FEntries, MaxClients);
  // The host owns global WebSocket limits. LazDesk validates each message.
  FServer := TKvmWebSocketServer.Create(RawUtf8(Bind + ':' + IntToStr(P)), nil, nil, 'LazDesk',
    2, 30000, Opt);
  FServer.Settings^.NotifyAllFrames := True;
  // Reduce idle polling latency; the application already has heartbeats.
  FServer.Settings^.LoopDelay := 20;
  FServer.OnWebSocketUpgraded := @Upgrade;
  FServer.OnWebSocketClose := @RemoteClosed;
  Proto := TWebSocketProtocolChat.Create(SubProtocol, Route, @Incoming);
  FServer.WebSocketProtocols.Add(Proto);
  if UseTLS then
    FServer.WaitStarted(30, RawUtf8(CertFile), RawUtf8(KeyFile), RawUtf8(KeyPassword))
  else
    FServer.WaitStarted(30);
end;

destructor TLdWsListener.Destroy;
begin
  Close;
  DoneCriticalSection(FGuard);
  inherited Destroy;
end;

function TLdWsListener.Upgrade(Protocol: TWebSocketProtocol): Integer;
var
  I: Integer;
  P: TLdWsPeer;
begin
  if Protocol.UpgradeUri <> Route then
    Exit(404);
  EnterCriticalSection(FGuard);
  try
    if FClosed then
      Exit(503);
    for I := 0 to High(FEntries) do
      if FEntries[I].Obj = nil then
      begin
        P := TLdWsPeer.Create(FServer, Protocol.ConnectionID, FUseTLS, FBudget);
        FEntries[I].Obj := P;
        FEntries[I].Keep := P;
        FEntries[I].Accepted := False;
        Exit(200);
      end;
    Result := 503;
  finally
    LeaveCriticalSection(FGuard);
  end;
end;

procedure TLdWsListener.RemoteClosed(Protocol: TWebSocketProtocol);
var
  I: Integer;
begin
  EnterCriticalSection(FGuard);
  try
    for I := 0 to High(FEntries) do
      if (FEntries[I].Obj <> nil) and (FEntries[I].Obj.FId = Protocol.ConnectionID) then
      begin
        FEntries[I].Obj.RemoteClosed('mORMot2 WebSocket server connection ended');
        Break;
      end;
  finally
    LeaveCriticalSection(FGuard);
  end;
end;

procedure TLdWsListener.Incoming(Sender: TWebSocketProcess; const Frame: TWebSocketFrame);
var
  I: Integer;
  P: TLdWsPeer;
begin
  EnterCriticalSection(FGuard);
  try
    for I := 0 to High(FEntries) do
    begin
      P := FEntries[I].Obj;
      if (P <> nil) and (P.FId = Sender.Protocol.ConnectionID) then
      begin
        ReceiveFrame(P.FInbox, Frame);
        Break;
      end;
    end;
  finally
    LeaveCriticalSection(FGuard);
  end;
end;

function TLdWsListener.Accept(out Peer: ILdTransport): TLdStatus;
var
  I: Integer;
  Dead: array of TLdWsEntry;
begin
  Peer := nil;
  Result := lsAgain;
  EnterCriticalSection(FGuard);
  try
    if FClosed then
      Exit(lsClosed);
    for I := 0 to High(FEntries) do
      if FEntries[I].Obj <> nil then
      begin
        if not FEntries[I].Obj.Connected then
        begin
          SetLength(Dead, Length(Dead) + 1);
          Dead[High(Dead)] := FEntries[I];
          FEntries[I] := Default(TLdWsEntry);
        end
        else if not FEntries[I].Accepted and (Peer = nil) then
        begin
          FEntries[I].Accepted := True;
          Peer := FEntries[I].Keep;
          Result := lsOk;
        end;
      end;
  finally
    LeaveCriticalSection(FGuard);
  end;
  // Abort outside listener lock: mORMot may call RemoteClosed concurrently.
  for I := 0 to High(Dead) do
  begin
    Dead[I].Obj.Close;
    Dead[I].Obj.Detach;
  end;
end;

procedure TLdWsListener.Close;
var
  I: Integer;
begin
  EnterCriticalSection(FGuard);
  try
    if FClosed then
      Exit;
    FClosed := True;
    for I := 0 to High(FEntries) do
      if FEntries[I].Obj <> nil then
        FEntries[I].Obj.Detach;
  finally
    LeaveCriticalSection(FGuard);
  end;
  FreeAndNil(FServer);  // joins socket callbacks before releasing their targets
  SetLength(FEntries, 0);
end;

function ConnectWebSocket(const Host, Port, CAFile: string; UseTLS: Boolean;
  const Budget: ILdQueueBudget): ILdTransport;
begin
  Result := TLdWsClient.Create(Host, Port, CAFile, UseTLS, Budget);
end;

function ListenWebSocket(const Bind, Port, CertFile, KeyFile: string;
  const KeyPassword: RawByteString; MaxClients: Integer; UseTLS: Boolean;
  const Budget: ILdQueueBudget): ILdListener;
begin
  Result := TLdWsListener.Create(Bind, Port, CertFile, KeyFile, KeyPassword, MaxClients, UseTLS, Budget);
end;

end.

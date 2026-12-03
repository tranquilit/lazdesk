/// SOA WebSocket rendezvous for an in-process mORMot2 OpenDirect tunnel.
unit lazdesk.tunnel.websocket;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  SysUtils,
  mormot.core.base,
  mormot.net.tunnel,
  mormot.rest.http.client,
  lazdesk.transport;

const
  LD_TUNNEL_ROOT = 'lazdesktunnel';
  LD_TUNNEL_PORT = '8444';
  LD_TUNNEL_WAIT_MS = 120000;
  LD_TUNNEL_HANDSHAKE_MS = 10000;

type
  /// one outgoing WebSocket, one SOA callback, one OpenDirect tunnel
  // - use from a single owner thread; only mORMot callbacks run elsewhere
  // - no listener or local TCP forwarder is created
  // - keep this object alive until the LazDesk session has been destroyed
  // - one-shot: a new local authorization requires a new instance
  TLdWebSocketTunnel = class
  private
    FClient: TRestHttpClientWebsockets;
    FService: ITunnelOpen;
    FCallback: ITunnelTransmit;
    FTunnel: TTunnelLocal;
    FTransport: ILdTransport;
    FSession: TTunnelSession;
    FAgent: Boolean;
    FDisconnected: LongInt;
    procedure SocketClosed(Sender: TObject);
    procedure OpenPrepared(const Secret: RawUtf8);
  public
    constructor Create(const Host, Port, RelaySecret: RawUtf8; Agent: Boolean);
    destructor Destroy; override;
    /// agent: register a pending session and share its public routing ID
    function PrepareAgent: TTunnelSession;
    /// agent: wait for the console to start its handshake (bounded wait)
    function WaitForPeer(TimeoutMS: Integer): Boolean;
    /// agent: finish the reciprocal handshake after WaitForPeer succeeded
    procedure OpenAgent(const Secret: RawUtf8);
    /// console: accept a previously prepared session and initiate handshake
    procedure OpenConsole(Session: TTunnelSession; const Secret: RawUtf8);
    function Alive: Boolean;
    /// ports must both be zero and there must be no forwarding thread
    function IsDirect: Boolean;
    procedure Close;
    property Session: TTunnelSession read FSession;
    property Transport: ILdTransport read FTransport;
  end;

/// example credentials are independent 256-bit random values, hex encoded
// - checking format does not establish entropy: generate with a CSPRNG
procedure RequireHexSecret(const Value: RawUtf8; const Name: string);
function RelayWebSocketKey(const Secret: RawUtf8): RawUtf8;

implementation

uses
  mormot.core.interfaces,
  mormot.crypt.core,
  mormot.soa.core,
  mormot.rest.client,
  lazdesk.core,
  lazdesk.transport.direct;

procedure RequireHexSecret(const Value: RawUtf8; const Name: string);
var
  I: Integer;
begin
  if Length(Value) <> 64 then
    raise ELazDesk.Create(Name + ' must be 64 random hexadecimal characters');
  for I := 1 to Length(Value) do
    if not (Value[I] in ['0'..'9', 'a'..'f', 'A'..'F']) then
      raise ELazDesk.Create(Name + ' must be hexadecimal');
end;

function RelayWebSocketKey(const Secret: RawUtf8): RawUtf8;
begin
  RequireHexSecret(Secret, 'Relay secret');
  // Separate the WebSocket encryption key from the REST login password.
  Result := Sha256('LazDesk relay websocket v1:' + Secret);
end;

constructor TLdWebSocketTunnel.Create(const Host, Port, RelaySecret: RawUtf8;
  Agent: Boolean);
var
  AgentService: ITunnelAgent;
  ConsoleService: ITunnelConsole;
  ErrorText: RawUtf8;
  PortNumber: Integer;
begin
  inherited Create;
  RequireHexSecret(RelaySecret, 'LAZDESK_RELAY_SECRET');
  if (Host = '') or not TryStrToInt(string(Port), PortNumber) or
     (PortNumber < 1) or (PortNumber > 65535) then
    raise ELazDesk.Create('Invalid relay host or port');
  FAgent := Agent;
  FClient := TRestHttpClientWebsockets.CreateWithOwnModel(Host, Port,
    LD_TUNNEL_ROOT, False, '', '', LD_TUNNEL_HANDSHAKE_MS,
    LD_TUNNEL_HANDSHAKE_MS, LD_TUNNEL_HANDSHAKE_MS);
  FClient.OnWebSocketsClosed := @SocketClosed;
  FClient.Settings^.ClientAutoUpgrade := False;
  FClient.Settings^.ClientRestoreCallbacks := False;
  ErrorText := FClient.WebSocketsUpgrade(RelayWebSocketKey(RelaySecret), False, []);
  if ErrorText <> '' then
    raise ELazDesk.Create('Relay WebSocket upgrade failed: ' + string(ErrorText));
  if not FClient.SetUser('User', RelaySecret) then
    raise ELazDesk.Create('Relay authentication failed');
  if FAgent then
  begin
    FClient.ServiceDefine(ITunnelAgent, sicShared);
    if not FClient.Resolve(ITunnelAgent, AgentService) then
      raise ELazDesk.Create('Relay ITunnelAgent unavailable');
    FService := AgentService;
    FTunnel := TTunnelLocalClient.Create(nil);
  end
  else
  begin
    FClient.ServiceDefine(ITunnelConsole, sicPerSession);
    if not FClient.Resolve(ITunnelConsole, ConsoleService) then
      raise ELazDesk.Create('Relay ITunnelConsole unavailable');
    FService := ConsoleService;
    FTunnel := TTunnelLocalServer.Create(nil);
  end;
  FCallback := FTunnel; // reference-counted; never call FTunnel.Free
end;

destructor TLdWebSocketTunnel.Destroy;
begin
  Close;
  inherited Destroy;
end;

procedure TLdWebSocketTunnel.SocketClosed(Sender: TObject);
begin
  // No SOA calls or UI work from the WebSocket callback thread.
  InterlockedExchange(FDisconnected, 1);
end;

function TLdWebSocketTunnel.Alive: Boolean;
begin
  Result := (InterlockedCompareExchange(FDisconnected, 0, 0) = 0) and
    (FClient <> nil) and FClient.WebSocketsConnected and
    (FTunnel <> nil) and not (fClosed in FTunnel.Flags);
  if Result and (FTransport <> nil) then
    Result := FTransport.Connected;
end;

function TLdWebSocketTunnel.IsDirect: Boolean;
begin
  Result := (FTransport <> nil) and (FTunnel <> nil) and
    FTunnel.Encrypted and (FTunnel.Port = 0) and
    (FTunnel.RemotePort = 0) and (FTunnel.Thread = nil);
end;

function TLdWebSocketTunnel.PrepareAgent: TTunnelSession;
begin
  if not FAgent or (FSession <> 0) or not Alive then
    raise ELazDesk.Create('Agent tunnel is not available for preparation');
  FSession := FService.TunnelPrepare(FCallback);
  if FSession = 0 then
    raise ELazDesk.Create('Relay refused to prepare session');
  Result := FSession;
end;

function TLdWebSocketTunnel.WaitForPeer(TimeoutMS: Integer): Boolean;
begin
  if not FAgent or (FSession = 0) or (FTransport <> nil) or
     (TimeoutMS < 0) then
    raise ELazDesk.Create('Invalid agent wait');
  Result := Alive and FTunnel.WaitForHandshake(FSession, TimeoutMS);
end;

procedure TLdWebSocketTunnel.OpenPrepared(const Secret: RawUtf8);
begin
  RequireHexSecret(Secret, 'Tunnel secret');
  if not Alive or (FSession = 0) or (FTransport <> nil) then
    raise ELazDesk.Create('Tunnel not prepared');
  try
    FTransport := OpenDirectTransport(FTunnel, FSession, FService, Secret,
      LD_TUNNEL_HANDSHAKE_MS);
    if not IsDirect or not Alive then
      raise ELazDesk.Create('Expected a live encrypted OpenDirect tunnel');
    if not FService.TunnelCommit(FSession) then
      raise ELazDesk.Create('Relay refused tunnel commit');
  except
    Close;
    raise;
  end;
end;

procedure TLdWebSocketTunnel.OpenAgent(const Secret: RawUtf8);
begin
  if not FAgent or not WaitForPeer(0) then
    raise ELazDesk.Create('No pending console handshake');
  OpenPrepared(Secret);
end;

procedure TLdWebSocketTunnel.OpenConsole(Session: TTunnelSession;
  const Secret: RawUtf8);
begin
  RequireHexSecret(Secret, 'Tunnel secret');
  if FAgent or (Session = 0) or (FSession <> 0) or not Alive then
    raise ELazDesk.Create('Invalid console tunnel session');
  FSession := Session;
  try
    if not FService.TunnelAccept(Session, FCallback) then
      raise ELazDesk.Create('Relay refused session ID (unknown or expired)');
    OpenPrepared(Secret);
  except
    Close;
    raise;
  end;
end;

procedure TLdWebSocketTunnel.Close;
begin
  InterlockedExchange(FDisconnected, 1);
  // Keep the callback alive until the REST client has stopped its callbacks.
  try
    if FTransport <> nil then
      FTransport.Close;
  except
    // Continue tearing down even if notification of the peer failed.
  end;
  FTransport := nil;
  try
    if FTunnel <> nil then
      FTunnel.ClosePort;
  except
  end;
  if (FService <> nil) and (FSession <> 0) and (FClient <> nil) and
     FClient.WebSocketsConnected then
    try
      // Removes uncommitted registrations, including cancellation before Open.
      FService.TunnelRollback(FSession);
    except
      // A lost relay is also terminal. Never resume this sharing.
    end;
  FSession := 0;
  if FTunnel <> nil then
    FTunnel.RawTransmit := nil;
  FService := nil;
  try
    FreeAndNil(FClient);
  finally
    FTunnel := nil;
    FCallback := nil;
  end;
end;

end.

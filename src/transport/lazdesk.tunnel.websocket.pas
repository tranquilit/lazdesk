/// SOA WebSocket rendezvous for an in-process mORMot2 OpenDirect tunnel.
unit lazdesk.tunnel.websocket;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  SysUtils,
  mormot.core.base,
  mormot.crypt.factory,
  mormot.net.tunnel,
  mormot.rest.http.client,
  lazdesk.transport,
  lazdesk.transport.buffered,
  lazdesk.core;

const
  /// Default REST/SOA root for the LazDesk tunnel relay.
  LD_TUNNEL_ROOT = 'lazdesktunnel';
  /// Default relay listening port expressed as text.
  LD_TUNNEL_PORT = '8444';
  /// Maximum agent rendezvous wait in milliseconds.
  LD_TUNNEL_WAIT_MS = 120000;
  /// OpenDirect handshake timeout in milliseconds.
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
    FQueueBudget: ILdQueueBudget;
    FDisconnected: LongInt;
    procedure SocketClosed(Sender: TObject);
    procedure OpenPrepared(const Secret: RawUtf8;
      const SignCert, VerifyCert: ICryptCert);
  public
    /// Create a relay WebSocket connection for the agent or console role.
    constructor Create(const Host, Port, RelaySecret: RawUtf8; Agent: Boolean;
      const QueueBudget: ILdQueueBudget = nil);
    /// Close the tunnel and release its owned relay connection.
    destructor Destroy; override;
    /// agent: register a pending session and share its public routing ID
    function PrepareAgent: TTunnelSession;
    /// agent: wait for the console to start its handshake (bounded wait)
    function WaitForPeer(TimeoutMS: Integer): Boolean;
    /// agent: finish the reciprocal handshake after WaitForPeer succeeded
    procedure OpenAgent(const Secret: RawUtf8; const SignCert: ICryptCert = nil;
      const VerifyCert: ICryptCert = nil);
    /// console: accept a previously prepared session and initiate handshake
    procedure OpenConsole(Session: TTunnelSession; const Secret: RawUtf8;
      const SignCert: ICryptCert = nil; const VerifyCert: ICryptCert = nil);
    /// Report whether the tunnel and its relay connection are still usable.
    function Alive: Boolean;
    /// ports must both be zero and there must be no forwarding thread
    function IsDirect: Boolean;
    /// Close the tunnel and its owned relay connection, rolling back pending rendezvous if needed.
    procedure Close;
    /// Current relay-assigned tunnel session identifier.
    property Session: TTunnelSession read FSession;
    /// Established LazDesk message transport, available after successful OpenDirect handshake.
    property Transport: ILdTransport read FTransport;
  end;

  /// One-shot async rendezvous. The transport is created, used and destroyed
  // on a single I/O worker; the application polls these immutable snapshots.
  // Certificates must not be modified or used concurrently by the host.
  ILdOpenDirectInvite = interface
    ['{D69D0193-0CBB-4BCE-956B-3C6011A641F3}']
    /// Return the relay session ID once assigned; zero means not yet available.
    function Session: TTunnelSession;
    /// Report whether the invitation's connection is still pending.
    function Pending: Boolean;
    /// Return a reference to the live connection, or nil while unavailable.
    // - This does not transfer ownership; use ILdConnectionAttempt.TakeConnection.
    function Connection: ILdConnection;
    /// Return the invitation or connection failure diagnostic.
    function LastError: string;
    /// Cancel the pending invitation; do not close a transferred connection.
    procedure Cancel;
  end;

/// Start an asynchronous agent or console rendezvous, with optional certificate credentials and
// budget.
function StartOpenDirect(const Host, Port, RelaySecret, Secret: RawUtf8;
  Agent: Boolean; Session: TTunnelSession;
  const SignCert: ICryptCert = nil; const VerifyCert: ICryptCert = nil;
  const Budget: ILdQueueBudget = nil): ILdOpenDirectInvite;

/// Transfer ownership of an already authenticated tunnel to a connection.
// On success Tunnel is nil; on failure the caller still owns it.
function OwnOpenDirect(var Tunnel: TLdWebSocketTunnel): ILdConnection;

/// example credentials are independent 256-bit random values, hex encoded
// - checking format does not establish entropy: generate with a CSPRNG
procedure RequireHexSecret(const Value: RawUtf8; const Name: string);
/// Derive the relay WebSocket authentication/encryption key from the relay secret.
function RelayWebSocketKey(const Secret: RawUtf8): RawUtf8;

/// Opt-in file loader for the reference applications. Both files or neither.
// - Algorithm is a registered mORMot certificate factory name (e.g. syn-es256
//   or x509-es256). SignFile contains the local certificate AND private key;
//   VerifyFile contains the pinned remote certificate only, not a CA bundle.
// - the host must establish trust in VerifyFile independently of the relay
// - no implicit loading or downgrade is performed by OpenAgent/OpenConsole
procedure LoadTunnelCertificates(const Algorithm: RawUtf8;
  const SignFile, VerifyFile: TFileName; const Password: SpiUtf8;
  out SignCert, VerifyCert: ICryptCert);
/// Explicit reference-app configuration (see developer guide).
procedure LoadTunnelCertificatesFromEnvironment(out SignCert, VerifyCert: ICryptCert);

implementation

uses
  mormot.core.interfaces,
  mormot.crypt.core,
  mormot.crypt.ecc,  // register syn-es256
  mormot.crypt.x509,  // register native X.509 certificate factories
  mormot.soa.core,
  mormot.rest.client,
  lazdesk.transport.direct;

type
  ILdOpenDirectSession = interface
    ['{D69D0193-0CBB-4BCE-956B-3C6011A641F4}']
    function Session: TTunnelSession;
  end;
  TLdOpenDirectOpener = class(TInterfacedObject, ILdConnectionOpener, ILdOpenDirectSession)
  private
    FLock: TRTLCriticalSection;
    FSession: TTunnelSession;
    FHost, FPort, FRelaySecret, FSecret: RawUtf8;
    FSignCert, FVerifyCert: ICryptCert;
    FAgent: Boolean;
    FBudget: ILdQueueBudget;
  public
    constructor Create(const Host, Port, RelaySecret, Secret: RawUtf8;
      Agent: Boolean; ID: TTunnelSession; const SignCert, VerifyCert: ICryptCert;
      const Budget: ILdQueueBudget);
    destructor Destroy; override;
    function Session: TTunnelSession;
    function Open(const Stop: ILdMailbox; out Connection: ILdConnection): TLdStatus;
  end;
  TLdOpenDirectInvite = class(TInterfacedObject, ILdOpenDirectInvite, ILdConnectionAttempt)
  private
    FSession: ILdOpenDirectSession;
    FConnection: ILdConnection;
    FPending: ILdPendingConnection;
    FLastError: string;
  public
    constructor Create(const Opener: ILdConnectionOpener; const Budget: ILdQueueBudget);
    function Session: TTunnelSession;
    function Pending: Boolean;
    function Connection: ILdConnection;
    function TakeConnection(out Value: ILdConnection): TLdStatus;
    function LastError: string;
    procedure Cancel;
  end;
  TLdOpenDirectConnection = class(TInterfacedObject, ILdConnection)
  private
    FTunnel: TLdWebSocketTunnel;
  public
    constructor Create(Value: TLdWebSocketTunnel);
    destructor Destroy; override;
    function Transport: ILdTransport;
    function Connected: Boolean;
    procedure Close;
  end;
constructor TLdOpenDirectOpener.Create(const Host, Port, RelaySecret, Secret: RawUtf8;
  Agent: Boolean; ID: TTunnelSession; const SignCert, VerifyCert: ICryptCert;
  const Budget: ILdQueueBudget);
begin
  inherited Create;
  InitCriticalSection(FLock);
  FHost := Host;
  FPort := Port;
  FAgent := Agent;
  FSession := ID;
  FRelaySecret := RelaySecret;
  FSecret := Secret;
  RequireHexSecret(FRelaySecret, 'Relay secret');
  RequireHexSecret(FSecret, 'Tunnel secret');
  if (Agent and (ID <> 0)) or (not Agent and (ID = 0)) or
     SameText(string(RelaySecret), string(Secret)) then
       raise ELazDesk.Create('Invalid invitation');
  FSignCert := SignCert;
  FVerifyCert := VerifyCert;
  FBudget := Budget;
end;

destructor TLdOpenDirectOpener.Destroy;
begin
  FRelaySecret := '';
  FSecret := '';
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function TLdOpenDirectOpener.Session: TTunnelSession;
begin
  EnterCriticalSection(FLock);
  try
    Result := FSession;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TLdOpenDirectOpener.Open(const Stop: ILdMailbox; out Connection: ILdConnection): TLdStatus;
var
  Tunnel: TLdWebSocketTunnel;
  ID: TTunnelSession;
  Deadline: QWord;
  Found: Boolean;
begin
  Connection := nil;
  Tunnel := nil;
  try
    if not Stop.Open then
      Exit(lsClosed);
    Tunnel := TLdWebSocketTunnel.Create(FHost, FPort, FRelaySecret, FAgent, FBudget);
    if FAgent then
    begin
      ID := Tunnel.PrepareAgent;
      EnterCriticalSection(FLock);
      try
        FSession := ID;
      finally
        LeaveCriticalSection(FLock);
      end;
      Deadline := GetTickCount64 + LD_TUNNEL_WAIT_MS;
      Found := False;
      while Stop.Open and Tunnel.Alive and (GetTickCount64 < Deadline) do
      begin
        Found := Tunnel.WaitForPeer(50);
        if Found then
          Break;
      end;
      if not Stop.Open then
        Exit(lsClosed);
      if not Found then
        Exit(lsFailed);
      Tunnel.OpenAgent(FSecret, FSignCert, FVerifyCert);
    end
    else
      Tunnel.OpenConsole(Session, FSecret, FSignCert, FVerifyCert);
    if not Stop.Open then
      Exit(lsClosed);
    Connection := OwnOpenDirect(Tunnel);
    Result := lsOk;
  finally
    Tunnel.Free;
    // These are reference-counted host-provided credentials, not private copies.
    FRelaySecret := '';
    FSecret := '';
    FSignCert := nil;
    FVerifyCert := nil;
  end;
end;

constructor TLdOpenDirectInvite.Create(const Opener: ILdConnectionOpener;
  const Budget: ILdQueueBudget);
begin
  inherited Create;
  FSession := Opener as ILdOpenDirectSession;
  FConnection := StartBufferedConnection(Opener, LDMaxPayload, 64, LDMaxPayload * 2, Budget);
  FPending := FConnection.Transport as ILdPendingConnection;
end;

function TLdOpenDirectInvite.Session: TTunnelSession;
begin
  Result := FSession.Session;
end;

function TLdOpenDirectInvite.Pending: Boolean;
begin
  Result := (FPending <> nil) and FPending.Pending;
end;

function TLdOpenDirectInvite.Connection: ILdConnection;
begin
  Result := nil;
  if (FConnection <> nil) and FConnection.Connected then
    Result := FConnection;
end;

function TLdOpenDirectInvite.TakeConnection(out Value: ILdConnection): TLdStatus;
begin
  Value := nil;
  if FConnection = nil then
    Exit(lsClosed);
  if FConnection.Connected then
  begin
    Value := FConnection;
    FConnection := nil;
    FPending := nil;
    Exit(lsOk);
  end;
  if Pending then
    Exit(lsAgain);
  FLastError := LastError;
  Cancel;
  Result := lsFailed;
end;

function TLdOpenDirectInvite.LastError: string;
begin
  Result := FLastError;
  if FPending <> nil then
    Result := FPending.LastError;
end;

procedure TLdOpenDirectInvite.Cancel;
begin
  if FConnection = nil then
    Exit;
  if FLastError = '' then
    FLastError := 'Invitation cancelled';
  try
    FConnection.Close;
  finally
    FConnection := nil;
    FPending := nil;
  end;
end;

function StartOpenDirect(const Host, Port, RelaySecret, Secret: RawUtf8;
  Agent: Boolean; Session: TTunnelSession; const SignCert, VerifyCert: ICryptCert;
  const Budget: ILdQueueBudget): ILdOpenDirectInvite;
var
  O: ILdConnectionOpener;
begin
  O := TLdOpenDirectOpener.Create(Host, Port, RelaySecret, Secret, Agent, Session, SignCert, VerifyCert, Budget);
  Result := TLdOpenDirectInvite.Create(O, Budget);
end;

constructor TLdOpenDirectConnection.Create(Value: TLdWebSocketTunnel);
begin
  inherited Create;
  if (Value = nil) or not Value.Alive or not Value.IsDirect then
    raise ELazDesk.Create('OpenDirect tunnel is not connected');
  FTunnel := Value;
end;

destructor TLdOpenDirectConnection.Destroy;
begin
  try
    Close;
  finally
    inherited Destroy;
  end;
end;

function TLdOpenDirectConnection.Transport: ILdTransport;
begin
  Result := nil;
  if FTunnel <> nil then
    Result := FTunnel.Transport;
end;

function TLdOpenDirectConnection.Connected: Boolean;
begin
  Result := (FTunnel <> nil) and FTunnel.Alive;
end;

procedure TLdOpenDirectConnection.Close;
begin
  FreeAndNil(FTunnel);
end;

function OwnOpenDirect(var Tunnel: TLdWebSocketTunnel): ILdConnection;
begin
  Result := TLdOpenDirectConnection.Create(Tunnel);
  Tunnel := nil;
end;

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

procedure LoadTunnelCertificates(const Algorithm: RawUtf8;
  const SignFile, VerifyFile: TFileName; const Password: SpiUtf8;
  out SignCert, VerifyCert: ICryptCert);
var
  Local, Peer: ICryptCert;
begin
  SignCert := nil;
  VerifyCert := nil;
  if (SignFile = '') and (VerifyFile = '') and (Algorithm = '') and (Password = '') then
    Exit;  // explicit secret-only configuration
  if (Algorithm = '') or (SignFile = '') or (VerifyFile = '') then
    raise ELazDesk.Create('Specify certificate algorithm, signing identity and peer certificate');
  Local := Cert(Algorithm);
  Peer := Cert(Algorithm);
  if (Local = nil) or (Peer = nil) then
    raise ELazDesk.Create('Unsupported tunnel certificate algorithm');
  if not Local.LoadFromFile(SignFile, cccCertWithPrivateKey, Password) then
    raise ELazDesk.Create('Cannot load tunnel signing certificate and key');
  if not Local.HasPrivateSecret or not (cuDigitalSignature in Local.GetUsage) then
    raise ELazDesk.Create('Tunnel signing certificate requires a digital-signature private key');
  if not Peer.LoadFromFile(VerifyFile, cccCertOnly) then
    raise ELazDesk.Create('Cannot load pinned tunnel peer certificate');
  if Peer.HasPrivateSecret or not (cuDigitalSignature in Peer.GetUsage) then
    raise ELazDesk.Create('Tunnel peer certificate requires a public digital-signature key');
  // Assign outputs only after both credentials have loaded successfully.
  SignCert := Local;
  VerifyCert := Peer;
end;

procedure LoadTunnelCertificatesFromEnvironment(out SignCert, VerifyCert: ICryptCert);
var
  Password: SpiUtf8;
begin
  Password := SpiUtf8(GetEnvironmentVariable('LAZDESK_TUNNEL_KEY_PASSWORD'));
  try
    LoadTunnelCertificates(RawUtf8(GetEnvironmentVariable('LAZDESK_TUNNEL_CERT_ALGO')),
      GetEnvironmentVariable('LAZDESK_TUNNEL_SIGN_CERT'),
      GetEnvironmentVariable('LAZDESK_TUNNEL_VERIFY_CERT'), Password, SignCert, VerifyCert);
  finally
    FillZero(RawByteString(Password));
  end;
end;

constructor TLdWebSocketTunnel.Create(const Host, Port, RelaySecret: RawUtf8;
  Agent: Boolean; const QueueBudget: ILdQueueBudget);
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
  FQueueBudget := QueueBudget;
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
  FCallback := FTunnel;  // reference-counted; never call FTunnel.Free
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

procedure TLdWebSocketTunnel.OpenPrepared(const Secret: RawUtf8;
  const SignCert, VerifyCert: ICryptCert);
begin
  RequireHexSecret(Secret, 'Tunnel secret');
  if not Alive or (FSession = 0) or (FTransport <> nil) then
    raise ELazDesk.Create('Tunnel not prepared');
  try
    FTransport := OpenDirectTransport(FTunnel, FSession, FService, Secret,
      LD_TUNNEL_HANDSHAKE_MS, SignCert, VerifyCert, FQueueBudget);
    if not IsDirect or not Alive then
      raise ELazDesk.Create('Expected a live encrypted OpenDirect tunnel');
    if not FService.TunnelCommit(FSession) then
      raise ELazDesk.Create('Relay refused tunnel commit');
  except
    Close;
    raise;
  end;
end;

procedure TLdWebSocketTunnel.OpenAgent(const Secret: RawUtf8;
  const SignCert, VerifyCert: ICryptCert);
begin
  if not FAgent or not WaitForPeer(0) then
    raise ELazDesk.Create('No pending console handshake');
  OpenPrepared(Secret, SignCert, VerifyCert);
end;

procedure TLdWebSocketTunnel.OpenConsole(Session: TTunnelSession;
  const Secret: RawUtf8; const SignCert, VerifyCert: ICryptCert);
begin
  RequireHexSecret(Secret, 'Tunnel secret');
  if FAgent or (Session = 0) or (FSession <> 0) or not Alive then
    raise ELazDesk.Create('Invalid console tunnel session');
  FSession := Session;
  try
    if not FService.TunnelAccept(Session, FCallback) then
      raise ELazDesk.Create('Relay refused session ID (unknown or expired)');
    OpenPrepared(Secret, SignCert, VerifyCert);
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

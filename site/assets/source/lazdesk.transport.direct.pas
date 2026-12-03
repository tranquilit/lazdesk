unit lazdesk.transport.direct;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  lazdesk.core,
  lazdesk.transport,
  mormot.core.base,
  mormot.net.tunnel;

type
  // Host owns TTunnelLocal and relay. Construct receiver, pass it as
  // ITunnelTransmit to OpenDirect, Bind after successful handshake.
  // Owner must Close/Detach before destroying TTunnelLocal. No local socket.
  TLdDirectEndpoint = class(TInterfacedObject, ILdTransport, ITunnelTransmit, ILdTransportDiagnostics)
  private
    FInbox: ILdMailbox;
    FTunnel: TTunnelLocal;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Bind(Tunnel: TTunnelLocal; PeerVerified: Boolean);
    procedure Detach;
    function Send(const Data: RawByteString): TLdStatus;
    function Receive(out Data: RawByteString): TLdStatus;
    function Connected: Boolean;
    function DisconnectReason: string;
    function Security: TLdChannelSecurity;
    function MaxMessage: Integer;
    procedure Close;
    procedure TunnelSend(const Frame: RawByteString);
    function TunnelInfo: Variant;
  end;

// Open an authenticated, encrypted direct tunnel, with no local TCP port.
// The host must keep Tunnel (via ITunnelTransmit) and Relay alive until the
// returned transport has been closed. Both endpoints use reciprocal roles.
function OpenDirectTransport(Tunnel: TTunnelLocal; Session: TTunnelSession;
  const Relay: ITunnelTransmit; const Secret: RawUtf8;
  TimeoutMS: Integer = 10000): ILdTransport;

implementation

uses
  Variants;

constructor TLdDirectEndpoint.Create;
begin
  inherited Create;
  FInbox := CreateMailbox(512, 32 * 1024 * 1024);
end;

destructor TLdDirectEndpoint.Destroy;
begin
  Detach;
  inherited Destroy;
end;

procedure TLdDirectEndpoint.Bind(Tunnel: TTunnelLocal; PeerVerified: Boolean);
begin
  if (FTunnel <> nil) or (Tunnel = nil) or not PeerVerified or not Tunnel.Encrypted or
    (Tunnel.Port <> 0) or (Tunnel.RemotePort <> 0) or (Tunnel.Thread <> nil) or (fClosed in Tunnel.Flags) then
    raise ELazDesk.Create('Expected authenticated encrypted OpenDirect tunnel');
  FTunnel := Tunnel;
end;

procedure TLdDirectEndpoint.Detach;
begin
  if FInbox <> nil then
    FInbox.Close;
  FTunnel := nil;
end;

function TLdDirectEndpoint.Connected: Boolean;
begin
  Result := FInbox.Open and (FTunnel <> nil) and not (fClosed in FTunnel.Flags);
end;

function TLdDirectEndpoint.DisconnectReason: string;
begin
  Result := FInbox.DisconnectReason;
end;

function TLdDirectEndpoint.Security: TLdChannelSecurity;
begin
  if Connected then
    Result := csHostVerified
  else
    Result := csUnprotected;
end;

function TLdDirectEndpoint.MaxMessage: Integer;
begin
  Result := LDMaxPayload;
end;

function TLdDirectEndpoint.Send(const Data: RawByteString): TLdStatus;
begin
  if (Data = '') or (Length(Data) > LDMaxPayload) then
    Exit(lsInvalid);
  if not Connected then
    Exit(lsClosed);
  try
    FTunnel.SendData(Data);
    if Connected then
      Exit(lsOk);
  except
  end;
  FInbox.CloseWithReason('OpenDirect send failed');
  Result := lsClosed;
end;

function TLdDirectEndpoint.Receive(out Data: RawByteString): TLdStatus;
begin
  Data := '';
  if not Connected then
    Exit(lsClosed);
  Result := FInbox.Pop(Data);
end;

procedure TLdDirectEndpoint.Close;
var
  Tunnel: TTunnelLocal;
begin
  Tunnel := FTunnel;
  Detach;
  if Tunnel <> nil then
    Tunnel.ClosePort;
end;

procedure TLdDirectEndpoint.TunnelSend(const Frame: RawByteString);
var
  S: TLdStatus;
begin
  S := FInbox.Push(Frame);
  if S <> lsOk then
    FInbox.CloseWithReason('OpenDirect receive queue: ' + StatusText(S));
end;

function TLdDirectEndpoint.TunnelInfo: Variant;
begin
  Result := Null;
end;

function OpenDirectTransport(Tunnel: TTunnelLocal; Session: TTunnelSession;
  const Relay: ITunnelTransmit; const Secret: RawUtf8;
  TimeoutMS: Integer): ILdTransport;
var
  Endpoint: TLdDirectEndpoint;
  Receiver: ITunnelTransmit;
  Transport: ILdTransport;
begin
  if (Tunnel = nil) or (Relay = nil) or (Session = 0) or
     (Length(Secret) < 32) or (TimeoutMS < 1) then
    raise ELazDesk.Create('Invalid OpenDirect configuration');
  Endpoint := TLdDirectEndpoint.Create;
  Receiver := Endpoint;
  Transport := Endpoint;
  try
    if not Tunnel.OpenDirect(Session, Relay, Receiver, [toEcdhe],
      TimeoutMS, Secret, []) then
      raise ELazDesk.Create('OpenDirect handshake failed');
    Endpoint.Bind(Tunnel, True);
    Result := Transport;
  except
    Endpoint.Detach;
    Tunnel.ClosePort;
    raise;
  end;
end;

end.

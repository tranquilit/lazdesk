unit lazdesk.transport.embedded;

{$mode objfpc}{$H+}{$B-}

interface

uses
  lazdesk.transport,
  mormot.crypt.factory,
  mormot.net.tunnel;

/// Legacy raw transport helper. The host retains both tunnel and relay references.
function OpenEmbeddedDirect(Tunnel: TTunnelLocal; Sess: TTunnelSession;
  const Relay: ITunnelTransmit; const Secret: RawByteString;
  const SignCert: ICryptCert = nil; const VerifyCert: ICryptCert = nil): ILdTransport;

/// Example-local connection owner for an already prepared/accepted relay session.
// A fresh role-specific Tunnel must have been registered using its ITunnelTransmit
// callback. The host keeps the REST/WebSocket object alive until this connection
// closes; this helper does not create, reconfigure or destroy that WebSocket.
// The two endpoints must perform the reciprocal handshake and commit. On failure
// the registered session is rolled back. Use once, on the host's network owner thread.
function OpenEmbeddedConnection(Tunnel: TTunnelLocal; Sess: TTunnelSession;
  const Relay: ITunnelOpen; const Secret: RawByteString;
  const SignCert: ICryptCert = nil; const VerifyCert: ICryptCert = nil;
  const Budget: ILdQueueBudget = nil): ILdConnection;

implementation

uses
  SysUtils,
  lazdesk.core,
  lazdesk.transport.direct,
  mormot.core.base;

type
  TEmbeddedConnection = class(TInterfacedObject, ILdConnection)
  private
    FTunnel: TTunnelLocal;
    FCallback: ITunnelTransmit;
    FRelay: ITunnelOpen;
    FSession: TTunnelSession;
    FTransport: ILdTransport;
  public
    constructor Create(Tunnel: TTunnelLocal; Sess: TTunnelSession;
      const Relay: ITunnelOpen; const Secret: RawByteString;
      const SignCert, VerifyCert: ICryptCert; const Budget: ILdQueueBudget);
    destructor Destroy; override;
    function Transport: ILdTransport;
    function Connected: Boolean;
    procedure Close;
  end;

function OpenEmbeddedDirect(Tunnel: TTunnelLocal; Sess: TTunnelSession;
  const Relay: ITunnelTransmit; const Secret: RawByteString;
  const SignCert, VerifyCert: ICryptCert): ILdTransport;
begin
  Result := OpenDirectTransport(Tunnel, Sess, Relay, RawUtf8(Secret), 10000, SignCert, VerifyCert);
end;

constructor TEmbeddedConnection.Create(Tunnel: TTunnelLocal; Sess: TTunnelSession;
  const Relay: ITunnelOpen; const Secret: RawByteString;
  const SignCert, VerifyCert: ICryptCert; const Budget: ILdQueueBudget);
begin
  inherited Create;
  if (Tunnel = nil) or (Relay = nil) or (Sess = 0) then
    raise ELazDesk.Create('Missing registered embedded tunnel');
  FTunnel := Tunnel;
  FCallback := Tunnel;
  FRelay := Relay;
  FSession := Sess;
  FTransport := OpenDirectTransport(Tunnel, Sess, Relay, RawUtf8(Secret), 10000,
    SignCert, VerifyCert, Budget);
  if not FRelay.TunnelCommit(FSession) then
    raise ELazDesk.Create('Embedded relay commit rejected');
end;

destructor TEmbeddedConnection.Destroy;
begin
  try
    Close;
  finally
    inherited Destroy;
  end;
end;

function TEmbeddedConnection.Transport: ILdTransport;
begin
  Result := FTransport;
end;

function TEmbeddedConnection.Connected: Boolean;
begin
  Result := (FTransport <> nil) and FTransport.Connected;
end;

procedure TEmbeddedConnection.Close;
var
  Session: TTunnelSession;
begin
  Session := FSession;
  FSession := 0;
  try
    if FTransport <> nil then
      FTransport.Close;
  except
  end;
  FTransport := nil;
  try
    if FTunnel <> nil then
      FTunnel.ClosePort;
  except
  end;
  if (FRelay <> nil) and (Session <> 0) then
    try
      FRelay.TunnelRollback(Session);
    except
    end;
  if FTunnel <> nil then
    FTunnel.RawTransmit := nil;
  FTunnel := nil;
  FCallback := nil;
  FRelay := nil;
end;

function OpenEmbeddedConnection(Tunnel: TTunnelLocal; Sess: TTunnelSession;
  const Relay: ITunnelOpen; const Secret: RawByteString;
  const SignCert, VerifyCert: ICryptCert; const Budget: ILdQueueBudget): ILdConnection;
begin
  Result := TEmbeddedConnection.Create(Tunnel, Sess, Relay, Secret, SignCert, VerifyCert, Budget);
end;

end.

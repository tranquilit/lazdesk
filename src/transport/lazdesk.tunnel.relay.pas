/// Minimal authenticated SOA relay, using mORMot2's native tunnel routing.
unit lazdesk.tunnel.relay;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  mormot.core.base,
  mormot.net.tunnel,
  mormot.rest.memserver,
  mormot.rest.http.server;

type
  /// demonstration relay: one trusted group of agents and consoles
  // - no access to the OpenDirect end-to-end secret or LazDesk tokens
  // - production device identity, quotas and per-session ACLs belong to host
  TLdTunnelRelay = class
  private
    FRelay: TTunnelRelay;
    FRest: TRestServerFullMemory;
    FHttp: TRestHttpServer;
  public
    /// Initialize the standalone OpenDirect relay service.
    constructor Create(const BindAddress, RelaySecret: RawUtf8);
    /// Release the relay's server and service resources.
    destructor Destroy; override;
  end;

implementation

uses
  SysUtils,
  mormot.core.log,
  mormot.crypt.core,
  mormot.soa.core,
  mormot.soa.server,
  mormot.rest.core,
  mormot.rest.server,
  lazdesk.core,
  lazdesk.tunnel.websocket;

constructor TLdTunnelRelay.Create(const BindAddress, RelaySecret: RawUtf8);
var
  OldAdmin, OldSupervisor, OldUser: RawUtf8;
begin
  inherited Create;
  RequireHexSecret(RelaySecret, 'LAZDESK_RELAY_SECRET');
  if BindAddress = '' then
    raise ELazDesk.Create('Specify a relay bind address');
  FRelay := TTunnelRelay.Create(TSynLog, 150);
  FRest := TRestServerFullMemory.CreateWithOwnModel([], True, LD_TUNNEL_ROOT);
  FRest.Options := FRest.Options + [rsoSessionInConnectionOpaque, rsoPerConnectionNonce];

  // The default Admin/Supervisor/User passwords must never be exposed.
  // Initialization is synchronous and precedes the HTTP listener.
  OldAdmin := AuthAdminDefaultPassword;
  OldSupervisor := AuthSupervisorDefaultPassword;
  OldUser := AuthUserDefaultPassword;
  try
    AuthAdminDefaultPassword := TAuthUser.ComputeHashedPassword('Admin',
      TSystemPrng.Main.FillRandomHex(32));
    AuthSupervisorDefaultPassword := TAuthUser.ComputeHashedPassword('Supervisor',
      TSystemPrng.Main.FillRandomHex(32));
    AuthUserDefaultPassword := TAuthUser.ComputeHashedPassword('User', RelaySecret);
    FRest.Server.CreateMissingTables;
  finally
    AuthAdminDefaultPassword := OldAdmin;
    AuthSupervisorDefaultPassword := OldSupervisor;
    AuthUserDefaultPassword := OldUser;
  end;

  // Same shared-agent/per-session-console pattern as test.net.proto.pas.
  FRest.ServiceDefine(FRelay.Agent, [ITunnelAgent]);
  FRest.ServiceContainer.InjectResolver([FRelay]);
  FRest.ServiceDefine(TTunnelConsole, [ITunnelConsole], sicPerSession);
  FHttp := TRestHttpServer.Create(BindAddress, [FRest], '+',
    WEBSOCKETS_DEFAULT_MODE, 4);
  FHttp.WebSocketsEnable('', RelayWebSocketKey(RelaySecret), False, [])^.SendDelay := 0;
end;

destructor TLdTunnelRelay.Destroy;
begin
  // Stop requests and callbacks before the REST service and routing state.
  FHttp.Free;
  FRest.Free;
  FRelay.Free;
  inherited Destroy;
end;

end.

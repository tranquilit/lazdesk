program LazDeskNextRelay;

{$mode objfpc}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils,
  mormot.core.base,
  lazdesk.security.mormot,
  lazdesk.tunnel.websocket,
  lazdesk.tunnel.relay;

function Arg(const Name, DefaultValue: string): string;
var
  I: Integer;
  Prefix: string;
begin
  Prefix := '--' + Name + '=';
  for I := 1 to ParamCount do
    if Pos(Prefix, ParamStr(I)) = 1 then
      Exit(Copy(ParamStr(I), Length(Prefix) + 1, MaxInt));
  Result := DefaultValue;
end;

procedure Run;
var
  Relay: TLdTunnelRelay;
  BindAddress, Answer: string;
begin
  if ParamStr(1) = '--generate-secret' then
  begin
    WriteLn(RandomToken);
    Exit;
  end;
  if ParamStr(1) = '--help' then
  begin
    WriteLn('LazDeskNextRelay [--bind=127.0.0.1] [--port=8444]');
    WriteLn('  LAZDESK_RELAY_SECRET: 64 random hex characters');
    WriteLn('  --generate-secret: generate a random credential and exit');
    Exit;
  end;
  BindAddress := Arg('bind', '127.0.0.1') + ':' + Arg('port', LD_TUNNEL_PORT);
  Relay := TLdTunnelRelay.Create(RawUtf8(BindAddress),
    RawUtf8(GetEnvironmentVariable('LAZDESK_RELAY_SECRET')));
  try
    WriteLn('Relay listening on ', BindAddress, ' (mORMot2 binary WebSocket).');
    WriteLn('Trusted-group demonstration, not a public multi-tenant service.');
    WriteLn('Press Enter to stop the relay.');
    ReadLn(Answer);
  finally
    Relay.Free;
  end;
end;

begin
  try
    Run;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, 'Error: ', E.Message);
      ExitCode := 1;
    end;
  end;
end.

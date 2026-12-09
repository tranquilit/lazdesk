program LazDeskRelay;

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
  lazdesk.tunnel.relay,
  ld_cli;

procedure Run;
var
  Relay: TLdTunnelRelay;
  BindAddress, Answer: string;
begin
  CheckArguments(['bind','port','relay-secret'], ['help','generate-secret']);
  if CliSwitch('generate-secret') then
  begin
    WriteLn(RandomToken);
    Exit;
  end;
  if CliSwitch('help') then
  begin
    WriteLn('LazDeskRelay [--bind=127.0.0.1] [--port=8444]');
    WriteLn('  --relay-secret=HEX  Required: 64 random hex characters');
    WriteLn('  OpenDirect uses mORMot2 WebSocket/tunnel encryption, not TLS.');
    WriteLn('  --generate-secret: generate a random credential and exit');
    Exit;
  end;
  BindAddress := CliValue('bind', '127.0.0.1') + ':' +
    IntToStr(CliInteger('port', StrToInt(LD_TUNNEL_PORT), 1, 65535));
  Relay := TLdTunnelRelay.Create(RawUtf8(BindAddress),
    RawUtf8(CliRequired('relay-secret')));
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

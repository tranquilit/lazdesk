program test_cli;

{$mode objfpc}{$H+}{$B-}

uses
  SysUtils,
  ld_cli;

begin
  try
    CheckArguments(['host','port','token'], ['no-tls']);
    if (CliRequired('host') <> '127.0.0.1') or
      (CliInteger('port', 8443, 1, 65535) <> 8443) or
      (CliRequired('token') <> 'test=token') or not CliSwitch('no-tls') then
      raise Exception.Create('Invalid command-line test values');
    WriteLn('PASS: command-line options and embedded equals');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.Message);
      ExitCode := 1;
    end;
  end;
end.

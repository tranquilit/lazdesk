program quick_start;

{$mode objfpc}{$H+}

uses
  SysUtils,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.renderer.ppm;

procedure Run;
var
  Capture: ILdCapture;
  Frame: TLdFrame;
begin
  Capture := CreateSyntheticCapture(320, 200);
  try
    Require(Capture.Next(Frame), 'capture');
    SavePpm('quick-start.ppm', Frame);
    WriteLn('Created ', ExpandFileName('quick-start.ppm'));
  finally
    Capture.Close;
  end;
end;

begin
  try
    Run;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.Message);
      ExitCode := 1;
    end;
  end;
end.

program capture_ppm;

{$mode objfpc}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.platform.native,
  lazdesk.renderer.ppm;

// Capture one image without a codec, LCL, a protocol or a transport.
// Arguments: [backend] [monitor] [output.ppm]
procedure Run;
var
  Capture: ILdCapture;
  Frame: TLdFrame;
  Options: TLdCaptureOptions;
  Deadline: QWord;
  Status: TLdStatus;
  FileName: string;
begin
  Options := DefaultCaptureOptions;
  Options.Backend := 'synthetic';
  if ParamCount >= 1 then
    Options.Backend := ParamStr(1);
  if ParamCount >= 2 then
    Options.Monitor := StrToInt(ParamStr(2));
  FileName := 'capture.ppm';
  if ParamCount >= 3 then
    FileName := ParamStr(3);

  Capture := CreateCapture(Options);
  try
    Deadline := GetTickCount64 + 5000;
    repeat
      Status := Capture.Next(Frame);
      if Status <> lsAgain then
        Break;
      Sleep(20);
    until GetTickCount64 >= Deadline;
    Require(Status, 'capture');

    SavePpm(FileName, Frame);
    WriteLn(Capture.Backend, ': ', Frame.Info.Width, ' x ',
      Frame.Info.Height, ' -> ', ExpandFileName(FileName));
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

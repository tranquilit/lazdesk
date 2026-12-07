program display_set;
{$mode objfpc}{$H+}{$B-}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.capture, lazdesk.capture.displays,
  lazdesk.platform.native, lazdesk.desktop, lazdesk.renderer.ppm;

// Run without arguments to list monitor IDs. To capture, explicitly supply
// backend, a new output file and the nonzero IDs of the displays you authorize.
// Example: display_set gdi selected.ppm ID1 ID2
// Read-only local demonstration; independent native sources currently Windows.
procedure Run;
var
  Provider: ILdDisplayProvider;
  Displays: TLdDisplays;
  IDs: TLdDisplayIDs;
  Options: TLdCaptureOptions;
  Source: ILdCapture;
  Sample: TLdCaptureSample;
  S: TLdStatus;
  Deadline: QWord;
  I: Integer;
  FileName: string;
begin
  if ParamCount = 0 then
  begin
    Provider := CreateNativeDisplays;
    Require(Provider.Displays(Displays), 'Enumerate displays');
    for I := 0 to High(Displays) do
      if Displays[I].Id <> 0 then
        WriteLn(Displays[I].Id, ' : ', Displays[I].Name, ' ',
          Displays[I].PixelWidth, 'x', Displays[I].PixelHeight);
    WriteLn('Usage: display_set gdi|dxgi|auto new-output.ppm ID [ID ...]');
    Exit;
  end;
  if ParamCount < 3 then
    raise ELazDesk.Create('Specify backend, output and physical display IDs');
  FileName := ParamStr(2);
  if FileExists(FileName) then
    raise ELazDesk.Create('Choose a new output file');
  Options := DefaultCaptureOptions;
  Options.Backend := ParamStr(1);
  Options.AllowInput := False;
  Options.SeparateCursor := False;
  SetLength(IDs, ParamCount - 2);
  for I := 0 to High(IDs) do
    IDs[I] := StrToQWord(ParamStr(I + 3));
  Source := CreateNativeDisplayCaptureSet(Options, IDs);
  try
    Deadline := GetTickCount64 + 5000;
    repeat
      S := AcquireSample(Source, Sample);
      if S <> lsAgain then
        Break;
      Sleep(20);
    until GetTickCount64 >= Deadline;
    Require(S, 'Selected displays');
    SavePpm(FileName, Sample.Frame);
    WriteLn('Saved ', Length(Sample.Layout.Items), ' display(s), ', Sample.Frame.Info.Width, 'x',
      Sample.Frame.Info.Height, ' to ', FileName);
  finally
    Source.Close;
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

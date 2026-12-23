program capture_engine;

{$mode objfpc}{$H+}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.capture, lazdesk.desktop.worker,
  lazdesk.platform.native;

var
  Engine: TLdCaptureEngine;
  Options: array of TLdCaptureOptions;
  Sample: TLdCaptureSample;
  Stats: TLdDesktopWorkerStats;
  Backend: string;
  Deadline: QWord;
  I: Integer;
  Status: TLdStatus;
begin
  // Local view-only example; never connects to a peer or writes screen pixels.
  // Usage: capture_engine [backend] [monitor-index [monitor-index ...]]
  SetLength(Options,1);
  if ParamCount>1 then SetLength(Options,ParamCount-1);
  for I := 0 to High(Options) do
  begin
    Options[I] := DefaultCaptureOptions;
    if ParamCount>0 then Options[I].Backend := ParamStr(1);
    if ParamCount>1 then Options[I].Monitor := StrToInt(ParamStr(I+2));
    Options[I].FPS := 30;
    Options[I].MaxWidth := 1920;
    Options[I].MaxHeight := 1080;
  end;
  Engine := TLdCaptureEngine.Create;
  try
    Engine.Start(Options);
    Deadline := GetTickCount64+5000;
    repeat
      for I := 0 to Engine.Count-1 do
      begin
        Status := Engine.TryGetLatest(I,10,Sample);
        if Status=lsOk then
          WriteLn('source=',I,' seq=',Sample.Frame.Info.Sequence,' ',
            Sample.Frame.Info.Width,'x',Sample.Frame.Info.Height)
        else if not (Status in [lsAgain,lsSuspended]) then Require(Status,'Capture');
      end;
      Sleep(5);
    until GetTickCount64>=Deadline;
    for I := 0 to Engine.Count-1 do
      if Engine.Stats(I,Backend,Stats)=lsOk then
        WriteLn(Backend,' attempts=',Stats.CaptureAttempts,' samples=',Stats.CapturedSamples,
          ' superseded=',Stats.SupersededCaptures);
  finally
    Engine.Free;
  end;
end.

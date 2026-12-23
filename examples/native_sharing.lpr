program native_sharing;
{$mode objfpc}{$H+}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.capture, lazdesk.render, lazdesk.options,
  lazdesk.sharing, lazdesk.desktop.worker, lazdesk.platform.native;

var
  Sharing: TLdSharing;
  Config: TLdCaptureOptions;
  Preview: ILdFrameSink;
  Info: TLdCaptureInfo;
  Metrics: TLdDesktopWorkerStats;
  Deadline, LastPrint: QWord;
  I: Integer;
  Status: TLdStatus;
begin
  // Local preview, no network/recording/clipboard/control. The native
  // screen-capture permission and session guard remain active.
  Sharing := TLdSharing.Create;
  Preview := TLdLatestFrame.Create;
  try
    // No arguments: automatic correct backend, native producer follows demand.
    // Optional argument: explicitly choose gdi/dxgi/x11/wayland/sck.
    if ParamCount>0 then
    begin
      Config:=Sharing.NativeCaptureOptions;
      Config.Backend:=ParamStr(1);
      Config.FPS:=30; // native acquisition, independent of sharing FPS
      Config.MaxWidth:=1600;
      Config.MaxHeight:=900;
      Sharing.NativeCaptureOptions:=Config;
      Sharing.FPS:=10;
    end;
    Sharing.SetPreview(Preview);
    Sharing.Start;
    Deadline:=GetTickCount64+5000;
    LastPrint:=0;
    repeat
      Status:=Sharing.Step;
      if not (Status in [lsOk,lsAgain,lsSuspended]) then
        Require(Status,'Sharing Step');
      if GetTickCount64-LastPrint>=1000 then
      begin
        LastPrint:=GetTickCount64;
        Info:=Sharing.CaptureInfo;
        Metrics:=Sharing.WorkerMetrics;
        WriteLn(Sharing.CaptureBackend,': native ',Info.Frame.Width,'x',Info.Frame.Height,
          ', attempts=',Metrics.CaptureAttempts,', published sequence=',Info.Frame.Sequence);
        for I:=0 to High(Info.Sources) do
          WriteLn('  source ',Info.Sources[I].DisplayId,': observations=',
            Info.Sources[I].Observations,', conversions=',Info.Sources[I].Converted);
      end;
      Sleep(5);
    until GetTickCount64>=Deadline;
    Sharing.Stop;
  finally
    Sharing.Free;
    Preview:=nil;
  end;
end.

program LazDeskCaptureHelper;
{$mode objfpc}{$H+}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.platform.native;
begin
  try
    RunNativeCaptureHelper;
  except
    on E:Exception do begin
      WriteLn(StdErr,'Capture helper failed: ',E.ClassName);
      Halt(1);
    end;
  end;
end.

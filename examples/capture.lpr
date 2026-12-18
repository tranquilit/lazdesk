program capture;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.options, lazdesk.sharing, lazdesk.render,
  lazdesk.renderer.ppm, lazdesk.platform.native;

var
  S: TLdSharing;
  O: TLdOptions;
  L: TLdLatestFrame;
  Sink: ILdFrameSink;
  F: TLdFrame;
  D: QWord;
  Name: string;
  Status: TLdStatus;
begin
  O := DefaultOptions;
  if ParamStr(1) <> '' then O.Backend := ParamStr(1);
  if ParamStr(2) <> '' then O.Monitor := StrToInt(ParamStr(2));
  Name := ParamStr(3);
  if Name = '' then Name := 'capture.ppm';
  if FileExists(Name) then raise ELazDesk.Create('Choose a new output file');
  L := TLdLatestFrame.Create;
  Sink := L;
  S := TLdSharing.Create(O);
  try
    S.Start;
    S.SetPreview(Sink);
    D := GetTickCount64 + 5000;
    repeat
      Status := S.Step;
      if Status <> lsAgain then Require(Status,'Capture');
      if L.Snapshot(F) then Break;
      Sleep(10);
    until GetTickCount64 >= D;
    if not L.Snapshot(F) then raise ELazDesk.Create('No authorized frame');
    SavePpm(Name,F);
    WriteLn(F.Info.Width,'x',F.Info.Height,' -> ',Name);
  finally
    S.Free;
    Sink := nil;
  end;
end.

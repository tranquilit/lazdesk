program memory_session;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.options, lazdesk.capture, lazdesk.render,
  lazdesk.sharing, lazdesk.viewer, lazdesk.transport, lazdesk.transport.memory;

const
  /// Fixed credential only for this process-local synthetic demonstration.
  Token = 'local-demo-only-0123456789-abcdefgh';
var
  S: TLdSharing;
  V: TLdViewer;
  L: TLdLatestFrame;
  Sink: ILdFrameSink;
  A,B: ILdTransport;
  F: TLdFrame;
  D: QWord;
begin
  L := TLdLatestFrame.Create;
  Sink := L;
  S := TLdSharing.Create(CreateSyntheticCapture(320,180),DefaultOptions);
  V := TLdViewer.Create(Sink);
  try
    if ParamStr(1) <> '' then S.AuditDirectory := ParamStr(1);
    S.Start;
    CreateMemoryPair(A,B);
    S.AddPeer(A,Token,'process-local demo');
    V.Connect(B,Token);
    D := GetTickCount64+10000;
    repeat
      Require(S.Step,'Share');
      Require(V.Step,'View');
      if L.Snapshot(F) then Break;
      Sleep(5);
    until GetTickCount64 >= D;
    if not L.Snapshot(F) then raise ELazDesk.Create('No image received');
    WriteLn('Received ',F.Info.Width,'x',F.Info.Height);
    V.Disconnect;
    S.Stop;
  finally
    V.Free;
    S.Free;
    Sink := nil;
  end;
end.

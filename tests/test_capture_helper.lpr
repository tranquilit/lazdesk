program test_capture_helper;
{$mode objfpc}{$H+}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.capture, lazdesk.desktop, kvm_capture_isolated;
var O:TLdCaptureOptions; C:ILdCapture; S:ILdCaptureSample; Z:ILdCaptureSize;
  G:ILdDesktopGuard; Value:TLdCaptureSample; T:QWord; Failed:Boolean; Status:TLdStatus;
procedure Check(B:Boolean; const M:string);
begin if not B then raise Exception.Create(M); end;
begin
  // Runs with the separate MOCK helper installed beside this test, never a
  // desktop capture. Verify payload and bounded startup/acquisition errors.
  O:=DefaultCaptureOptions; O.Backend:='mock'; O.Isolated:=True;
  O.StartupTimeoutMs:=2000; O.OperationTimeoutMs:=300;
  O.Revocation:=CreateDesktopRevocation;
  C:=CreateIsolatedCapture(O);
  Check(Supports(C,ILdCaptureSample,S) and Supports(C,ILdCaptureSize,Z) and
    Supports(C,ILdDesktopGuard,G),'Missing helper contract');
  Require(S.NextSample(Value),'Helper sample');
  Check(ValidCaptureSample(Value) and (Value.Frame.Pixels[1]=#42) and
    (Length(Value.Sources)=1),'Helper payload not preserved');
  Require(Z.SetCaptureSize(32,24),'Helper resize');
  Require(S.NextSample(Value),'Resized sample');
  Check((Value.Frame.Info.Width=32) and (Value.DesktopRevision=2),'Stale helper geometry');
  O.Revocation.Revoke('test revoke');
  Check(G.CheckAccess=lsDenied,'Revoked helper still accessible');
  C.Close; S:=nil; Z:=nil; G:=nil; C:=nil;
  O.Revocation:=CreateDesktopRevocation; O.Monitor:=1;
  C:=CreateIsolatedCapture(O); Check(Supports(C,ILdCaptureSample,S),'Helper sample interface');
  T:=GetTickCount64; Status:=S.NextSample(Value);
  Check((Status=lsFailed) and (GetTickCount64-T<2500) and
    (Value.Frame.Pixels=''),'Stalled helper did not fail within deadline');
  C.Close; S:=nil; C:=nil;
  O.Monitor:=2; O.StartupTimeoutMs:=1000; T:=GetTickCount64; Failed:=False;
  try C:=CreateIsolatedCapture(O); except on E:Exception do Failed:=True; end;
  Check(Failed and (GetTickCount64-T<3000),'Stalled helper startup did not fail within deadline');
  C:=nil;
  WriteLn('PASS: private helper IPC, resize, revocation and stalled operations');
end.

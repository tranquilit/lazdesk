program mock_capture_helper;
{$mode objfpc}{$H+}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.capture, lazdesk.desktop, lazdesk.desktop.worker,
  kvm_capture_isolated;
type
  TMock = class(TInterfacedObject,ILdCapture,ILdDesktopGuard,ILdDesktopRevision,
    ILdCaptureSample,ILdCaptureSize,ILdCaptureActivity)
  private
    W,H,Mode:Integer;
    Seq,Rev:QWord;
  public
    constructor Create(const O:TLdCaptureOptions);
    function Backend:string;
    function Capabilities:TLdCapabilities;
    function CheckAccess:TLdStatus;
    function Revision:QWord;
    function Next(out F:TLdFrame):TLdStatus;
    function NextSample(out S:TLdCaptureSample):TLdStatus;
    function SetActivity(FPS:Integer):TLdStatus;
    function SetCaptureSize(MaxWidth,MaxHeight:Integer):TLdStatus;
    procedure Close;
  end;
constructor TMock.Create(const O:TLdCaptureOptions);
begin
  inherited Create;
  W:=64; H:=48; Rev:=1; Mode:=O.Monitor;
  if Mode=2 then Sleep(5000);
end;
function TMock.Backend:string; begin Result:='mock'; end;
function TMock.Capabilities:TLdCapabilities; begin Result:=[capCapture]; end;
function TMock.CheckAccess:TLdStatus; begin Result:=lsOk; end;
function TMock.Revision:QWord; begin Result:=Rev; end;
function TMock.Next(out F:TLdFrame):TLdStatus;
begin
  if Mode=1 then Sleep(5000);
  Inc(Seq); F:=NewFrame(W,H,pfRGB24,Seq,GetTickCount64);
  F.Pixels[1]:=#42; Result:=lsOk;
end;
function TMock.NextSample(out S:TLdCaptureSample):TLdStatus;
begin
  S:=Default(TLdCaptureSample); Result:=Next(S.Frame);
  S.Layout:=SurfaceLayout(W,H); S.DesktopRevision:=Rev;
  S.SourceGeneration:=Rev; S.NativeSequence:=Seq;
  S.NewNativeImage:=True;
  SetLength(S.Sources,1); S.Sources[0].DisplayId:=7;
  S.Sources[0].Width:=W; S.Sources[0].Height:=H; S.Sources[0].Observations:=Seq;
end;
function TMock.SetActivity(FPS:Integer):TLdStatus;
begin Result:=lsOk; end;
function TMock.SetCaptureSize(MaxWidth,MaxHeight:Integer):TLdStatus;
begin W:=MaxWidth; H:=MaxHeight; Inc(Rev); Result:=lsOk; end;
procedure TMock.Close; begin end;
procedure Factory(const O:TLdCaptureOptions; NeedClipboard:Boolean; out Services:TLdDesktopServices);
begin Services:=Default(TLdDesktopServices); Services.Capture:=TMock.Create(O); end;
begin RunIsolatedHelper(@Factory); end.

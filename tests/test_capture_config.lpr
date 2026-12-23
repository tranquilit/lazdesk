program test_capture_config;
{$mode objfpc}{$H+}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.options, lazdesk.capture, lazdesk.desktop,
  lazdesk.desktop.worker, lazdesk.sharing, lazdesk.render;

type
  TSource=class(TInterfacedObject,ILdCapture,ILdCaptureSample,ILdDesktopGuard,
    ILdDesktopRevision,ILdCaptureActivity,ILdCaptureSize)
  private
    W,H:Integer; Seq,Rev:QWord; Closed:Boolean;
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
var Opened:TLdCaptureOptions; FailAcquisition:Boolean;
constructor TSource.Create(const O:TLdCaptureOptions);
begin inherited Create; W:=O.MaxWidth; H:=O.MaxHeight; Rev:=1; end;
function TSource.Backend:string; begin Result:='test-native'; end;
function TSource.Capabilities:TLdCapabilities; begin Result:=[capCapture]; end;
function TSource.CheckAccess:TLdStatus; begin if Closed then Result:=lsClosed else Result:=lsOk; end;
function TSource.Revision:QWord; begin Result:=Rev; end;
function TSource.Next(out F:TLdFrame):TLdStatus;
begin Inc(Seq); F:=NewFrame(W,H,pfRGB24,Seq,GetTickCount64); Result:=lsOk; end;
function TSource.NextSample(out S:TLdCaptureSample):TLdStatus;
begin
  S:=Default(TLdCaptureSample);
  if FailAcquisition then Exit(lsFailed);
  Result:=Next(S.Frame);
  S.Layout:=SurfaceLayout(W,H); S.DesktopRevision:=Rev; S.SourceGeneration:=Rev;
  S.NativeSequence:=Seq; S.NativeDamageKnown:=True; S.NativeDamageCount:=2;
  SetLength(S.Sources,1); S.Sources[0].DisplayId:=123;
  S.Sources[0].Width:=W; S.Sources[0].Height:=H; S.Sources[0].Observations:=Seq;
end;
function TSource.SetActivity(FPS:Integer):TLdStatus;
begin Result:=lsOk; end;
function TSource.SetCaptureSize(MaxWidth,MaxHeight:Integer):TLdStatus;
begin W:=MaxWidth; H:=MaxHeight; Inc(Rev); Result:=lsOk; end;
procedure TSource.Close; begin Closed:=True; end;
procedure NativeFactory(const O:TLdCaptureOptions; NeedClipboard:Boolean; out S:TLdDesktopServices);
begin
  Opened:=O; S:=Default(TLdDesktopServices); S.Capture:=TSource.Create(O);
end;
procedure OpenFactory(const O:TLdCaptureOptions; NeedClipboard:Boolean; out S:TLdDesktopServices);
begin S:=Default(TLdDesktopServices); S.Capture:=CreateDesktopWorker(O,@NativeFactory,NeedClipboard,False); end;
procedure Check(B:Boolean; const Msg:string);
begin if not B then raise Exception.Create(Msg); end;
procedure Pump(S:TLdSharing; W:Integer);
var T:QWord; C:TLdCaptureInfo; R:TLdStatus;
begin
  T:=GetTickCount64+4000;
  repeat
    R:=S.Step;
    Check(R in [lsOk,lsAgain],'Step failure: '+StatusText(R));
    C:=S.CaptureInfo;
    if (C.Frame.Width=W) and C.NativeDamageKnown and (Length(C.Sources)=1) then
    begin
      Check((C.Sources[0].DisplayId=123) and (C.Sources[0].Width=Cardinal(W)),
        'Per-source metadata lost in worker or sharing');
      Exit;
    end;
    Sleep(4);
  until GetTickCount64>=T;
  raise Exception.Create('Capture metadata timed out');
end;
var
  S:TLdSharing; C:TLdCaptureOptions; Sink:ILdFrameSink;
  P,Q:TLdFrame; Damage:TLdFrameDamage;
  Config:TLdOptions; T:QWord; M:TLdDesktopWorkerStats; Info:TLdCaptureInfo;
begin
  // Exact damage cannot under-report a changed pixel, even after skipped images.
  P:=NewFrame(128,128,pfRGB24,1,1); Q:=P; Q.Info.Sequence:=3;
  UniqueString(Q.Pixels); Q.Pixels[1]:=#1;
  Damage:=CompareCaptureDamage(P,Q);
  Check((Damage.Kind=dkRegions) and (Damage.BaseSequence=1) and
    (Length(Damage.Areas)=1) and ValidDamage(Damage,Q.Info) and
    (Damage.Areas[0].X=0) and (Damage.Areas[0].Y=0),'Exact pixel damage');
  Q:=P; Q.Info.Sequence:=4;
  Damage:=CompareCaptureDamage(P,Q); Check(Damage.Kind=dkUnchanged,'Unchanged damage');
  C:=DefaultCaptureOptions; C.PortalMultiple:=True; C.Backend:='gdi';
  Check(not ValidCaptureOptions(C),'Non-portal multi-screen refused');
  C.Backend:='wayland'; C.AllowInput:=True;
  Check(not ValidCaptureOptions(C),'Multi-stream input refused');

  RegisterDesktopFactory(@OpenFactory);
  S:=TLdSharing.Create;
  Sink:=TLdLatestFrame.Create;
  try
    Require(S.SetNativeCaptureSize(160,120),'Pre-start native size');
    C:=S.NativeCaptureOptions;
    Check(C.MaxWidth=160,'Pre-start size not stored');
    Check(C.FPS=0,'Default sharing should follow demand');
    C.Backend:='test-native'; C.FPS:=40; C.Monitor:=2; C.MaxWidth:=128; C.MaxHeight:=96;
    C.ExpectedNativeID:=123; C.FastScaling:=True;
    S.NativeCaptureOptions:=C;
    Config:=S.Options; Config.FPS:=5; Config.Monitor:=-1; S.Configure(Config);
    S.Start;
    Check((Opened.Backend='test-native') and (Opened.FPS=40) and
      (Opened.Monitor=2) and (Opened.ExpectedNativeID=123) and Opened.FastScaling and
      (Opened.Revocation<>nil) and not Opened.AllowInput,'Native options were overwritten');
    S.SetPreview(Sink);
    Pump(S,128);
    T:=GetTickCount64+350;
    while GetTickCount64<T do begin S.Step; Sleep(5); end;
    M:=S.WorkerMetrics;
    Check(M.CaptureAttempts>=5,'Native cadence incorrectly follows 5 FPS sharing');
    Require(S.SetNativeCaptureSize(64,48),'Native resize');
    C:=S.NativeCaptureOptions; Check(C.MaxWidth=64,'Resize not persisted');
    Pump(S,64);
    Require(S.SetNativeCaptureRate(20),'Native cadence update');
    C:=S.NativeCaptureOptions; Check(C.FPS=20,'FPS not persisted');
    Require(S.SetNativeCaptureRate(0),'Follow demand');
    // A short acquisition outage recovers, a persistent one is terminal.
    FailAcquisition:=True; T:=GetTickCount64+700;
    while GetTickCount64<T do
    begin Check(S.Step in [lsOk,lsAgain],'Short outage ended sharing'); Sleep(5); end;
    FailAcquisition:=False; Pump(S,64);
    FailAcquisition:=True; T:=GetTickCount64;
    while S.Status=lssRunning do
    begin
      S.Step; Sleep(5);
      Check(GetTickCount64-T<9000,'Persistent outage never reported');
    end;
    Check((S.Status=lssFailed) and (GetTickCount64-T>=4000),'Unexpected outage result');
    FailAcquisition:=False;
    Info:=S.CaptureInfo; Check(Info.Frame.Sequence=0,'Stopped metadata retained');
  finally S.Free; Sink:=nil; end;
  WriteLn('PASS: capture options, independent cadence, metadata, damage and resize');
end.

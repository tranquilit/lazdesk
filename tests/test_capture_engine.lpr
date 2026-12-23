program test_capture_engine;

{$mode objfpc}{$H+}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.capture, lazdesk.desktop, lazdesk.desktop.worker;

type
  TSource = class(TInterfacedObject, ILdCapture, ILdCaptureSample, ILdDesktopGuard,
    ILdDesktopRevision, ILdCaptureSize, ILdCaptureActivity)
  private
    FId, W,H: Integer;
    Seq, Rev: QWord;
    Closed: Boolean;
  public
    constructor Create(ID: Integer);
    function CheckAccess: TLdStatus;
    function Revision: QWord;
    function Next(out Frame: TLdFrame): TLdStatus;
    function NextSample(out Sample: TLdCaptureSample): TLdStatus;
    function Backend: string;
    function Capabilities: TLdCapabilities;
    function SetActivity(FPS: Integer): TLdStatus;
    function SetCaptureSize(MaxWidth,MaxHeight: Integer): TLdStatus;
    procedure Close;
  end;

constructor TSource.Create(ID: Integer);
begin
  inherited Create;
  FId := ID; W := 64; H := 48; Rev := 1;
end;

function TSource.CheckAccess: TLdStatus;
begin
  if Closed then Exit(lsClosed);
  Result := lsOk;
end;

function TSource.Revision: QWord;
begin
  Result := Rev;
end;

function TSource.Next(out Frame: TLdFrame): TLdStatus;
begin
  Inc(Seq);
  Frame := NewFrame(W,H,pfRGB24,Seq,GetTickCount64);
  Frame.Pixels[1] := AnsiChar(FId+1);
  Result := lsOk;
end;

function TSource.NextSample(out Sample: TLdCaptureSample): TLdStatus;
begin
  Sample := Default(TLdCaptureSample);
  Result := Next(Sample.Frame);
  Sample.Layout := SurfaceLayout(W,H);
  Sample.DesktopRevision := Rev;
  Sample.SourceGeneration := Rev;
  Sample.NativeSequence := Seq;
  Sample.NativeTimeNs := Seq*1000000;
  Sample.NewNativeImage := True;
end;

function TSource.Backend: string;
begin
  Result := 'sim'+IntToStr(FId);
end;

function TSource.Capabilities: TLdCapabilities;
begin
  Result := [capCapture,capMultiInstance];
end;

function TSource.SetActivity(FPS: Integer): TLdStatus;
begin
  Result := lsOk;
end;

function TSource.SetCaptureSize(MaxWidth,MaxHeight: Integer): TLdStatus;
begin
  if (MaxWidth < 1) or (MaxHeight < 1) then Exit(lsInvalid);
  W := MaxWidth; H := MaxHeight; Inc(Rev);
  Result := lsOk;
end;

procedure TSource.Close;
begin
  Closed := True;
end;

procedure Factory(const O: TLdCaptureOptions; Clipboard: Boolean; out S: TLdDesktopServices);
begin
  S := Default(TLdDesktopServices);
  S.Capture := TSource.Create(O.Monitor);
end;

procedure WorkerFactory(const O: TLdCaptureOptions; Clipboard: Boolean; out S: TLdDesktopServices);
begin
  S := Default(TLdDesktopServices);
  S.Capture := CreateDesktopWorker(O,@Factory,False,False);
end;

procedure Check(OK: Boolean; const Msg: string);
begin
  if not OK then raise Exception.Create(Msg);
end;

function WaitSample(E: TLdCaptureEngine; I: Integer): TLdCaptureSample;
var
  T: QWord;
  S: TLdStatus;
begin
  T := GetTickCount64+2000;
  repeat
    S := E.TryGetLatest(I,60,Result);
    if S = lsOk then Exit;
    Check(S in [lsAgain,lsSuspended], 'Unexpected sample status: '+StatusText(S));
    Sleep(2);
  until GetTickCount64>=T;
  raise Exception.Create('Sample deadline exceeded');
end;

var
  E: TLdCaptureEngine;
  O: array[0..1] of TLdCaptureOptions;
  A,B: TLdCaptureSample;
  V: TLdDesktopWorkerStats;
  Backend: string;
  Previous: QWord;
begin
  RegisterDesktopFactory(@WorkerFactory);
  E := TLdCaptureEngine.Create;
  try
    O[0] := DefaultCaptureOptions; O[0].FPS := 30;
    O[1] := O[0]; O[1].Monitor := 1;
    E.Start(O);
    Sleep(250); // no consumer, but both workers must acquire
    Require(E.Stats(0,Backend,V),'Stats');
    Check((Backend='sim0') and (V.CaptureAttempts>=3),'Autonomy');
    Require(E.Stats(1,Backend,V),'Stats');
    Check((Backend='sim1') and (V.CaptureAttempts>=3),'Second source');
    A := WaitSample(E,0); B := WaitSample(E,1);
    Check((A.Frame.Pixels[1]<>B.Frame.Pixels[1]) and (A.NativeSequence>0) and
      (A.NativeTimeNs>0) and (A.PublishedAtMs>0),'Source isolation or metadata');
    Require(E.SetSize(0,32,24),'Resize');
    A := WaitSample(E,0);
    Check((A.Frame.Info.Width=32) and (A.DesktopRevision=2) and
      (A.SourceGeneration=2),'Stale geometry');
    B := WaitSample(E,1);
    Check(B.Frame.Info.Width=64,'Resize altered another source');
    E.Pause;
    Sleep(100);
    Require(E.Stats(0,Backend,V),'Stats');
    Previous := V.CaptureAttempts;
    Sleep(120);
    Require(E.Stats(0,Backend,V),'Stats');
    Check(Previous=V.CaptureAttempts,'Acquisition while paused');
    Check(E.TryGetLatest(0,60,A)<>lsOk,'Publication while paused');
    E.Resume;
    A := WaitSample(E,0);
    E.Revocation.Revoke('unit-test');
    Sleep(100);
    Check(E.TryGetLatest(0,60,A)=lsDenied,'Revoked source 0 leaked');
    Check(E.TryGetLatest(1,60,B)=lsDenied,'Revoked source 1 leaked');
    Require(E.Stats(0,Backend,V),'Stats');
    Previous := V.CaptureAttempts;
    Sleep(100);
    Require(E.Stats(0,Backend,V),'Stats');
    Check(V.CaptureAttempts=Previous,'Acquisition after revocation without owner Step');
    WriteLn('PASS: independent workers, metadata, size, pause/resume and revocation');
  finally
    E.Free;
  end;
end.

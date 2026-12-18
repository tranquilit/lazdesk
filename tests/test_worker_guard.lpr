program test_worker_guard;

{$mode objfpc}{$H+}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, SyncObjs, lazdesk.core, lazdesk.options, lazdesk.sharing, lazdesk.render,
  lazdesk.capture, lazdesk.desktop, lazdesk.desktop.worker;

type
  TSlowCapture = class(TInterfacedObject, ILdCapture, ILdDesktopGuard)
    function CheckAccess: TLdStatus;
    function Next(out Frame: TLdFrame): TLdStatus;
    function Backend: string;
    function Capabilities: TLdCapabilities;
    procedure Close;
  end;

var
  Entered, Gate: TEvent;
  GuardState: LongInt;

function TSlowCapture.CheckAccess: TLdStatus;
begin
  Result := TLdStatus(InterlockedCompareExchange(GuardState,0,0));
end;

function TSlowCapture.Next(out Frame: TLdFrame): TLdStatus;
begin
  Frame := Default(TLdFrame);
  Entered.SetEvent;
  if Gate.WaitFor(3000) <> wrSignaled then Exit(lsFailed);
  Frame := NewFrame(64,64,pfRGB24,1,0);
  Result := lsOk;
end;

function TSlowCapture.Backend: string;
begin
  Result := 'sim';
end;

function TSlowCapture.Capabilities: TLdCapabilities;
begin
  Result := [];
end;

procedure TSlowCapture.Close;
begin
end;

procedure CreateSim(const Options: TLdCaptureOptions; NeedClipboard: Boolean;
  out Services: TLdDesktopServices);
begin
  Services := Default(TLdDesktopServices);
  Services.Capture := TSlowCapture.Create;
end;

procedure Check(OK: Boolean; const Reason: string);
begin
  if not OK then raise Exception.Create(Reason);
end;

var
  Sharing: TLdSharing;
  C: ILdCapture;
  Drive: ILdCaptureDrive;
  W: ILdDesktopWorkerMetrics;
  Before: QWord;
  Latest: TLdLatestFrame;
  Frame: TLdFrame;
  Started: QWord;
  I: Integer;
begin
  Entered := TEvent.Create(nil, True, False, '');
  Gate := TEvent.Create(nil, True, False, '');
  InterlockedExchange(GuardState, Ord(lsOk));
  // The continuous driver must acquire independently of both Next and Step.
  Gate.SetEvent;
  C := CreateDesktopWorker(DefaultCaptureOptions, @CreateSim, False, False);
  Check(Supports(C,ILdCaptureDrive,Drive) and Supports(C,ILdDesktopWorkerMetrics,W),'No continuous driver');
  Drive.SetCaptureRate(60);
  Sleep(180);
  Check((W.WorkerStats.CaptureTime.Count>=4) and (W.WorkerStats.SupersededCaptures>=3),
    'Capture waited for owner polling');
  Require(C.Next(Frame),'Latest autonomous capture');
  Drive.SetCaptureRate(0);
  Sleep(40);
  Before := W.WorkerStats.CaptureTime.Count;
  Sleep(80);
  Check(W.WorkerStats.CaptureTime.Count=Before,'Capture after stop demand');
  C.Close;
  Drive := nil; W := nil; C := nil;
  Gate.ResetEvent;
  Entered.ResetEvent;
  C := CreateDesktopWorker(DefaultCaptureOptions, @CreateSim, False, False);
  Sharing := TLdSharing.Create(C,DefaultOptions);
  try
    Latest := TLdLatestFrame.Create;
    Sharing.SetPreview(Latest);
    Sharing.Start;
    Require(Sharing.Step, 'queue capture');
    Check(Entered.WaitFor(2000) = wrSignaled, 'No capture');
    Sleep(130);
    Started := GetTickCount64;
    for I := 1 to 10 do Check(Sharing.Step = lsAgain, 'Stale guard was reused');
    Check((Sharing.WorkerMetrics.GuardPolls = 11) and
      (Sharing.WorkerMetrics.GuardRefreshes = 0), 'Extra refresh or poll');
    Check(GetTickCount64-Started < 1000, 'Guard waited on blocked capture');
    WriteLn('10 Step calls with blocked capture in ', GetTickCount64-Started, ' ms');
    InterlockedExchange(GuardState, Ord(lsSuspended));
    Gate.SetEvent;
    Started := GetTickCount64;
    repeat
      Check(Sharing.Step in [lsAgain, lsOk], 'Worker suspension became terminal');
      Sleep(2);
    until (Sharing.Status = lssSuspended) or (GetTickCount64-Started > 1500);
    Check((Sharing.Status = lssSuspended) and not Latest.Snapshot(Frame),
      'Capture was published after loss');
    InterlockedExchange(GuardState, Ord(lsOk));
    Started := GetTickCount64;
    repeat
      Check(Sharing.Step in [lsAgain, lsOk], 'Failed resume');
      Sleep(2);
    until Latest.Snapshot(Frame) or (GetTickCount64-Started > 1500);
    Check((Sharing.Status = lssRunning) and Latest.Snapshot(Frame), 'No resumed frame');
    Check(Sharing.WorkerMetrics.GuardRefreshes <= 3, 'Excessive refresh rate');
    WriteLn('PASS: asynchronous guard expiry, suspension and verified return');
  finally
    Gate.SetEvent;
    Sharing.Free;
    C := nil;
    Gate.Free;
    Entered.Free;
  end;
end.

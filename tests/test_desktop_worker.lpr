program test_desktop_worker;

{$mode objfpc}{$H+}

// Access transaction of the native worker, with a source controlled by the test.

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, SyncObjs, lazdesk.core, lazdesk.capture, lazdesk.desktop,
  lazdesk.desktop.worker;

type
  TSource = class(TInterfacedObject, ILdCapture, ILdCaptureSample, ILdGuardedCapture,
    ILdDesktopGuard, ILdDesktopRevision)
    function CheckAccess: TLdStatus;
    function Revision: QWord;
    function OwnsAccessChecks: Boolean;
    function Next(out Frame: TLdFrame): TLdStatus;
    function NextSample(out Sample: TLdCaptureSample): TLdStatus;
    function Backend: string;
    function Capabilities: TLdCapabilities;
    procedure Close;
  end;

var
  Owned: Boolean;
  // Shared with the worker threads: use Interlocked access only.
  Access, Checks, ChecksBefore, Changed, Sequence, OnCapture: LongInt;

procedure Check(OK: Boolean; const Reason: string);
begin
  if not OK then
    raise Exception.Create(Reason);
end;

function TSource.CheckAccess: TLdStatus;
begin
  InterlockedIncrement(Checks);
  Result := TLdStatus(InterlockedExchangeAdd(Access, 0));
end;

function TSource.Revision: QWord;
begin
  Result := 1 + InterlockedExchangeAdd(Changed, 0);
end;

function TSource.OwnsAccessChecks: Boolean;
begin
  Result := Owned;
end;

function TSource.Next(out Frame: TLdFrame): TLdStatus;
var
  Sample: TLdCaptureSample;
begin
  Result := NextSample(Sample);
  Frame := Sample.Frame;
end;

function TSource.NextSample(out Sample: TLdCaptureSample): TLdStatus;
begin
  InterlockedExchange(ChecksBefore, InterlockedExchangeAdd(Checks, 0));
  Sample := Default(TLdCaptureSample);
  Sample.Frame := NewFrame(16, 16, pfRGB24, InterlockedIncrement(Sequence), 0);
  Sample.Layout := SurfaceLayout(16, 16);
  Sample.DesktopRevision := Revision;
  case InterlockedExchange(OnCapture, 0) of
    1: InterlockedExchange(Access, Ord(lsDenied));  // lost while capturing
    2: InterlockedIncrement(Changed);               // geometry changed meanwhile
  end;
  Result := lsOk;
end;

function TSource.Backend: string;
begin
  Result := 'sim';
end;

function TSource.Capabilities: TLdCapabilities;
begin
  Result := [capCapture];
end;

procedure TSource.Close;
begin
end;

procedure Factory(const Options: TLdCaptureOptions; NeedClipboard: Boolean;
  out Services: TLdDesktopServices);
begin
  Services := Default(TLdDesktopServices);
  Services.Capture := TSource.Create;
end;

function Open: ILdCapture;
begin
  InterlockedExchange(Access, Ord(lsOk));
  InterlockedExchange(OnCapture, 0);
  Result := CreateDesktopWorker(DefaultCaptureOptions, @Factory, False, False);
end;

// Request one frame and return the first result which is not lsAgain.
function Capture(const C: ILdCapture): TLdStatus;
var
  Frame: TLdFrame;
  Poll: ILdDesktopPoll;
  Deadline: QWord;
begin
  Check(Supports(C, ILdDesktopPoll, Poll), 'Poll');
  Deadline := GetTickCount64 + 1500;
  repeat
    Poll.PollAccess;
    Result := C.Next(Frame);
    Sleep(1);
  until (Result <> lsAgain) or (GetTickCount64 > Deadline);
end;

procedure TestTransaction(SourceOwned: Boolean);
var
  C: ILdCapture;
  Metrics: ILdDesktopWorkerMetrics;
  Before: LongInt;
begin
  Owned := SourceOwned;
  C := Open;
  Check(Supports(C, ILdDesktopWorkerMetrics, Metrics), 'Metrics');
  Before := InterlockedExchangeAdd(Checks, 0);
  Require(Capture(C), 'First capture');
  // Creation has just checked access: only the transaction adds decisions.
  if SourceOwned then
    Check(ChecksBefore = Before, 'Access was checked twice before the acquisition')
  else
    Check(ChecksBefore = Before + 1, 'Access was not checked before the acquisition');
  Check(InterlockedExchangeAdd(Checks, 0) > ChecksBefore, 'No decision before publication');

  InterlockedExchange(OnCapture, 2);
  Require(Capture(C), 'Capture after a geometry change');
  Check(Metrics.WorkerStats.NoFrameResults > 0, 'Superseded pixels were published');

  InterlockedExchange(OnCapture, 1);
  Check(Capture(C) = lsDenied, 'Pixels captured during a loss of access were published');
  C.Close;
end;

begin
  TestTransaction(False);
  TestTransaction(True);
  WriteLn('PASS: one access transaction per capture, owned by the source or by the worker');
end.

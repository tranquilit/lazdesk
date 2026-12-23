program test_desktop_worker;

{$mode objfpc}{$H+}

// Access transaction of the native worker, with a source controlled by the test.

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.capture, lazdesk.clipboard, lazdesk.desktop,
  lazdesk.input, lazdesk.desktop.worker;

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

  TInput = class(TInterfacedObject, ILdInputInjector)
    destructor Destroy; override;
    function Inject(const E: TLdInputEvent): TLdStatus;
    procedure ReleaseAll;
  end;

  TInteraction = class(TInterfacedObject, ILdDesktopInteraction)
    procedure OpenInteraction(NeedClipboard: Boolean; out Input: ILdInputInjector;
      out Clipboard: ILdClipboard);
    function CheckInteraction(out Revision: QWord): TLdStatus;
  end;

const
  SlowCaptureMs = 300;

var
  Owned, Parallel: Boolean;
  Capturing, Injected, Overlapped, Released, InputClosed, WrongOrder: LongInt;
  CaptureThread, InputThread: TThreadID;
  // Shared with the worker threads: use Interlocked access only.
  Access, Checks, ChecksBefore, Changed, Sequence, OnCapture, NewPixels: LongInt;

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
  CaptureThread := GetCurrentThreadId;
  if Parallel then
  begin
    InterlockedExchange(Capturing, 1);
    Sleep(SlowCaptureMs);
    InterlockedExchange(Capturing, 0);
  end;
  InterlockedExchange(ChecksBefore, InterlockedExchangeAdd(Checks, 0));
  Sample := Default(TLdCaptureSample);
  Sample.Frame := NewFrame(16, 16, pfRGB24, InterlockedIncrement(Sequence), 0);
  Sample.Layout := SurfaceLayout(16, 16);
  Sample.DesktopRevision := Revision;
  Sample.NewNativeImage := InterlockedExchange(NewPixels, 0) <> 0;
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
  if Parallel and (InterlockedExchangeAdd(InputClosed, 0) = 0) then
    InterlockedExchange(WrongOrder, 1);
end;

destructor TInput.Destroy;
begin
  if GetCurrentThreadId <> InputThread then
    InterlockedExchange(WrongOrder, 1);
  InterlockedExchange(InputClosed, 1);
  inherited Destroy;
end;

function TInput.Inject(const E: TLdInputEvent): TLdStatus;
begin
  InterlockedIncrement(Injected);
  if InterlockedExchangeAdd(Capturing, 0) <> 0 then
    InterlockedIncrement(Overlapped);
  Result := lsOk;
end;

procedure TInput.ReleaseAll;
begin
  InterlockedIncrement(Released);
end;

procedure TInteraction.OpenInteraction(NeedClipboard: Boolean; out Input: ILdInputInjector;
  out Clipboard: ILdClipboard);
begin
  InputThread := GetCurrentThreadId;
  Input := TInput.Create;
  Clipboard := nil;
end;

function TInteraction.CheckInteraction(out Revision: QWord): TLdStatus;
begin
  Revision := 1 + InterlockedExchangeAdd(Changed, 0);
  Result := TLdStatus(InterlockedExchangeAdd(Access, 0));
end;

procedure Factory(const Options: TLdCaptureOptions; NeedClipboard: Boolean;
  out Services: TLdDesktopServices);
begin
  Services := Default(TLdDesktopServices);
  Services.Capture := TSource.Create;
  if Parallel then
    Services.Interaction := TInteraction.Create;
end;

function Open: ILdCapture;
var
  Options: TLdCaptureOptions;
begin
  Options := DefaultCaptureOptions;
  Options.AllowInput := Parallel;
  InterlockedExchange(Access, Ord(lsOk));
  InterlockedExchange(OnCapture, 0);
  Result := CreateDesktopWorker(Options, @Factory, False, False);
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

// The mailbox keeps the latest image only. Pixels the consumer has never seen
// must be reported as new even when identical captures replaced them.
procedure TestSuperseded;
var
  C: ILdCapture;
  Drive: ILdCaptureDrive;
  Samples: ILdCaptureSample;
  Poll: ILdDesktopPoll;
  Before: LongInt;

  function Latest: TLdCaptureSample;
  var
    Status: TLdStatus;
    Deadline: QWord;
  begin
    Deadline := GetTickCount64 + 1500;
    repeat
      Poll.PollAccess;
      Status := Samples.NextSample(Result);
      Sleep(1);
    until (Status = lsOk) or (GetTickCount64 > Deadline);
    Require(Status, 'Latest sample');
  end;

begin
  C := Open;
  Check(Supports(C, ILdCaptureDrive, Drive) and Supports(C, ILdCaptureSample, Samples) and
    Supports(C, ILdDesktopPoll, Poll), 'Autonomous worker');
  Drive.SetCaptureRate(60);
  Latest;
  InterlockedExchange(NewPixels, 1);
  Before := InterlockedExchangeAdd(Sequence, 0);
  while InterlockedExchangeAdd(Sequence, 0) < Before + 4 do
    Sleep(2);
  Check(Latest.NewNativeImage, 'New pixels were hidden by a later identical capture');
  Check(not Latest.NewNativeImage, 'The same pixels were reported as new twice');
  C.Close;
end;

procedure TestInteraction;
var
  C: ILdCapture;
  Drive: ILdCaptureDrive;
  Input: ILdInputInjector;
  Poll: ILdDesktopPoll;
  E: TLdInputEvent;
  I: Integer;
  Started, Worst: QWord;
begin
  Parallel := True;
  C := Open;
  Check(Supports(C, ILdCaptureDrive, Drive) and Supports(C, ILdInputInjector, Input) and
    Supports(C, ILdDesktopPoll, Poll), 'Interactive worker');
  Drive.SetCaptureRate(60);
  E := Default(TLdInputEvent);
  E.Kind := ikMove;
  Worst := 0;
  for I := 1 to 50 do
  begin
    Started := GetTickCount64;
    Require(Input.Inject(E), 'Input during a capture');
    Started := GetTickCount64 - Started;
    if Started > Worst then
      Worst := Started;
    Sleep(10);
  end;
  Check((Injected = 50) and (Overlapped > 25), 'Captures and input did not overlap');
  Check(Worst < SlowCaptureMs div 2, 'Input waited for the capture');
  Check(InputThread <> CaptureThread, 'Input ran on the capture thread');

  // Coordinates of a previous geometry are still refused.
  InterlockedIncrement(Changed);
  Check(Input.Inject(E) = lsAgain, 'Stale coordinates were injected');
  // A loss of access is final and seen by the owner without any new capture.
  InterlockedExchange(Access, Ord(lsDenied));
  Check(Input.Inject(E) = lsDenied, 'Input after a loss of access');
  Started := GetTickCount64;
  while (Poll.PollAccess <> lsDenied) and (GetTickCount64 - Started < 2000) do
    Sleep(2);
  Check(Poll.PollAccess = lsDenied, 'Loss of access was not published');
  Check(Injected = 50, 'Refused input reached the desktop');
  Input := nil;
  C.Close;
  Check(Released = 0, 'Input was sent to a denied desktop');
  Check(WrongOrder = 0, 'Input outlived the capture or its own thread');

  C := nil;
  InterlockedExchange(InputClosed, 0);
  C := Open;
  C.Close;
  Check((Released = 1) and (WrongOrder = 0), 'Held input was not released on close');
end;

begin
  TestTransaction(False);
  TestTransaction(True);
  WriteLn('PASS: one access transaction per capture, owned by the source or by the worker');
  TestSuperseded;
  WriteLn('PASS: new pixels survive the latest-image mailbox');
  TestInteraction;
  WriteLn('PASS: input beside a slow capture, stale coordinates, loss and shutdown order');
end.

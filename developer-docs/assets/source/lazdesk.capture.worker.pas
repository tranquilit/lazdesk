unit lazdesk.capture.worker;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  lazdesk.capture;

/// Standalone, request-driven capture. Factory, Next and Close all execute
// on one worker thread. Next on the owner thread is nonblocking: lsAgain
// while a request is pending. At most one frame is retained by the worker.
// No native context, guard, cursor or input interface crosses this boundary.
// Use for local capture/pipelines or synthetic remote tests. A native remote
// server must keep the shared desktop context on its owner thread for now.
function CreateThreadedCapture(const Options: TLdCaptureOptions): ILdCapture;

implementation

uses
  Classes,
  SysUtils,
  SyncObjs,
  lazdesk.core;

type
  TLdCaptureJobState = (cjsIdle, cjsQueued, cjsRunning, cjsDone);

  TLdCaptureThread = class(TThread)
  private
    fOptions: TLdCaptureOptions;
    fLock: TRTLCriticalSection;
    fWake, fReady: TEvent;
    fCaptureStarted: Boolean;
    fState: TLdCaptureJobState;
    fFrame: TLdFrame;
    fStatus: TLdStatus;
    fError, fBackend: string;
    fCapabilities: TLdCapabilities;
  protected
    procedure Execute; override;
  public
    constructor Create(const Options: TLdCaptureOptions);
    destructor Destroy; override;
    function Next(out Frame: TLdFrame): TLdStatus;
    function Pending: Boolean;
  end;

  TLdThreadedCapture = class(TInterfacedObject, ILdCapture, ILdCapturePending)
  private
    fWorker: TLdCaptureThread;
    fBackend: string;
    fCapabilities: TLdCapabilities;
  public
    constructor Create(const Options: TLdCaptureOptions);
    destructor Destroy; override;
    function Next(out Frame: TLdFrame): TLdStatus;
    function Backend: string;
    function Capabilities: TLdCapabilities;
    procedure Close;
    function Pending: Boolean;
  end;

constructor TLdCaptureThread.Create(const Options: TLdCaptureOptions);
begin
  inherited Create(True);
  InitCriticalSection(fLock);
  FreeOnTerminate := False;
  fOptions := Options;
  fWake := TEvent.Create(nil, False, False, '');
  fReady := TEvent.Create(nil, True, False, '');
  Start;
  fCaptureStarted := True;
  // Initialization may involve a native permission dialog. The caller must
  // not hold any resources needed by the capture factory while waiting.
  if fReady.WaitFor(High(Cardinal)) <> wrSignaled then
    raise ELazDesk.Create('Capture worker initialization wait failed');
  if fError <> '' then
    raise ELazDesk.Create(fError);
end;

destructor TLdCaptureThread.Destroy;
begin
  Terminate;
  if fWake <> nil then
    fWake.SetEvent;
  if fCaptureStarted then
    WaitFor;
  inherited Destroy;
  fReady.Free;
  fWake.Free;
  DoneCriticalSection(fLock);
end;

procedure TLdCaptureThread.Execute;
var
  Source: ILdCapture;
  Frame: TLdFrame;
  Status: TLdStatus;
  RunJob: Boolean;
begin
  Source := nil;
  try
    try
      Source := CreateCapture(fOptions);
      if Source = nil then
        raise ELazDesk.Create('Capture factory returned nil');
      fBackend := Source.Backend;
      fCapabilities := Source.Capabilities *
        [capCapture, capMonitorSelection, capCursorEmbedded,
         capPermissionPrompt, capMultiInstance];
    except
      on E: Exception do
        fError := 'Capture worker: ' + E.Message;
    end;
    fReady.SetEvent;
    if fError <> '' then
      Exit;
    while not Terminated do
    begin
      EnterCriticalSection(fLock);
      try
        RunJob := fState = cjsQueued;
        if RunJob then
          fState := cjsRunning;
      finally
        LeaveCriticalSection(fLock);
      end;
      if not RunJob then
      begin
        fWake.WaitFor(100);
        Continue;
      end;
      Frame := Default(TLdFrame);
      try
        Status := Source.Next(Frame);
        if (Status = lsOk) and not ValidFrame(Frame) then
          Status := lsInvalid;
      except
        Status := lsFailed;
      end;
      if Status <> lsOk then
        Frame := Default(TLdFrame);
      EnterCriticalSection(fLock);
      try
        fFrame := Frame;
        fStatus := Status;
        fState := cjsDone;
      finally
        LeaveCriticalSection(fLock);
      end;
      Frame := Default(TLdFrame);
    end;
  finally
    if Source <> nil then
      try
        Source.Close;
      except
      end;
    Source := nil;
    fReady.SetEvent;
  end;
end;

function TLdCaptureThread.Next(out Frame: TLdFrame): TLdStatus;
begin
  Frame := Default(TLdFrame);
  EnterCriticalSection(fLock);
  try
    Result := lsAgain;
    case fState of
      cjsIdle:
        begin
          fState := cjsQueued;
          fWake.SetEvent;
        end;
      cjsDone:
        begin
          Result := fStatus;
          Frame := fFrame;
          fFrame := Default(TLdFrame);
          fState := cjsIdle;
        end;
    end;
  finally
    LeaveCriticalSection(fLock);
  end;
end;

function TLdCaptureThread.Pending: Boolean;
begin
  EnterCriticalSection(fLock);
  try
    Result := fState <> cjsIdle;
  finally
    LeaveCriticalSection(fLock);
  end;
end;

constructor TLdThreadedCapture.Create(const Options: TLdCaptureOptions);
begin
  inherited Create;
  if Options.AllowInput then
    raise ELazDesk.Create('Threaded standalone capture does not own input');
  fWorker := TLdCaptureThread.Create(Options);
  fBackend := fWorker.fBackend;
  fCapabilities := fWorker.fCapabilities;
end;

destructor TLdThreadedCapture.Destroy;
begin
  Close;
  inherited Destroy;
end;

function TLdThreadedCapture.Next(out Frame: TLdFrame): TLdStatus;
begin
  Frame := Default(TLdFrame);
  if fWorker = nil then
    Exit(lsClosed);
  Result := fWorker.Next(Frame);
end;

function TLdThreadedCapture.Pending: Boolean;
begin
  Result := (fWorker <> nil) and fWorker.Pending;
end;

function TLdThreadedCapture.Backend: string;
begin
  Result := fBackend;
end;

function TLdThreadedCapture.Capabilities: TLdCapabilities;
begin
  Result := fCapabilities;
end;

procedure TLdThreadedCapture.Close;
begin
  FreeAndNil(fWorker);
end;

function CreateThreadedCapture(const Options: TLdCaptureOptions): ILdCapture;
begin
  Result := TLdThreadedCapture.Create(Options);
end;

end.

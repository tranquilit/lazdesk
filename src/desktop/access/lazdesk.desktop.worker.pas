unit lazdesk.desktop.worker;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  lazdesk.core,
  lazdesk.capture,
  lazdesk.desktop,
  lazdesk.cursor,
  lazdesk.input,
  lazdesk.clipboard,
  lazdesk.metrics;

type
  /// Input and clipboard that can work while a capture is running.
  // Offer it only when CheckInteraction is safe from any thread and when the
  // native input does not depend on the capture thread.
  ILdDesktopInteraction = interface
    ['{0B7D2C55-6E0F-4B0B-9D11-3F1B0C5E7A62}']
    /// Called once on the interaction thread, which then calls and releases the
    // returned services before the capture is closed.
    procedure OpenInteraction(NeedClipboard: Boolean; out Input: ILdInputInjector;
      out Clipboard: ILdClipboard);
    /// Current access decision and revision of the captured desktop.
    function CheckInteraction(out Revision: QWord): TLdStatus;
  end;

  /// Services are created, called and destroyed on ONE worker thread.
  // The factory must not return previously created thread-affine resources.
  TLdDesktopServices = record
    Capture: ILdCapture;
    Cursor: ILdCursorProvider;
    Input: ILdInputInjector;
    Clipboard: ILdClipboard;
    /// Replaces Input and Clipboard: a slow capture no longer delays them.
    Interaction: ILdDesktopInteraction;
  end;

  /// Factory invoked on the native worker thread to construct its desktop services.
  TLdDesktopServicesFactory = procedure(const Options: TLdCaptureOptions;
    NeedClipboard: Boolean; out Services: TLdDesktopServices);

  /// Worker-side durations include native guard checks; they are not CPU time.
  TLdDesktopWorkerStats = record
    CaptureTime, CaptureInterval, CommandTime, GuardTime: TLdTiming;
    GuardPolls, GuardRefreshes: QWord;
    CaptureFailures, CommandFailures, CommandTimeouts, SupersededCaptures: QWord;
    /// Actual native operations, successful samples, ordinary empty polls and
    // invalidated results, independently of the session consumer.
    CaptureAttempts, CapturedSamples, NoFrameResults, RejectedSamples,
      NewNativeImages, UnchangedImages, PublishedBytes: QWord;
    CapturePending: Boolean;
  end;

  /// Optional interface for retrieving native desktop worker counters.
  ILdDesktopWorkerMetrics = interface
    ['{4D73B1BE-C641-4279-9C3A-1975E63F238B}']
    /// Return a snapshot of the worker's command and timing statistics.
    function WorkerStats: TLdDesktopWorkerStats;
  end;

  /// Independent view-only sources. The owner configures/removes the engine
  // and consumes samples on one thread; each native worker acquires autonomously.
  TLdCaptureEngineSource = record
    Source: TLdCaptureFeatures;
    Metrics: ILdDesktopWorkerMetrics;
    Rate: Integer;
    Attested: Boolean;
    LastPublishUs: QWord;
  end;

  TLdCaptureEngine = class
  private
    fSources: array of TLdCaptureEngineSource;
    fRevocation: ILdDesktopRevocation;
    fPaused, fClosed: Boolean;
    function ValidIndex(Index: Integer): Boolean;
  public
    constructor Create;
    destructor Destroy; override;
    /// Each option describes a separately authorized source (at most four).
    procedure Start(const Options: array of TLdCaptureOptions);
    procedure Pause;
    procedure Resume;
    procedure Close;
    function Count: Integer;
    function SetRate(Index, FPS: Integer): TLdStatus;
    function SetSize(Index, MaxWidth, MaxHeight: Integer): TLdStatus;
    function TryGetLatest(Index, PublishFPS: Integer; out Sample: TLdCaptureSample): TLdStatus;
    function Stats(Index: Integer; out Backend: string; out Value: TLdDesktopWorkerStats): TLdStatus;
    property Revocation: ILdDesktopRevocation read fRevocation;
  end;

/// Register the native service factory once at startup.
procedure RegisterDesktopFactory(Factory: TLdDesktopServicesFactory);
/// Open a native context; the factory chooses platform-appropriate services.
procedure OpenDesktopServices(const Options: TLdCaptureOptions;
  NeedClipboard: Boolean; out Services: TLdDesktopServices);

/// The returned capture also exposes ILdCapturePending, ILdCaptureLayout,
// ILdDesktopGuard/Revision/Diagnostics, ILdCursorProvider, ILdInputInjector/
// Recovery and ILdClipboard/Cancel. Use only from one session owner thread.
// Next and ILdDesktopPoll are nonblocking. Explicit CheckAccess, input and
// clipboard RPCs are synchronous. Native operations retain worker-side checks.
// Close joins the worker; it is not a cancellation of a stuck native API.
function CreateDesktopWorker(const Options: TLdCaptureOptions;
  Factory: TLdDesktopServicesFactory; NeedClipboard, AllowUnverified: Boolean;
  RequireGuard: Boolean = True): ILdCapture;

implementation

uses
  Classes,
  SysUtils,
  SyncObjs;

var
  DesktopFactory: TLdDesktopServicesFactory;

constructor TLdCaptureEngine.Create;
begin
  inherited Create;
  fRevocation := CreateDesktopRevocation;
end;

destructor TLdCaptureEngine.Destroy;
begin
  Close;
  inherited Destroy;
end;

function TLdCaptureEngine.ValidIndex(Index: Integer): Boolean;
begin
  Result := (Index >= 0) and (Index < Length(fSources));
end;

function TLdCaptureEngine.Count: Integer;
begin
  Result := Length(fSources);
end;

procedure TLdCaptureEngine.Start(const Options: array of TLdCaptureOptions);
var
  I: Integer;
  O: TLdCaptureOptions;
  Services: TLdDesktopServices;
begin
  if fClosed or (Length(fSources) <> 0) or (Length(Options) = 0) or
     (Length(Options) > 4) then raise ELazDesk.Create('Invalid capture engine startup');
  SetLength(fSources, Length(Options));
  try
    for I := 0 to High(Options) do
    begin
      O := Options[I];
      if O.AllowInput or (O.Revocation <> nil) or (O.FPS < 1) or (O.FPS > 60) then
        raise ELazDesk.Create('Engine sources must be view-only, use engine revocation and valid FPS');
      O.Revocation := fRevocation;
      OpenDesktopServices(O, False, Services);
      fSources[I].Source := QueryCaptureFeatures(Services.Capture);
      with fSources[I].Source do
        if (Drive = nil) or (Samples = nil) or (Poll = nil) then
          raise ELazDesk.Create('Source does not support autonomous guarded capture');
      Supports(Services.Capture, ILdDesktopWorkerMetrics, fSources[I].Metrics);
      fSources[I].Attested := O.AllowUnverifiedGuard;
      fSources[I].Rate := O.FPS;
      fSources[I].Source.Drive.SetCaptureRate(O.FPS);
      Services := Default(TLdDesktopServices);
    end;
  except
    Close;
    raise;
  end;
end;

procedure TLdCaptureEngine.Pause;
var
  I: Integer;
begin
  fPaused := True;
  for I := 0 to High(fSources) do
    fSources[I].Source.Drive.SetCaptureRate(0);
end;

procedure TLdCaptureEngine.Resume;
var
  I: Integer;
begin
  if fClosed then
    Exit;
  for I := 0 to High(fSources) do
  begin
    fSources[I].LastPublishUs := 0;
    fSources[I].Source.Drive.SetCaptureRate(fSources[I].Rate);
  end;
  fPaused := False;
end;

procedure TLdCaptureEngine.Close;
var
  I: Integer;
begin
  if fClosed then
    Exit;
  fClosed := True;
  if fRevocation <> nil then
    fRevocation.Revoke('Capture engine closed');
  for I := 0 to High(fSources) do
    if fSources[I].Source.Capture <> nil then
      fSources[I].Source.Capture.Close;
  SetLength(fSources, 0);
end;

function TLdCaptureEngine.SetRate(Index, FPS: Integer): TLdStatus;
begin
  if fClosed then
    Exit(lsClosed);
  if not ValidIndex(Index) or (FPS < 1) or (FPS > 60) then
    Exit(lsInvalid);
  fSources[Index].Rate := FPS;
  if not fPaused then
    fSources[Index].Source.Drive.SetCaptureRate(FPS);
  Result := lsOk;
end;

function TLdCaptureEngine.SetSize(Index, MaxWidth, MaxHeight: Integer): TLdStatus;
begin
  if fClosed then
    Exit(lsClosed);
  if not ValidIndex(Index) then
    Exit(lsInvalid);
  if fSources[Index].Source.Size = nil then
    Exit(lsUnsupported);
  Result := fSources[Index].Source.Size.SetCaptureSize(MaxWidth, MaxHeight);
end;

function TLdCaptureEngine.TryGetLatest(Index, PublishFPS: Integer; out Sample: TLdCaptureSample): TLdStatus;
var
  NowUs: QWord;
  Reason: string;
begin
  Sample := Default(TLdCaptureSample);
  if fClosed then
    Exit(lsClosed);
  if fRevocation.Revoked(Reason) then
    Exit(lsDenied);
  if not ValidIndex(Index) or (PublishFPS < 1) or (PublishFPS > 60) then
    Exit(lsInvalid);
  Result := fSources[Index].Source.Poll.PollAccess;
  if (Result <> lsOk) and not (fSources[Index].Attested and (Result = lsUnsupported)) then
    Exit;
  if fPaused then
    Exit(lsSuspended);
  NowUs := GetTickCount64 * 1000;
  if (fSources[Index].LastPublishUs <> 0) and
     (NowUs - fSources[Index].LastPublishUs < QWord((1000000 + PublishFPS - 1) div PublishFPS)) then
    Exit(lsAgain);
  Result := fSources[Index].Source.Samples.NextSample(Sample);
  if Result <> lsOk then
    Exit;
  if not fSources[Index].Source.Poll.IsCurrent or fRevocation.Revoked(Reason) then
  begin
    Sample := Default(TLdCaptureSample);
    if fRevocation.Revoked(Reason) then
      Exit(lsDenied);
    Exit(lsAgain);
  end;
  if not ValidCaptureSample(Sample) then
  begin
    Sample := Default(TLdCaptureSample);
    Exit(lsInvalid);
  end;
  fSources[Index].LastPublishUs := NowUs;
end;

function TLdCaptureEngine.Stats(Index: Integer; out Backend: string;
  out Value: TLdDesktopWorkerStats): TLdStatus;
begin
  Backend := '';
  Value := Default(TLdDesktopWorkerStats);
  if fClosed then
    Exit(lsClosed);
  if not ValidIndex(Index) then
    Exit(lsInvalid);
  Backend := fSources[Index].Source.Capture.Backend;
  if fSources[Index].Metrics = nil then
    Exit(lsUnsupported);
  Value := fSources[Index].Metrics.WorkerStats;
  Result := lsOk;
end;

procedure RegisterDesktopFactory(Factory: TLdDesktopServicesFactory);
begin
  DesktopFactory := Factory;
end;

procedure OpenDesktopServices(const Options: TLdCaptureOptions;
  NeedClipboard: Boolean; out Services: TLdDesktopServices);
begin
  Services := Default(TLdDesktopServices);
  if not Assigned(DesktopFactory) then
    raise ELazDesk.Create('Link lazdesk.platform.native to open a native desktop');
  DesktopFactory(Options, NeedClipboard, Services);
end;

type
  TLdDesktopCommand = (dcGuard, dcCursor, dcInject, dcRelease, dcRecover,
    dcClipPump, dcClipRead, dcClipWrite, dcClipCancel, dcSize);
  TLdDesktopRequest = record
    Command: TLdDesktopCommand;
    Revision: QWord;
    Width, Height: Integer;
    Input: TLdInputEvent;
    Text: RawByteString;
  end;
  TLdDesktopReply = record
    Status: TLdStatus;
    Revision: QWord;
    Backend, Diagnostic: string;
    Access: TLdDesktopAccessInfo;
    Capabilities: TLdCapabilities;
    Cursor: TLdCursor;
    Text: RawByteString;
  end;
  TLdDesktopCaptureResult = record
    Status: TLdStatus;
    Revision: QWord;
    Sample: TLdCaptureSample;
  end;
  TLdDesktopCaptureState = (dcsIdle, dcsQueued, dcsRunning, dcsDone);

const
  /// Commands which never touch the capture source.
  InteractionCommands = [dcInject, dcRelease, dcRecover, dcClipPump, dcClipRead,
    dcClipWrite, dcClipCancel];

type
  TLdDesktopThread = class;

  /// Serves input and clipboard commands next to the capture thread. It shares
  // the guard of the capture and publishes nothing itself.
  TLdInteractionThread = class(TThread)
  private
    fOwner: TLdDesktopThread;
    fServices: TLdDesktopServices;
    fWake, fReady: TEvent;
    fStarted: Boolean;
    fError: string;
    function CheckGuard(out Revision: QWord): TLdStatus;
    procedure Release;
  protected
    procedure Execute; override;
  public
    constructor Create(Owner: TLdDesktopThread; const Interaction: ILdDesktopInteraction);
    /// Stops the thread after it released its services.
    destructor Destroy; override;
  end;

  TLdDesktopThread = class(TThread)
  private
    fLock: TRTLCriticalSection;
    fWake, fReady, fReplied: TEvent;
    fWorkerStarted, fClosing, fEnded, fRpcPending: Boolean;
    fOptions: TLdCaptureOptions;
    fFactory: TLdDesktopServicesFactory;
    fNeedClipboard, fAllowUnverified, fRequireGuard: Boolean;
    fError: string;
    fInitial, fPublished: TLdDesktopReply;
    fRefresh, fSuspendPending, fLost: Boolean;
    fCheckedAt, fRefreshAt: QWord;
    fRequest: TLdDesktopRequest;
    fReply: TLdDesktopReply;
    fCaptureState: TLdDesktopCaptureState;
    fCaptureRate: Integer;
    fExtraRevocation: ILdDesktopRevocation;
    fDriveConfigured: Boolean;
    fDriveGeneration, fDueUs, fLastCaptureAt: QWord;
    fAutoReady: Boolean;
    fCaptureResult: TLdDesktopCaptureResult;
    fStats: TLdDesktopWorkerStats;
    fInteraction: TLdInteractionThread;
    function Allowed(Status: TLdStatus): Boolean;
    function TakeRequest(Interaction: Boolean; out Request: TLdDesktopRequest): Boolean;
    procedure CompleteRequest(const Reply: TLdDesktopReply; StartedMs: QWord);
    procedure WakeWorkers;
    procedure RequestRefresh;
    function Snapshot(out R: TLdDesktopReply; Poll: Boolean): TLdStatus;
    function Revoked: Boolean;
  protected
    procedure Execute; override;
  public
    constructor Create(const Options: TLdCaptureOptions;
      Factory: TLdDesktopServicesFactory; NeedClipboard, AllowUnverified,
      RequireGuard: Boolean);
    destructor Destroy; override;
    function Call(const Request: TLdDesktopRequest; out Reply: TLdDesktopReply): TLdStatus;
    function Next(out Value: TLdDesktopCaptureResult): TLdStatus;
    function Pending: Boolean;
    procedure SetCaptureRate(FPS: Integer);
    procedure BindRevocation(const Signal: ILdDesktopRevocation);
    function WorkerStats: TLdDesktopWorkerStats;
  end;

  TLdDesktopProxy = class(TInterfacedObject, ILdCapture, ILdCapturePending, ILdCaptureSample,
    ILdCaptureLayout, ILdCaptureDrive, ILdDesktopGuard, ILdDesktopRevision, ILdDesktopGuardDiagnostics,
    ILdDesktopAccessDetails, ILdDesktopPoll,
    ILdCursorProvider, ILdInputInjector, ILdInputRecovery, ILdClipboard, ILdClipboardCancel,
    ILdDesktopWorkerMetrics, ILdCaptureSize, ILdCaptureRevocation)
  private
    fWorker: TLdDesktopThread;
    fRevision: QWord;
    fBackend, fDiagnostic: string;
    fAccess: TLdDesktopAccessInfo;
    fCapabilities: TLdCapabilities;
    // Geometry of the last returned frame, for DescribeLayout only.
    fLastInfo: TLdFrameInfo;
    fLastLayout: TLdDisplayLayout;
    fLastRevision: QWord;
    function Request(Command: TLdDesktopCommand; out Reply: TLdDesktopReply): TLdStatus;
  public
    constructor Create(const Options: TLdCaptureOptions; Factory: TLdDesktopServicesFactory;
      NeedClipboard, AllowUnverified, RequireGuard: Boolean);
    destructor Destroy; override;
    function Next(out Frame: TLdFrame): TLdStatus;
    function NextSample(out Sample: TLdCaptureSample): TLdStatus;
    function Pending: Boolean;
    procedure SetCaptureRate(FPS: Integer);
    procedure BindRevocation(const Signal: ILdDesktopRevocation);
    function SetCaptureSize(MaxWidth, MaxHeight: Integer): TLdStatus;
    function Backend: string;
    function Capabilities: TLdCapabilities;
    procedure Close;
    function DescribeLayout(const Info: TLdFrameInfo; out Layout: TLdDisplayLayout): TLdStatus;
    function CheckAccess: TLdStatus;
    function PollAccess: TLdStatus;
    function IsCurrent: Boolean;
    function Revision: QWord;
    function GuardDiagnostic: string;
    function AccessDetails: TLdDesktopAccessInfo;
    function ReadCursor(out Cursor: TLdCursor): TLdStatus;
    function Inject(const E: TLdInputEvent): TLdStatus;
    procedure ReleaseAll;
    function RetryRelease: TLdStatus;
    procedure Pump;
    function ReadText(out Text: RawByteString): TLdStatus;
    function WriteText(const Text: RawByteString): TLdStatus;
    procedure CancelRead;
    function WorkerStats: TLdDesktopWorkerStats;
  end;

type
  TWorkerRevocation = class(TInterfacedObject, ILdDesktopRevocation)
  private
    FParent, FLocal: ILdDesktopRevocation;
  public
    constructor Create(const Parent: ILdDesktopRevocation);
    procedure Revoke(const Reason: string);
    function Revoked(out Reason: string): Boolean;
  end;

constructor TWorkerRevocation.Create(const Parent: ILdDesktopRevocation);
begin
  inherited Create;
  FParent := Parent;
  FLocal := CreateDesktopRevocation;
end;
procedure TWorkerRevocation.Revoke(const Reason: string);
begin
  FLocal.Revoke(Reason);
end;
function TWorkerRevocation.Revoked(out Reason: string): Boolean;
begin
  Result := FLocal.Revoked(Reason) or ((FParent <> nil) and FParent.Revoked(Reason));
end;

constructor TLdDesktopThread.Create(const Options: TLdCaptureOptions;
  Factory: TLdDesktopServicesFactory; NeedClipboard, AllowUnverified, RequireGuard: Boolean);
begin
  inherited Create(True);
  InitCriticalSection(fLock);
  FreeOnTerminate := False;
  if not Assigned(Factory) then
    raise ELazDesk.Create('Missing desktop services factory');
  if not ValidCaptureOptions(Options) then raise ELazDesk.Create('Invalid worker capture options');
  fOptions := Options;
  if Options.Isolated then
    fOptions.Revocation := TWorkerRevocation.Create(Options.Revocation);
  fFactory := Factory;
  fNeedClipboard := NeedClipboard;
  fAllowUnverified := AllowUnverified;
  fRequireGuard := RequireGuard;
  fWake := TEvent.Create(nil, False, False, '');
  fReady := TEvent.Create(nil, True, False, '');
  fReplied := TEvent.Create(nil, True, False, '');
  Start;
  fWorkerStarted := True;
  if fReady.WaitFor(High(Cardinal)) <> wrSignaled then
    raise ELazDesk.Create('Desktop worker initialization wait failed');
  if fError <> '' then
    raise ELazDesk.Create(fError);
end;

destructor TLdDesktopThread.Destroy;
begin
  if fWorkerStarted then
  begin
    EnterCriticalSection(fLock);
    try
      fClosing := True;
      if fOptions.Isolated and (fOptions.Revocation <> nil) then
        fOptions.Revocation.Revoke('worker closing');
      fWake.SetEvent;
    finally
      LeaveCriticalSection(fLock);
    end;
    WaitFor;
  end;
  inherited Destroy;
  fReplied.Free;
  fReady.Free;
  fWake.Free;
  DoneCriticalSection(fLock);
end;

function TLdDesktopThread.Revoked: Boolean;
var
  Reason: string;
begin
  EnterCriticalSection(fLock);
  try
    Result := ((fOptions.Revocation <> nil) and fOptions.Revocation.Revoked(Reason)) or
      ((fExtraRevocation <> nil) and fExtraRevocation.Revoked(Reason));
  finally
    LeaveCriticalSection(fLock);
  end;
end;

function TLdDesktopThread.Allowed(Status: TLdStatus): Boolean;
begin
  Result := (Status = lsOk) or (fAllowUnverified and (Status = lsUnsupported));
end;

// Call with fLock held.
procedure TLdDesktopThread.WakeWorkers;
begin
  fWake.SetEvent;
  if fInteraction <> nil then
    fInteraction.fWake.SetEvent;
end;

// Call with fLock held. The date of the first pending request bounds the wait.
procedure TLdDesktopThread.RequestRefresh;
begin
  if fRefresh then
    Exit;
  fRefreshAt := GetTickCount64;
  fRefresh := True;
  fWake.SetEvent;
end;

// Call with fLock held. Each thread only takes the commands it serves.
function TLdDesktopThread.TakeRequest(Interaction: Boolean;
  out Request: TLdDesktopRequest): Boolean;
begin
  Request := Default(TLdDesktopRequest);
  Result := fRpcPending and not fClosing and (Interaction =
    ((fInteraction <> nil) and (fRequest.Command in InteractionCommands)));
  if not Result then
    Exit;
  Request := fRequest;
  fRequest := Default(TLdDesktopRequest);
  fRpcPending := False;
end;

procedure TLdDesktopThread.CompleteRequest(const Reply: TLdDesktopReply; StartedMs: QWord);
begin
  EnterCriticalSection(fLock);
  try
    ObserveTiming(fStats.CommandTime, GetTickCount64 - StartedMs);
    if not (Reply.Status in [lsOk, lsAgain, lsUnsupported]) then
      Inc(fStats.CommandFailures);
    if not fClosing then
      fReply := Reply;
    fReplied.SetEvent;
  finally
    LeaveCriticalSection(fLock);
  end;
end;

// Runs on the thread owning these services, after access was checked.
procedure RunInteraction(const Services: TLdDesktopServices; const Request: TLdDesktopRequest;
  var Reply: TLdDesktopReply);
var
  Recovery: ILdInputRecovery;
  Cancel: ILdClipboardCancel;
begin
  Reply.Status := lsUnsupported;
  if Request.Command in [dcInject, dcRelease, dcRecover] then
  begin
    if Services.Input = nil then
      Exit;
    Reply.Status := lsOk;
    case Request.Command of
      dcInject:
        Reply.Status := Services.Input.Inject(Request.Input);
      dcRelease:
        Services.Input.ReleaseAll;
      dcRecover:
        if Supports(Services.Input, ILdInputRecovery, Recovery) then
          Reply.Status := Recovery.RetryRelease;
    end;
    Exit;
  end;
  if Services.Clipboard = nil then
    Exit;
  case Request.Command of
    dcClipPump:
      begin
        Services.Clipboard.Pump;
        Reply.Status := lsOk;
      end;
    dcClipRead:
      Reply.Status := Services.Clipboard.ReadText(Reply.Text);
    dcClipWrite:
      Reply.Status := Services.Clipboard.WriteText(Request.Text);
    dcClipCancel:
      if Supports(Services.Clipboard, ILdClipboardCancel, Cancel) then
      begin
        Cancel.CancelRead;
        Reply.Status := lsOk;
      end;
  end;
end;

constructor TLdInteractionThread.Create(Owner: TLdDesktopThread;
  const Interaction: ILdDesktopInteraction);
begin
  inherited Create(True);
  fOwner := Owner;
  fServices.Interaction := Interaction;
  fWake := TEvent.Create(nil, False, False, '');
  fReady := TEvent.Create(nil, True, False, '');
  Start;
  fStarted := True;
  fReady.WaitFor(High(Cardinal));
  if fError <> '' then
    raise ELazDesk.Create(fError);
end;

destructor TLdInteractionThread.Destroy;
begin
  if fStarted then
  begin
    Terminate;
    fWake.SetEvent;
    WaitFor;
  end;
  inherited Destroy;
  fReady.Free;
  fWake.Free;
end;

function TLdInteractionThread.CheckGuard(out Revision: QWord): TLdStatus;
begin
  Revision := 0;
  if fOwner.Revoked then
    Exit(lsDenied);
  Result := fServices.Interaction.CheckInteraction(Revision);
  if fOwner.Revoked then
    Result := lsDenied;
  if fOwner.Allowed(Result) then
    Exit;
  // The capture thread owns the published state: ask it to look now.
  EnterCriticalSection(fOwner.fLock);
  try
    fOwner.RequestRefresh;
  finally
    LeaveCriticalSection(fOwner.fLock);
  end;
end;

procedure TLdInteractionThread.Release;
var
  Revision: QWord;
begin
  try
    if (fServices.Input <> nil) and fOwner.Allowed(CheckGuard(Revision)) then
      fServices.Input.ReleaseAll;
  except
    // Access was lost: nothing more may be sent to this desktop.
  end;
  fServices.Input := nil;
  fServices.Clipboard := nil;
  fServices.Interaction := nil;
end;

procedure TLdInteractionThread.Execute;
var
  Request: TLdDesktopRequest;
  Reply: TLdDesktopReply;
  Started: QWord;
  Taken: Boolean;

  procedure Run;
  begin
    Reply := Default(TLdDesktopReply);
    if not fOwner.Allowed(CheckGuard(Reply.Revision)) then
    begin
      Reply.Status := lsDenied;
      Exit;
    end;
    // Coordinates and private text belong to one geometry only.
    Reply.Status := lsAgain;
    if (Request.Command in [dcInject, dcClipRead, dcClipWrite]) and
      (Request.Revision <> Reply.Revision) then
      Exit;
    RunInteraction(fServices, Request, Reply);
    // Do not return private data after access changed while reading it.
    if not fOwner.Allowed(CheckGuard(Reply.Revision)) then
      Reply.Status := lsDenied
    else if (Request.Command = dcClipRead) and (Request.Revision <> Reply.Revision) then
      Reply.Status := lsAgain;
    if Reply.Status <> lsOk then
      Reply.Text := '';
  end;

begin
  try
    try
      fServices.Interaction.OpenInteraction(fOwner.fNeedClipboard, fServices.Input,
        fServices.Clipboard);
    except
      on E: Exception do
        fError := E.Message;
    end;
    fReady.SetEvent;
    if fError <> '' then
      Exit;
    while not Terminated do
    begin
      EnterCriticalSection(fOwner.fLock);
      try
        Taken := fOwner.TakeRequest(True, Request);
      finally
        LeaveCriticalSection(fOwner.fLock);
      end;
      if not Taken then
      begin
        fWake.WaitFor(High(Cardinal));
        Continue;
      end;
      Started := GetTickCount64;
      try
        Run;
      except
        on E: Exception do
        begin
          Reply := Default(TLdDesktopReply);
          Reply.Status := lsFailed;
          Reply.Diagnostic := E.ClassName + ': ' + E.Message;
        end;
      end;
      fOwner.CompleteRequest(Reply, Started);
      Request := Default(TLdDesktopRequest);
      Reply := Default(TLdDesktopReply);
    end;
  finally
    Release;
  end;
end;

procedure TLdDesktopThread.Execute;
var
  Services: TLdDesktopServices;
  Source: TLdCaptureFeatures;
  RequestedRate, AppliedRate: Integer;
  Req: TLdDesktopRequest;
  Reply: TLdDesktopReply;
  Captured: TLdDesktopCaptureResult;
  HaveRpc, HaveCapture, Refresh, Closing, Authorized, AutoCapture: Boolean;
  StartRevision, Started, DriveGeneration, NowUs, Period: QWord;
  WaitMs: Cardinal;
  GuardStatus, ControlStatus: TLdStatus;
  Interaction: TLdInteractionThread;

  function CurrentRevision: QWord;
  begin
    Result := 0;
    if Source.Revision <> nil then
      Result := Source.Revision.Revision;
  end;

  procedure Metadata(var R: TLdDesktopReply); forward;

  function CheckGuard: TLdStatus;
  var
    R: TLdDesktopReply;
    Stamp: QWord;
  begin
    R := Default(TLdDesktopReply);
    Stamp := GetTickCount64;
    try
      R.Status := lsOk;
      if Revoked then
        R.Status := lsDenied
      else if Source.Guard <> nil then
        R.Status := Source.Guard.CheckAccess;
      Metadata(R);
      if Revoked then
      begin
        R.Status := lsDenied;
        R.Access.Revoked := True;
        R.Diagnostic := 'Desktop access revoked by host';
      end;
      if R.Access.Revoked then
        R.Status := lsDenied;
    except
      on E: Exception do
      begin
        R.Status := lsFailed;
        R.Diagnostic := E.Message;
      end;
    end;
    R.Access.Status := R.Status;
    R.Access.Diagnostic := R.Diagnostic;
    R.Access.CheckedAt := Stamp;
    EnterCriticalSection(fLock);
    try
      ObserveTiming(fStats.GuardTime, GetTickCount64 - Stamp);
      if not fLost then
      begin
        fLost := not (R.Status in [lsOk, lsSuspended, lsUnsupported, lsAgain]);
        if (fPublished.Revision <> R.Revision) or not ((R.Status = lsOk) or (fAllowUnverified and (R.Status = lsUnsupported))) then
        begin
          fCaptureResult := Default(TLdDesktopCaptureResult);
          fAutoReady := False;
        end;
        fPublished := R;
        fCheckedAt := Stamp;
        if R.Access.NativeCheckKnown then
          fCheckedAt := R.Access.NativeCheckedAt;
        if R.Status = lsSuspended then
          fSuspendPending := True;
        if fLost or fSuspendPending then
        begin
          fCaptureResult := Default(TLdDesktopCaptureResult);
          fAutoReady := False;
          if fCaptureState <> dcsRunning then
            fCaptureState := dcsIdle;
        end;
      end;
      Result := fPublished.Status;
    finally
      LeaveCriticalSection(fLock);
    end;
  end;

  procedure Metadata(var R: TLdDesktopReply);
  begin
    R.Revision := CurrentRevision;
    R.Backend := Services.Capture.Backend;
    R.Capabilities := Services.Capture.Capabilities;
    if (Services.Clipboard <> nil) or
      ((fInteraction <> nil) and (fInteraction.fServices.Clipboard <> nil)) then
      Include(R.Capabilities, capClipboard);
    if Source.Diagnostics <> nil then
      R.Diagnostic := Source.Diagnostics.GuardDiagnostic;
    if Source.Access <> nil then
      R.Access := Source.Access.AccessDetails;
  end;

  procedure RunCommand;
  begin
    Reply := Default(TLdDesktopReply);
    Reply.Status := CheckGuard;
    Metadata(Reply);
    if Req.Command = dcGuard then
      Exit;  // keep raw unsupported/denied status
    if not Allowed(Reply.Status) then
    begin
      Reply.Status := lsDenied;
      Exit;
    end;
    // Never use coordinates from a superseded geometry. Cleanup commands
    // do not depend on a frame and can still release the authorized context.
    if (Req.Command in [dcCursor, dcInject, dcClipRead, dcClipWrite]) and
       (Req.Revision <> Reply.Revision) then
    begin
      Reply.Status := lsAgain;
      Exit;
    end;
    Reply.Status := lsUnsupported;
    case Req.Command of
      dcCursor:
        if Services.Cursor <> nil then
          Reply.Status := Services.Cursor.ReadCursor(Reply.Cursor);
      dcSize:
        if Source.Size <> nil then
          Reply.Status := Source.Size.SetCaptureSize(Req.Width, Req.Height);
    else
      RunInteraction(Services, Req, Reply);
    end;
    // Do not return private data after authorization changes while reading.
    GuardStatus := CheckGuard;
    if not Allowed(GuardStatus) then
    begin
      Reply.Status := lsDenied;
      Reply.Text := '';
      Reply.Cursor := Default(TLdCursor);
    end
    else if (Req.Command in [dcCursor, dcClipRead]) and (CurrentRevision <> Req.Revision) then
    begin
      Reply.Status := lsAgain;
      Reply.Text := '';
      Reply.Cursor := Default(TLdCursor);
    end;
  end;

  // One access decision always precedes publication. The decision before the
  // acquisition belongs to the source when it owns its transaction.
  procedure RunCapture;
  begin
    Captured := Default(TLdDesktopCaptureResult);
    if not Source.Guarded then
    begin
      GuardStatus := CheckGuard;
      if not Allowed(GuardStatus) then
      begin
        Captured.Status := GuardStatus;
        Exit;
      end;
    end;
    StartRevision := CurrentRevision;
    Captured.Status := ReadSourceSample(Source, StartRevision, Captured.Sample);
    if Captured.Status = lsOk then
    begin
      if Source.Guarded then
        StartRevision := Captured.Sample.DesktopRevision
      else if (Source.Revision <> nil) and (Captured.Sample.DesktopRevision <> StartRevision) then
        Captured.Status := lsAgain;
      if not ValidCaptureSample(Captured.Sample) then
        if Source.Samples <> nil then
          Captured.Status := lsAgain
        else
          Captured.Status := lsInvalid;
      if Captured.Sample.SourceGeneration = 0 then
      begin
        Captured.Sample.SourceGeneration := StartRevision;
        if StartRevision = 0 then
          Captured.Sample.SourceGeneration := 1;
      end;
    end;
    if (Captured.Status = lsOk) and not Captured.Sample.CursorSampled and
      fOptions.SeparateCursor and (Services.Cursor <> nil) and
      not (capCursorEmbedded in Services.Capture.Capabilities) then
    begin
      Captured.Sample.CursorSampled := True;
      if Services.Cursor.ReadCursor(Captured.Sample.Cursor) <> lsOk then
        Captured.Sample.Cursor := Default(TLdCursor);
    end;
    GuardStatus := CheckGuard;
    if not Allowed(GuardStatus) then
      Captured.Status := GuardStatus
    else if StartRevision <> CurrentRevision then
      Captured.Status := lsAgain;
    if Captured.Status <> lsOk then
      Exit;
    Captured.Revision := StartRevision;
    DetachSample(Captured.Sample);
  end;

begin
  try
    try
      if Revoked then raise ELazDesk.Create('Desktop access revoked before startup');
      fFactory(fOptions, fNeedClipboard, Services);
      if Services.Capture = nil then
        raise ELazDesk.Create('Desktop factory returned no capture');
      Source := QueryCaptureFeatures(Services.Capture);
      AppliedRate := -1;
      if fRequireGuard and (Source.Guard = nil) then
        raise ELazDesk.Create('Native desktop worker requires a guard');
      if Services.Interaction <> nil then
        fInteraction := TLdInteractionThread.Create(Self, Services.Interaction);
      if fOptions.AllowInput and (Services.Input = nil) and
        ((fInteraction = nil) or (fInteraction.fServices.Input = nil)) then
        raise ELazDesk.Create('Desktop factory returned no requested input');
      if fNeedClipboard and (Services.Clipboard = nil) and
        ((fInteraction = nil) or (fInteraction.fServices.Clipboard = nil)) then
        raise ELazDesk.Create('Desktop factory returned no requested clipboard');
      fInitial.Status := CheckGuard;
      Metadata(fInitial);
      if not Allowed(fInitial.Status) then
        raise ELazDesk.Create('Desktop access: ' + StatusText(fInitial.Status) + ' ' + fInitial.Diagnostic);
    except
      on E: Exception do
        fError := 'Desktop worker: ' + E.Message;
    end;
    fReady.SetEvent;
    if fError <> '' then
      Exit;
    repeat
      EnterCriticalSection(fLock);
      try
        Closing := fClosing or Revoked;
        RequestedRate := fCaptureRate;
        if not fDriveConfigured then
          RequestedRate := fOptions.FPS;
        if fLost then
          RequestedRate := 0;
        HaveRpc := not Closing and TakeRequest(False, Req);
        Refresh := not Closing and not HaveRpc and
          (fRefresh or (GetTickCount64 - fCheckedAt >= 100));
        NowUs := GetTickCount64 * 1000;
        AutoCapture := fCaptureRate > 0;
        DriveGeneration := fDriveGeneration;
        WaitMs := 50; // bound idle host-revocation observation
        if AutoCapture and not fLost and (fPublished.Status <> lsSuspended) and not fSuspendPending then
        begin
          if NowUs >= fDueUs then
            WaitMs := 0
          else if (fDueUs - NowUs + 999) div 1000 < WaitMs then
            WaitMs := (fDueUs - NowUs + 999) div 1000;
        end;
        HaveCapture := not Closing and not HaveRpc and not Refresh and
          ((AutoCapture and not fLost and (fPublished.Status <> lsSuspended) and not fSuspendPending and (WaitMs = 0)) or
           (not AutoCapture and not fDriveConfigured and (fCaptureState = dcsQueued)));
        if HaveCapture then
        begin
          fCaptureState := dcsRunning;
          if fLastCaptureAt <> 0 then
            ObserveTiming(fStats.CaptureInterval, GetTickCount64 - fLastCaptureAt);
          fLastCaptureAt := GetTickCount64;
          if AutoCapture then
          begin
            Period := (1000000 + fCaptureRate - 1) div fCaptureRate;
            if (fDueUs = 0) or (NowUs - fDueUs >= Period) then
              fDueUs := NowUs + Period
            else
              Inc(fDueUs, Period);
          end;
        end;
      finally
        LeaveCriticalSection(fLock);
      end;
      if Closing then
        Break;
      // Only the native owner thread may change production state.
      if (Source.Activity <> nil) and (RequestedRate <> AppliedRate) then
      begin
        try
          ControlStatus := Source.Activity.SetActivity(RequestedRate);
        except
          ControlStatus := lsFailed;
        end;
        if ControlStatus = lsOk then
          AppliedRate := RequestedRate
        else
        begin
          EnterCriticalSection(fLock);
          try
            fLost := True;
            fPublished.Status := ControlStatus;
            fCaptureResult := Default(TLdDesktopCaptureResult);
            fCaptureState := dcsIdle;
            fAutoReady := False;
            fReply := fPublished;
            fRpcPending := False;
            fReplied.SetEvent;
          finally
            LeaveCriticalSection(fLock);
          end;
          Break;
        end;
      end;
      if Refresh then
      begin
        CheckGuard;
        EnterCriticalSection(fLock);
        try
          fRefresh := False;
          Inc(fStats.GuardRefreshes);
        finally
          LeaveCriticalSection(fLock);
        end;
      end
      else if HaveRpc then
      begin
        Started := GetTickCount64;
        try
          RunCommand;
        except
          on E: Exception do
          begin
            Reply := Default(TLdDesktopReply);
            Reply.Status := lsFailed;
            Reply.Diagnostic := E.ClassName + ': ' + E.Message;
          end;
        end;
        CompleteRequest(Reply, Started);
        Req := Default(TLdDesktopRequest);
        Reply := Default(TLdDesktopReply);
      end
      else if HaveCapture then
      begin
        Started := GetTickCount64;
        try
          RunCapture;
        except
          Captured := Default(TLdDesktopCaptureResult);
          Captured.Status := lsFailed;
        end;
        if Captured.Status <> lsOk then
          Captured.Sample := Default(TLdCaptureSample);
        EnterCriticalSection(fLock);
        try
          ObserveTiming(fStats.CaptureTime, GetTickCount64 - Started);
          Inc(fStats.CaptureAttempts);
          if Captured.Status = lsAgain then
            Inc(fStats.NoFrameResults);
          if Captured.Status = lsOk then
          begin
            Inc(fStats.CapturedSamples);
            if Captured.Sample.NativeSequence <> 0 then
              if Captured.Sample.NewNativeImage then
                Inc(fStats.NewNativeImages)
              else
                Inc(fStats.UnchangedImages);
          end;
          if not (Captured.Status in [lsOk, lsAgain]) then
            Inc(fStats.CaptureFailures);
          if Captured.Status in [lsDenied, lsClosed] then
          begin
            fLost := True;
            fPublished.Status := Captured.Status;
            fCaptureResult := Default(TLdDesktopCaptureResult);
            fAutoReady := False;
          end
          else if Captured.Status = lsSuspended then
          begin
            fSuspendPending := True;
            fCaptureResult := Default(TLdDesktopCaptureResult);
            fAutoReady := False;
          end;
          if Revoked or fLost or fSuspendPending or fClosing or (DriveGeneration <> fDriveGeneration) then
          begin
            Inc(fStats.RejectedSamples);
            fCaptureState := dcsIdle;
          end
          else if AutoCapture then
          begin
            fCaptureState := dcsIdle;
            // Do not replace good pixels with an ordinary "nothing new".
            // Preserve a fatal result until the owner observes it.
            if (Captured.Status <> lsAgain) and
              (not fAutoReady or (fCaptureResult.Status = lsOk)) then
            begin
              if fAutoReady then
              begin
                Inc(fStats.SupersededCaptures);
                // The unread image may be the one that brought new pixels.
                if fCaptureResult.Sample.NewNativeImage and (Captured.Status = lsOk) then
                  Captured.Sample.NewNativeImage := True;
              end;
              fCaptureResult := Captured;
              fAutoReady := True;
            end;
          end
          else
          begin
            fCaptureResult := Captured;
            fCaptureState := dcsDone;
          end;
        finally
          LeaveCriticalSection(fLock);
        end;
        Captured := Default(TLdDesktopCaptureResult);
      end
      else
        fWake.WaitFor(WaitMs);
    until False;
  finally
    // All native resources (including interface destructor calls) stay here.
    // The interaction thread releases held keys while the guard still exists.
    try
      Interaction := nil;
      EnterCriticalSection(fLock);
      try
        fClosing := True;
        Interaction := fInteraction;
        fInteraction := nil;
      finally
        LeaveCriticalSection(fLock);
      end;
      Interaction.Free;
      try
        Authorized := Allowed(CheckGuard);
        if Authorized and (Services.Input <> nil) then
          Services.Input.ReleaseAll;
      except
      end;
      Services.Interaction := nil;
      Services.Input := nil;
      Services.Clipboard := nil;
      Services.Cursor := nil;
      Source := Default(TLdCaptureFeatures);
      if Services.Capture <> nil then
        Services.Capture.Close;
      Services.Capture := nil;
    finally
      EnterCriticalSection(fLock);
      try
        fEnded := True;
        fCaptureResult := Default(TLdDesktopCaptureResult);
        fCaptureState := dcsIdle;
        fReady.SetEvent;
        fReplied.SetEvent;
      finally
        LeaveCriticalSection(fLock);
      end;
    end;
  end;
end;

function TLdDesktopThread.Snapshot(out R: TLdDesktopReply; Poll: Boolean): TLdStatus;
var
  NowMs: QWord;
begin
  R := Default(TLdDesktopReply);
  EnterCriticalSection(fLock);
  try
    if Revoked then
      Exit(lsDenied);
    if fClosing or fEnded then
      Exit(lsClosed);
    if Poll then
      Inc(fStats.GuardPolls);
    R := fPublished;
    if fLost then
      Exit(R.Status);
    NowMs := GetTickCount64;
    if fSuspendPending then
    begin
      if Poll then
        fSuspendPending := False;
      Exit(lsSuspended);
    end;
    if (NowMs < fCheckedAt) or (NowMs - fCheckedAt >= 100) then
    begin
      if Poll then
        RequestRefresh;
      if fRefresh and (NowMs - fRefreshAt >= 5000) then
        Exit(lsFailed);
      if R.Status = lsSuspended then
        Exit(lsSuspended);
      Exit(lsAgain);
    end;
    Result := R.Status;
  finally
    LeaveCriticalSection(fLock);
  end;
end;

function TLdDesktopProxy.PollAccess: TLdStatus;
var
  R: TLdDesktopReply;
begin
  if fWorker = nil then
    Exit(lsClosed);
  Result := fWorker.Snapshot(R, True);
  fRevision := R.Revision;
  fBackend := R.Backend;
  fCapabilities := R.Capabilities;
  fDiagnostic := R.Diagnostic;
  fAccess := R.Access;
  fAccess.Status := Result;
end;

function TLdDesktopProxy.IsCurrent: Boolean;
var
  R: TLdDesktopReply;
  S: TLdStatus;
begin
  if fWorker = nil then
    Exit(False);
  S := fWorker.Snapshot(R, False);
  Result := ((S = lsOk) or (fWorker.fAllowUnverified and (S = lsUnsupported))) and
    (R.Revision = fRevision) and (R.Capabilities = fCapabilities);
end;

function TLdDesktopThread.Call(const Request: TLdDesktopRequest;
  out Reply: TLdDesktopReply): TLdStatus;
begin
  Reply := Default(TLdDesktopReply);
  EnterCriticalSection(fLock);
  try
    if Revoked then
      Exit(lsDenied);
    if fClosing or fEnded then
      Exit(lsClosed);
    // Single owner only; never queue an unbounded native command list.
    if fRpcPending then
      Exit(lsAgain);
    fReplied.ResetEvent;
    fRequest := Request;
    fRpcPending := True;
    WakeWorkers;
  finally
    LeaveCriticalSection(fLock);
  end;
  if fReplied.WaitFor(5000) <> wrSignaled then
  begin
    // A native command may still be running. Do not retry it, reuse the
    // context, publish a late capture or detach a thread with live resources.
    EnterCriticalSection(fLock);
    try
      Inc(fStats.CommandTimeouts);
      fClosing := True;
      if fOptions.Isolated and (fOptions.Revocation <> nil) then
        fOptions.Revocation.Revoke('worker command timeout');
      fRpcPending := False;
      fRequest := Default(TLdDesktopRequest);
      fReply := Default(TLdDesktopReply);
      fCaptureResult := Default(TLdDesktopCaptureResult);
      fCaptureState := dcsIdle;
      WakeWorkers;
      Reply.Status := lsFailed;
      Reply.Diagnostic := 'Native desktop command deadline exceeded (5000 ms)';
    finally
      LeaveCriticalSection(fLock);
    end;
    Exit(lsFailed);
  end;
  EnterCriticalSection(fLock);
  try
    if Revoked then
      Exit(lsDenied);
    if fEnded or fClosing then
      Exit(lsClosed);
    Reply := fReply;
    fReply := Default(TLdDesktopReply);
    Result := Reply.Status;
  finally
    LeaveCriticalSection(fLock);
  end;
end;

function TLdDesktopThread.Next(out Value: TLdDesktopCaptureResult): TLdStatus;
begin
  Value := Default(TLdDesktopCaptureResult);
  EnterCriticalSection(fLock);
  try
    if Revoked then
      Exit(lsDenied);
    if fClosing or fEnded then
      Exit(lsClosed);
    if not ((fPublished.Status = lsOk) or (fAllowUnverified and (fPublished.Status = lsUnsupported))) then
      Exit(fPublished.Status);
    Result := lsAgain;
    if fLost then
      Exit(fPublished.Status);
    if fSuspendPending then
      Exit(lsSuspended);
    if fDriveConfigured and (fCaptureRate = 0) then
      Exit(lsAgain);
    if fCaptureRate > 0 then
    begin
      if fAutoReady then
      begin
        Value := fCaptureResult;
        fCaptureResult := Default(TLdDesktopCaptureResult);
        fAutoReady := False;
        Result := Value.Status;
        if Result = lsOk then
          Inc(fStats.PublishedBytes, Length(Value.Sample.Frame.Pixels));
      end;
      Exit;
    end;
    case fCaptureState of
      dcsIdle:
        begin
          fCaptureState := dcsQueued;
          fWake.SetEvent;
        end;
      dcsDone:
        begin
          Value := fCaptureResult;
          fCaptureResult := Default(TLdDesktopCaptureResult);
          fCaptureState := dcsIdle;
          Result := Value.Status;
          if Result = lsOk then
            Inc(fStats.PublishedBytes, Length(Value.Sample.Frame.Pixels));
        end;
    end;
  finally
    LeaveCriticalSection(fLock);
  end;
end;

procedure TLdDesktopThread.SetCaptureRate(FPS: Integer);
begin
  if (FPS < 0) or (FPS > 60) then raise ELazDesk.Create('Invalid capture rate');
  EnterCriticalSection(fLock);
  try
    if fDriveConfigured and (fCaptureRate = FPS) then
      Exit;
    fDriveConfigured := True;
    fCaptureRate := FPS;
    Inc(fDriveGeneration);
    fDueUs := 0;
    fLastCaptureAt := 0;
    fAutoReady := False;
    fCaptureResult := Default(TLdDesktopCaptureResult);
    fCaptureState := dcsIdle;
    fWake.SetEvent;
  finally
    LeaveCriticalSection(fLock);
  end;
end;

procedure TLdDesktopThread.BindRevocation(const Signal: ILdDesktopRevocation);
begin
  if Signal = nil then raise ELazDesk.Create('Missing revocation signal');
  EnterCriticalSection(fLock);
  try
    if (fExtraRevocation <> nil) and (fExtraRevocation <> Signal) then
      raise ELazDesk.Create('Capture revocation already bound');
    fExtraRevocation := Signal;
    fWake.SetEvent;
  finally
    LeaveCriticalSection(fLock);
  end;
end;

procedure TLdDesktopProxy.BindRevocation(const Signal: ILdDesktopRevocation);
begin
  if fWorker <> nil then
    fWorker.BindRevocation(Signal);
end;

function TLdDesktopProxy.SetCaptureSize(MaxWidth, MaxHeight: Integer): TLdStatus;
var
  Req: TLdDesktopRequest;
  Reply: TLdDesktopReply;
begin
  if fWorker = nil then
    Exit(lsClosed);
  if (MaxWidth < 0) or (MaxHeight < 0) or (MaxWidth > LDMaxSide) or (MaxHeight > LDMaxSide) then
    Exit(lsInvalid);
  EnterCriticalSection(fWorker.fLock);
  try
    Inc(fWorker.fDriveGeneration);
    fWorker.fAutoReady := False;
    fWorker.fCaptureState := dcsIdle;
    fWorker.fCaptureResult := Default(TLdDesktopCaptureResult);
  finally
    LeaveCriticalSection(fWorker.fLock);
  end;
  Req := Default(TLdDesktopRequest);
  Req.Command := dcSize;
  Req.Width := MaxWidth;
  Req.Height := MaxHeight;
  Result := fWorker.Call(Req, Reply);
  if Result = lsOk then
    PollAccess;
end;

procedure TLdDesktopProxy.SetCaptureRate(FPS: Integer);
begin
  if fWorker <> nil then
    fWorker.SetCaptureRate(FPS);
end;

function TLdDesktopThread.Pending: Boolean;
begin
  EnterCriticalSection(fLock);
  try
    Result := not fClosing and not fEnded and (fCaptureState <> dcsIdle);
  finally
    LeaveCriticalSection(fLock);
  end;
end;

function TLdDesktopThread.WorkerStats: TLdDesktopWorkerStats;
begin
  EnterCriticalSection(fLock);
  try
    Result := fStats;
    Result.CapturePending := not fEnded and (fCaptureState <> dcsIdle);
  finally
    LeaveCriticalSection(fLock);
  end;
end;

constructor TLdDesktopProxy.Create(const Options: TLdCaptureOptions;
  Factory: TLdDesktopServicesFactory; NeedClipboard, AllowUnverified, RequireGuard: Boolean);
begin
  inherited Create;
  fWorker := TLdDesktopThread.Create(Options, Factory, NeedClipboard, AllowUnverified, RequireGuard);
  fRevision := fWorker.fInitial.Revision;
  fBackend := fWorker.fInitial.Backend;
  fDiagnostic := fWorker.fInitial.Diagnostic;
  fAccess := fWorker.fInitial.Access;
  fCapabilities := fWorker.fInitial.Capabilities;
end;

destructor TLdDesktopProxy.Destroy;
begin
  Close;
  inherited Destroy;
end;

function TLdDesktopProxy.Request(Command: TLdDesktopCommand; out Reply: TLdDesktopReply): TLdStatus;
var
  Req: TLdDesktopRequest;
begin
  Reply := Default(TLdDesktopReply);
  if fWorker = nil then
    Exit(lsClosed);
  Req := Default(TLdDesktopRequest);
  Req.Command := Command;
  Req.Revision := fRevision;
  Result := fWorker.Call(Req, Reply);
end;

function TLdDesktopProxy.CheckAccess: TLdStatus;
var
  Reply: TLdDesktopReply;
begin
  Result := Request(dcGuard, Reply);
  if Reply.Backend <> '' then
  begin
    fRevision := Reply.Revision;
    fBackend := Reply.Backend;
    fDiagnostic := Reply.Diagnostic;
    fAccess := Reply.Access;
    fCapabilities := Reply.Capabilities;
  end
  else if Reply.Diagnostic <> '' then
    fDiagnostic := Reply.Diagnostic;
end;

function TLdDesktopProxy.AccessDetails: TLdDesktopAccessInfo;
begin
  Result := fAccess;
end;

function TLdDesktopProxy.NextSample(out Sample: TLdCaptureSample): TLdStatus;
var
  Captured: TLdDesktopCaptureResult;
begin
  Sample := Default(TLdCaptureSample);
  if fWorker = nil then
    Exit(lsClosed);
  Result := fWorker.Next(Captured);
  if Result <> lsOk then
  begin
    if Result = lsSuspended then
      PollAccess;
    Exit;
  end;
  // The session checks access again before publication. This snapshot can
  // never be relabelled with a newer revision or a different layout.
  if (Captured.Revision <> fRevision) or not IsCurrent then
  begin
    PollAccess;
    Exit(lsAgain);
  end;
  Sample := Captured.Sample;
  Sample.DesktopRevision := Captured.Revision;
  Sample.PublishedAtMs := GetTickCount64;
  fLastInfo := Sample.Frame.Info;
  fLastLayout := Sample.Layout;
  fLastLayout.Items := Copy(Sample.Layout.Items);
  fLastRevision := Captured.Revision;
end;

function TLdDesktopProxy.Next(out Frame: TLdFrame): TLdStatus;
var
  Sample: TLdCaptureSample;
begin
  Result := NextSample(Sample);
  Frame := Sample.Frame;
end;

function TLdDesktopProxy.DescribeLayout(const Info: TLdFrameInfo;
  out Layout: TLdDisplayLayout): TLdStatus;
begin
  Layout := Default(TLdDisplayLayout);
  if fWorker = nil then
    Exit(lsClosed);
  if (fLastInfo.Sequence = 0) or (Info.Sequence <> fLastInfo.Sequence) or
     (Info.Width <> fLastInfo.Width) or (Info.Height <> fLastInfo.Height) or
     (Info.Format <> fLastInfo.Format) or (Info.Stride <> fLastInfo.Stride) or
     (fLastRevision <> fRevision) then
       Exit(lsInvalid);
  Layout := fLastLayout;
  Layout.Items := Copy(fLastLayout.Items, 0, Length(fLastLayout.Items));
  Result := lsOk;
end;

function TLdDesktopProxy.Pending: Boolean;
begin
  Result := (fWorker <> nil) and fWorker.Pending;
end;

function TLdDesktopProxy.Backend: string;
begin
  Result := fBackend;
end;

function TLdDesktopProxy.Capabilities: TLdCapabilities;
begin
  Result := fCapabilities;
end;

procedure TLdDesktopProxy.Close;
begin
  FreeAndNil(fWorker);
  fCapabilities := [];
  fLastInfo := Default(TLdFrameInfo);
  fLastLayout := Default(TLdDisplayLayout);
end;

function TLdDesktopProxy.Revision: QWord;
begin
  Result := fRevision;  // valid only after CheckAccess on this owner
end;

function TLdDesktopProxy.GuardDiagnostic: string;
begin
  Result := fDiagnostic;
end;

function TLdDesktopProxy.ReadCursor(out Cursor: TLdCursor): TLdStatus;
var
  Reply: TLdDesktopReply;
begin
  Result := Request(dcCursor, Reply);
  Cursor := Reply.Cursor;
end;

function TLdDesktopProxy.Inject(const E: TLdInputEvent): TLdStatus;
var
  Req: TLdDesktopRequest;
  Reply: TLdDesktopReply;
begin
  if fWorker = nil then
    Exit(lsClosed);
  if not ValidInput(E) then
    Exit(lsInvalid);
  Req := Default(TLdDesktopRequest);
  Req.Command := dcInject;
  Req.Revision := fRevision;
  Req.Input := E;
  Result := fWorker.Call(Req, Reply);
end;

procedure TLdDesktopProxy.ReleaseAll;
var
  Reply: TLdDesktopReply;
begin
  Request(dcRelease, Reply);
end;

function TLdDesktopProxy.RetryRelease: TLdStatus;
var
  Reply: TLdDesktopReply;
begin
  Result := Request(dcRecover, Reply);
end;

procedure TLdDesktopProxy.Pump;
var
  Reply: TLdDesktopReply;
begin
  Request(dcClipPump, Reply);
end;

function TLdDesktopProxy.ReadText(out Text: RawByteString): TLdStatus;
var
  Reply: TLdDesktopReply;
begin
  Result := Request(dcClipRead, Reply);
  Text := '';
  if Result = lsOk then
    Text := Reply.Text;
end;

function TLdDesktopProxy.WriteText(const Text: RawByteString): TLdStatus;
var
  Req: TLdDesktopRequest;
  Reply: TLdDesktopReply;
begin
  if fWorker = nil then
    Exit(lsClosed);
  if not ValidText(Text) then
    Exit(lsInvalid);
  Req := Default(TLdDesktopRequest);
  Req.Command := dcClipWrite;
  Req.Revision := fRevision;
  Req.Text := Text;
  Result := fWorker.Call(Req, Reply);
end;

procedure TLdDesktopProxy.CancelRead;
var
  Reply: TLdDesktopReply;
begin
  Request(dcClipCancel, Reply);
end;

function TLdDesktopProxy.WorkerStats: TLdDesktopWorkerStats;
begin
  Result := Default(TLdDesktopWorkerStats);
  if fWorker <> nil then
    Result := fWorker.WorkerStats;
end;

function CreateDesktopWorker(const Options: TLdCaptureOptions;
  Factory: TLdDesktopServicesFactory; NeedClipboard, AllowUnverified,
  RequireGuard: Boolean): ILdCapture;
begin
  Result := TLdDesktopProxy.Create(Options, Factory, NeedClipboard, AllowUnverified, RequireGuard);
end;

end.

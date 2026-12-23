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
  /// All services are created, called and destroyed on ONE worker thread.
  // The factory must not return previously created thread-affine resources.
  TLdDesktopServices = record
    Capture: ILdCapture;
    Cursor: ILdCursorProvider;
    Input: ILdInputInjector;
    Clipboard: ILdClipboard;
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
      Capture: ILdCapture;
      Drive: ILdCaptureDrive;
      Size: ILdCaptureSize;
      Poll: ILdDesktopPoll;
      Samples: ILdCaptureSample;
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
      fSources[I].Capture := Services.Capture;
      if not Supports(Services.Capture, ILdCaptureDrive, fSources[I].Drive) or
         not Supports(Services.Capture, ILdCaptureSample, fSources[I].Samples) or
         not Supports(Services.Capture, ILdDesktopPoll, fSources[I].Poll) then
        raise ELazDesk.Create('Source does not support autonomous guarded capture');
      Supports(Services.Capture, ILdCaptureSize, fSources[I].Size);
      Supports(Services.Capture, ILdDesktopWorkerMetrics, fSources[I].Metrics);
      fSources[I].Attested := O.AllowUnverifiedGuard;
      fSources[I].Rate := O.FPS;
      fSources[I].Drive.SetCaptureRate(O.FPS);
      Services := Default(TLdDesktopServices);
    end;
  except
    Close;
    raise;
  end;
end;

procedure TLdCaptureEngine.Pause;
var I: Integer;
begin
  fPaused := True;
  for I := 0 to High(fSources) do fSources[I].Drive.SetCaptureRate(0);
end;

procedure TLdCaptureEngine.Resume;
var I: Integer;
begin
  if fClosed then Exit;
  for I := 0 to High(fSources) do
  begin
    fSources[I].LastPublishUs := 0;
    fSources[I].Drive.SetCaptureRate(fSources[I].Rate);
  end;
  fPaused := False;
end;

procedure TLdCaptureEngine.Close;
var I: Integer;
begin
  if fClosed then Exit;
  fClosed := True;
  if fRevocation <> nil then fRevocation.Revoke('Capture engine closed');
  for I := 0 to High(fSources) do
    if fSources[I].Capture <> nil then fSources[I].Capture.Close;
  SetLength(fSources, 0);
end;

function TLdCaptureEngine.SetRate(Index, FPS: Integer): TLdStatus;
begin
  if fClosed then Exit(lsClosed);
  if not ValidIndex(Index) or (FPS < 1) or (FPS > 60) then Exit(lsInvalid);
  fSources[Index].Rate := FPS;
  if not fPaused then fSources[Index].Drive.SetCaptureRate(FPS);
  Result := lsOk;
end;

function TLdCaptureEngine.SetSize(Index, MaxWidth, MaxHeight: Integer): TLdStatus;
begin
  if fClosed then Exit(lsClosed);
  if not ValidIndex(Index) then Exit(lsInvalid);
  if fSources[Index].Size = nil then Exit(lsUnsupported);
  Result := fSources[Index].Size.SetCaptureSize(MaxWidth, MaxHeight);
end;

function TLdCaptureEngine.TryGetLatest(Index, PublishFPS: Integer; out Sample: TLdCaptureSample): TLdStatus;
var
  NowUs: QWord;
  Reason: string;
begin
  Sample := Default(TLdCaptureSample);
  if fClosed then Exit(lsClosed);
  if fRevocation.Revoked(Reason) then Exit(lsDenied);
  if not ValidIndex(Index) or (PublishFPS < 1) or (PublishFPS > 60) then Exit(lsInvalid);
  Result := fSources[Index].Poll.PollAccess;
  if (Result <> lsOk) and not (fSources[Index].Attested and (Result = lsUnsupported)) then Exit;
  if fPaused then Exit(lsSuspended);
  NowUs := GetTickCount64 * 1000;
  if (fSources[Index].LastPublishUs <> 0) and
     (NowUs - fSources[Index].LastPublishUs < QWord((1000000+PublishFPS-1) div PublishFPS)) then Exit(lsAgain);
  Result := fSources[Index].Samples.NextSample(Sample);
  if Result <> lsOk then Exit;
  if not fSources[Index].Poll.IsCurrent or fRevocation.Revoked(Reason) then
  begin
    Sample := Default(TLdCaptureSample);
    if fRevocation.Revoked(Reason) then Exit(lsDenied);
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
  if fClosed then Exit(lsClosed);
  if not ValidIndex(Index) then Exit(lsInvalid);
  Backend := fSources[Index].Capture.Backend;
  if fSources[Index].Metrics = nil then Exit(lsUnsupported);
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
    SourceGeneration, NativeSequence, NativeTimeNs, PublishedAtMs: QWord;
    NewNativeImage, ProtectedMasked: Boolean;
    Frame: TLdFrame;
    Layout: TLdDisplayLayout;
    Damage: TLdFrameDamage;
    NativeDamageKnown: Boolean;
    NativeDamageCount: Integer;
    Sources: TLdCaptureSourceMetricsArray;
    CursorSampled: Boolean;
    Cursor: TLdCursor;
  end;
  TLdDesktopCaptureState = (dcsIdle, dcsQueued, dcsRunning, dcsDone);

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
    fLastInfo: TLdFrameInfo;
    fLastLayout: TLdDisplayLayout;
    fLastDamage: TLdFrameDamage;
    fCursorSampled: Boolean;
    fLastCursor: TLdCursor;
    fLastRevision: QWord;
    fLastSample: TLdCaptureSample;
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
  TWorkerRevocation = class(TInterfacedObject,ILdDesktopRevocation)
  private
    FParent,FLocal: ILdDesktopRevocation;
  public
    constructor Create(const Parent: ILdDesktopRevocation);
    procedure Revoke(const Reason: string);
    function Revoked(out Reason: string):Boolean;
  end;

constructor TWorkerRevocation.Create(const Parent: ILdDesktopRevocation);
begin
  inherited Create;
  FParent:=Parent; FLocal:=CreateDesktopRevocation;
end;
procedure TWorkerRevocation.Revoke(const Reason:string);
begin FLocal.Revoke(Reason); end;
function TWorkerRevocation.Revoked(out Reason:string):Boolean;
begin Result:=FLocal.Revoked(Reason) or ((FParent<>nil) and FParent.Revoked(Reason)); end;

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
  if Options.Isolated then fOptions.Revocation:=TWorkerRevocation.Create(Options.Revocation);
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
      if fOptions.Isolated and (fOptions.Revocation<>nil) then fOptions.Revocation.Revoke('worker closing');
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
var Reason: string;
begin
  EnterCriticalSection(fLock);
  try
    Result := ((fOptions.Revocation <> nil) and fOptions.Revocation.Revoked(Reason)) or
      ((fExtraRevocation <> nil) and fExtraRevocation.Revoked(Reason));
  finally
    LeaveCriticalSection(fLock);
  end;
end;

procedure TLdDesktopThread.Execute;
var
  Services: TLdDesktopServices;
  Guard: ILdDesktopGuard;
  RevisionProvider: ILdDesktopRevision;
  Diagnostics: ILdDesktopGuardDiagnostics;
  Details: ILdDesktopAccessDetails;
  LayoutProvider: ILdCaptureLayout;
  Activity: ILdCaptureActivity;
  SizeControl: ILdCaptureSize;
  SampleProvider: ILdCaptureSample;
  RequestedRate, AppliedRate: Integer;
  Recovery: ILdInputRecovery;
  Cancel: ILdClipboardCancel;
  Req: TLdDesktopRequest;
  Reply: TLdDesktopReply;
  Captured: TLdDesktopCaptureResult;
  HaveRpc, HaveCapture, Refresh, Closing, Authorized, AutoCapture: Boolean;
  StartRevision, EndRevision, Started, DriveGeneration, NowUs, Period: QWord;
  WaitMs: Cardinal;
  GuardStatus, ControlStatus: TLdStatus;

  function CurrentRevision: QWord;
  begin
    Result := 0;
    if RevisionProvider <> nil then
      Result := RevisionProvider.Revision;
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
      else if Guard <> nil then R.Status := Guard.CheckAccess;
      Metadata(R);
      if Revoked then
      begin
        R.Status := lsDenied;
        R.Access.Revoked := True;
        R.Diagnostic := 'Desktop access revoked by host';
      end;
      if R.Access.Revoked then R.Status := lsDenied;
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
        if R.Access.NativeCheckKnown then fCheckedAt := R.Access.NativeCheckedAt;
        if R.Status = lsSuspended then fSuspendPending := True;
        if fLost or fSuspendPending then
        begin
          fCaptureResult := Default(TLdDesktopCaptureResult);
          fAutoReady := False;
          if fCaptureState <> dcsRunning then fCaptureState := dcsIdle;
        end;
      end;
      Result := fPublished.Status;
    finally
      LeaveCriticalSection(fLock);
    end;
  end;

  function Allowed(S: TLdStatus): Boolean;
  begin
    Result := (S = lsOk) or (fAllowUnverified and (S = lsUnsupported));
  end;

  procedure Metadata(var R: TLdDesktopReply);
  begin
    R.Revision := CurrentRevision;
    R.Backend := Services.Capture.Backend;
    R.Capabilities := Services.Capture.Capabilities;
    if Services.Clipboard <> nil then
      Include(R.Capabilities, capClipboard);
    if Diagnostics <> nil then
      R.Diagnostic := Diagnostics.GuardDiagnostic;
    if Supports(Guard, ILdDesktopAccessDetails, Details) then
      R.Access := Details.AccessDetails;
    Details := nil;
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
      dcInject:
        if Services.Input <> nil then
          Reply.Status := Services.Input.Inject(Req.Input);
      dcRelease:
        if Services.Input <> nil then
        begin
          Services.Input.ReleaseAll;
          Reply.Status := lsOk;
        end;
      dcRecover:
        if Services.Input <> nil then
        begin
          Reply.Status := lsOk;
          if Supports(Services.Input, ILdInputRecovery, Recovery) then
            Reply.Status := Recovery.RetryRelease;
          Recovery := nil;
        end;
      dcSize:
        if Supports(Services.Capture, ILdCaptureSize, SizeControl) then
        begin
          Reply.Status := SizeControl.SetCaptureSize(Req.Width, Req.Height);
          SizeControl := nil;
        end;
      dcClipPump:
        if Services.Clipboard <> nil then
        begin
          Services.Clipboard.Pump;
          Reply.Status := lsOk;
        end;
      dcClipRead:
        if Services.Clipboard <> nil then
          Reply.Status := Services.Clipboard.ReadText(Reply.Text);
      dcClipWrite:
        if Services.Clipboard <> nil then
          Reply.Status := Services.Clipboard.WriteText(Req.Text);
      dcClipCancel:
        if Supports(Services.Clipboard, ILdClipboardCancel, Cancel) then
        begin
          Cancel.CancelRead;
          Cancel := nil;
          Reply.Status := lsOk;
        end;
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

  procedure RunCapture;
  var
    DamageProvider: ILdCaptureDamage;
    NativeSample: TLdCaptureSample;
  begin
    Captured := Default(TLdDesktopCaptureResult);
    Captured.Status := lsDenied;
    GuardStatus := CheckGuard;
    if not Allowed(GuardStatus) then
    begin
      Captured.Status := GuardStatus;
      Exit;
    end;
    StartRevision := CurrentRevision;
    if SampleProvider <> nil then
    begin
      Captured.Status := SampleProvider.NextSample(NativeSample);
      if Captured.Status = lsOk then
      begin
        if not ValidCaptureSample(NativeSample) or
           ((RevisionProvider <> nil) and (NativeSample.DesktopRevision <> StartRevision)) then
          Captured.Status := lsAgain
        else
        begin
          Captured.Frame := NativeSample.Frame;
          Captured.Layout := NativeSample.Layout;
          Captured.Damage := NativeSample.Damage;
          Captured.NativeDamageKnown:=NativeSample.NativeDamageKnown;
          Captured.NativeDamageCount:=NativeSample.NativeDamageCount;
          if Length(NativeSample.Sources)<=LDMaxDisplays then Captured.Sources:=Copy(NativeSample.Sources);
          Captured.SourceGeneration := NativeSample.SourceGeneration;
          Captured.NativeSequence := NativeSample.NativeSequence;
          Captured.NativeTimeNs := NativeSample.NativeTimeNs;
          Captured.NewNativeImage := NativeSample.NewNativeImage;
          Captured.ProtectedMasked := NativeSample.ProtectedMasked;
          Captured.CursorSampled := NativeSample.CursorSampled;
          Captured.Cursor := NativeSample.Cursor;
        end;
      end;
    end
    else
      Captured.Status := Services.Capture.Next(Captured.Frame);
    GuardStatus := CheckGuard;
    if not Allowed(GuardStatus) then
      Captured.Status := GuardStatus
    else if StartRevision <> CurrentRevision then
      Captured.Status := lsAgain;
    if Captured.Status <> lsOk then
      Exit;
    if not ValidFrame(Captured.Frame) then
    begin
      Captured.Status := lsInvalid;
      Exit;
    end;
    if SampleProvider = nil then
    begin
      Captured.SourceGeneration := StartRevision;
      if Captured.SourceGeneration = 0 then Captured.SourceGeneration := 1;
      if Supports(Services.Capture, ILdCaptureDamage, DamageProvider) then
        if DamageProvider.DescribeDamage(Captured.Frame.Info, Captured.Damage) <> lsOk then
          Captured.Damage := Default(TLdFrameDamage);
      Captured.Layout := SurfaceLayout(Captured.Frame.Info.Width, Captured.Frame.Info.Height);
    end;
    if (SampleProvider = nil) and (LayoutProvider <> nil) then
    begin
      Captured.Status := LayoutProvider.DescribeLayout(Captured.Frame.Info, Captured.Layout);
      if Captured.Status = lsUnsupported then
      begin
        Captured.Layout := SurfaceLayout(Captured.Frame.Info.Width, Captured.Frame.Info.Height);
        Captured.Status := lsOk;
      end;
    end;
    if not Captured.CursorSampled and fOptions.SeparateCursor and (Services.Cursor <> nil) and
       not (capCursorEmbedded in Services.Capture.Capabilities) then
    begin
      Captured.CursorSampled := True;
      if Services.Cursor.ReadCursor(Captured.Cursor) <> lsOk then
        Captured.Cursor := Default(TLdCursor);
    end;
    GuardStatus := CheckGuard;
    if not Allowed(GuardStatus) then
      Captured.Status := GuardStatus
    else
    begin
      EndRevision := CurrentRevision;
      if StartRevision <> EndRevision then
        Captured.Status := lsAgain;
      Captured.Revision := EndRevision;
    end;
    if (Captured.Status = lsOk) and (not ValidDisplayLayout(Captured.Layout) or
       (Captured.Layout.Width <> Captured.Frame.Info.Width) or
       (Captured.Layout.Height <> Captured.Frame.Info.Height)) then
      Captured.Status := lsInvalid;
  end;

begin
  try
    try
      if Revoked then raise ELazDesk.Create('Desktop access revoked before startup');
      fFactory(fOptions, fNeedClipboard, Services);
      if Services.Capture = nil then
        raise ELazDesk.Create('Desktop factory returned no capture');
      Supports(Services.Capture, ILdDesktopGuard, Guard);
      Supports(Services.Capture, ILdDesktopRevision, RevisionProvider);
      Supports(Services.Capture, ILdDesktopGuardDiagnostics, Diagnostics);
      Supports(Services.Capture, ILdCaptureLayout, LayoutProvider);
      Supports(Services.Capture, ILdCaptureSample, SampleProvider);
      Supports(Services.Capture, ILdCaptureActivity, Activity);
      AppliedRate := -1;
      if fRequireGuard and (Guard = nil) then
        raise ELazDesk.Create('Native desktop worker requires a guard');
      if fOptions.AllowInput and (Services.Input = nil) then
        raise ELazDesk.Create('Desktop factory returned no requested input');
      if fNeedClipboard and (Services.Clipboard = nil) then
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
        if not fDriveConfigured then RequestedRate := fOptions.FPS;
        if fLost then RequestedRate := 0;
        HaveRpc := not Closing and fRpcPending;
        Refresh := not Closing and not HaveRpc and
          (fRefresh or (GetTickCount64 - fCheckedAt >= 100));
        NowUs := GetTickCount64*1000;
        AutoCapture := fCaptureRate > 0;
        DriveGeneration := fDriveGeneration;
        WaitMs := 50; // bound idle host-revocation observation
        if AutoCapture and not fLost and (fPublished.Status <> lsSuspended) and not fSuspendPending then
        begin
          if NowUs >= fDueUs then WaitMs := 0
          else if (fDueUs-NowUs+999) div 1000 < WaitMs then
            WaitMs := (fDueUs-NowUs+999) div 1000;
        end;
        HaveCapture := not Closing and not HaveRpc and not Refresh and
          ((AutoCapture and not fLost and (fPublished.Status <> lsSuspended) and not fSuspendPending and (WaitMs = 0)) or
           (not AutoCapture and not fDriveConfigured and (fCaptureState = dcsQueued)));
        if HaveRpc then
        begin
          Req := fRequest;
          fRequest := Default(TLdDesktopRequest);
          fRpcPending := False;
        end
        else if HaveCapture then
        begin
          fCaptureState := dcsRunning;
          if fLastCaptureAt<>0 then ObserveTiming(fStats.CaptureInterval,GetTickCount64-fLastCaptureAt);
          fLastCaptureAt := GetTickCount64;
          if AutoCapture then
          begin
            Period := (1000000+fCaptureRate-1) div fCaptureRate;
            if (fDueUs = 0) or (NowUs-fDueUs >= Period) then fDueUs := NowUs+Period
            else Inc(fDueUs,Period);
          end;
        end;
      finally
        LeaveCriticalSection(fLock);
      end;
      if Closing then
        Break;
      // Only the native owner thread may change production state.
      if (Activity <> nil) and (RequestedRate <> AppliedRate) then
      begin
        try
          ControlStatus := Activity.SetActivity(RequestedRate);
        except
          ControlStatus := lsFailed;
        end;
        if ControlStatus = lsOk then AppliedRate := RequestedRate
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
        EnterCriticalSection(fLock);
        try
          ObserveTiming(fStats.CommandTime, GetTickCount64 - Started);
          if not (Reply.Status in [lsOk, lsAgain, lsUnsupported]) then
            Inc(fStats.CommandFailures);
          if not fClosing then
            fReply := Reply;
          fReplied.SetEvent;
        finally
          LeaveCriticalSection(fLock);
        end;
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
        begin
          Captured.Frame := Default(TLdFrame);
          Captured.Layout := Default(TLdDisplayLayout);
        end;
        EnterCriticalSection(fLock);
        try
          ObserveTiming(fStats.CaptureTime, GetTickCount64 - Started);
          Inc(fStats.CaptureAttempts);
          if Captured.Status = lsAgain then Inc(fStats.NoFrameResults);
          if Captured.Status = lsOk then
          begin
            Inc(fStats.CapturedSamples);
            if Captured.NativeSequence <> 0 then
              if Captured.NewNativeImage then Inc(fStats.NewNativeImages)
              else Inc(fStats.UnchangedImages);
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
              if fAutoReady then Inc(fStats.SupersededCaptures);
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
    try
      try
        Authorized := Allowed(CheckGuard);
        if Authorized and (Services.Input <> nil) then
          Services.Input.ReleaseAll;
      except
      end;
      Recovery := nil;
      Cancel := nil;
      Services.Input := nil;
      Services.Clipboard := nil;
      Services.Cursor := nil;
      Activity := nil;
      SampleProvider := nil;
      LayoutProvider := nil;
      Diagnostics := nil;
      RevisionProvider := nil;
      Guard := nil;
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
    if Revoked then Exit(lsDenied);
    if fClosing or fEnded then Exit(lsClosed);
    if Poll then Inc(fStats.GuardPolls);
    R := fPublished;
    if fLost then Exit(R.Status);
    NowMs := GetTickCount64;
    if fSuspendPending then
    begin
      if Poll then fSuspendPending := False;
      Exit(lsSuspended);
    end;
    if (NowMs < fCheckedAt) or (NowMs - fCheckedAt >= 100) then
    begin
      if Poll and not fRefresh then
      begin
        fRefreshAt := NowMs;
        fRefresh := True;
        fWake.SetEvent;
      end;
      if fRefresh and (NowMs - fRefreshAt >= 5000) then Exit(lsFailed);
      if R.Status = lsSuspended then Exit(lsSuspended);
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
  if fWorker = nil then Exit(lsClosed);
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
  if fWorker = nil then Exit(False);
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
    if Revoked then Exit(lsDenied);
    if fClosing or fEnded then
      Exit(lsClosed);
    // Single owner only; never queue an unbounded native command list.
    if fRpcPending then
      Exit(lsAgain);
    fReplied.ResetEvent;
    fRequest := Request;
    fRpcPending := True;
    fWake.SetEvent;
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
      if fOptions.Isolated and (fOptions.Revocation<>nil) then fOptions.Revocation.Revoke('worker command timeout');
      fRpcPending := False;
      fRequest := Default(TLdDesktopRequest);
      fReply := Default(TLdDesktopReply);
      fCaptureResult := Default(TLdDesktopCaptureResult);
      fCaptureState := dcsIdle;
      fWake.SetEvent;
      Reply.Status := lsFailed;
      Reply.Diagnostic := 'Native desktop command deadline exceeded (5000 ms)';
    finally
      LeaveCriticalSection(fLock);
    end;
    Exit(lsFailed);
  end;
  EnterCriticalSection(fLock);
  try
    if Revoked then Exit(lsDenied);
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
    if Revoked then Exit(lsDenied);
    if fClosing or fEnded then
      Exit(lsClosed);
    if not ((fPublished.Status = lsOk) or (fAllowUnverified and (fPublished.Status = lsUnsupported))) then
      Exit(fPublished.Status);
    Result := lsAgain;
    if fLost then Exit(fPublished.Status);
    if fSuspendPending then Exit(lsSuspended);
    if fDriveConfigured and (fCaptureRate = 0) then Exit(lsAgain);
    if fCaptureRate > 0 then
    begin
      if fAutoReady then
      begin
        Value := fCaptureResult;
        fCaptureResult := Default(TLdDesktopCaptureResult);
        fAutoReady := False;
        Result := Value.Status;
        if Result = lsOk then Inc(fStats.PublishedBytes, Length(Value.Frame.Pixels));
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
          if Result = lsOk then Inc(fStats.PublishedBytes, Length(Value.Frame.Pixels));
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
    if fDriveConfigured and (fCaptureRate = FPS) then Exit;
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
  if fWorker <> nil then fWorker.BindRevocation(Signal);
end;

function TLdDesktopProxy.SetCaptureSize(MaxWidth, MaxHeight: Integer): TLdStatus;
var
  Req: TLdDesktopRequest;
  Reply: TLdDesktopReply;
begin
  if fWorker = nil then Exit(lsClosed);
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
  if Result = lsOk then PollAccess;
end;

procedure TLdDesktopProxy.SetCaptureRate(FPS: Integer);
begin
  if fWorker <> nil then fWorker.SetCaptureRate(FPS);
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

function TLdDesktopProxy.Next(out Frame: TLdFrame): TLdStatus;
var
  Captured: TLdDesktopCaptureResult;
begin
  Frame := Default(TLdFrame);
  if fWorker = nil then
    Exit(lsClosed);
  Result := fWorker.Next(Captured);
  if Result <> lsOk then
  begin
    if Result = lsSuspended then PollAccess;
    Exit;
  end;
  // The session checks access again before publication. This snapshot can
  // never be relabelled with a newer revision or a different layout.
  if (Captured.Revision <> fRevision) or not IsCurrent then
  begin
    PollAccess;
    Exit(lsAgain);
  end;
  Frame := Captured.Frame;
  fLastInfo := Frame.Info;
  fLastLayout := Captured.Layout;
  fLastDamage := Captured.Damage;
  fLastCursor := Captured.Cursor;
  fCursorSampled := Captured.CursorSampled;
  fLastRevision := Captured.Revision;
  fLastSample := Default(TLdCaptureSample);
  fLastSample.SourceGeneration := Captured.SourceGeneration;
  fLastSample.NativeSequence := Captured.NativeSequence;
  fLastSample.NativeTimeNs := Captured.NativeTimeNs;
  fLastSample.NewNativeImage := Captured.NewNativeImage;
  fLastSample.ProtectedMasked := Captured.ProtectedMasked;
  fLastSample.NativeDamageKnown:=Captured.NativeDamageKnown;
  fLastSample.NativeDamageCount:=Captured.NativeDamageCount;
  fLastSample.Sources:=Captured.Sources;
  fLastSample.PublishedAtMs := GetTickCount64;
end;

function TLdDesktopProxy.NextSample(out Sample: TLdCaptureSample): TLdStatus;
begin
  Sample := Default(TLdCaptureSample);
  Result := Next(Sample.Frame);
  if Result <> lsOk then
    Exit;
  Sample.CursorSampled := fCursorSampled;
  Sample.Cursor := fLastCursor;
  Sample.Layout := fLastLayout;
  Sample.Layout.Items := Copy(fLastLayout.Items);
  Sample.DesktopRevision := fLastRevision;
  Sample.Damage := fLastDamage;
  Sample.Damage.Areas := Copy(fLastDamage.Areas);
  Sample.SourceGeneration := fLastSample.SourceGeneration;
  Sample.NativeSequence := fLastSample.NativeSequence;
  Sample.NativeTimeNs := fLastSample.NativeTimeNs;
  Sample.NewNativeImage := fLastSample.NewNativeImage;
  Sample.ProtectedMasked := fLastSample.ProtectedMasked;
  Sample.NativeDamageKnown:=fLastSample.NativeDamageKnown;
  Sample.NativeDamageCount:=fLastSample.NativeDamageCount;
  Sample.Sources:=Copy(fLastSample.Sources);
  Sample.PublishedAtMs := fLastSample.PublishedAtMs;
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
  fLastCursor := Default(TLdCursor);
  fLastSample:=Default(TLdCaptureSample);
  fLastDamage:=Default(TLdFrameDamage);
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

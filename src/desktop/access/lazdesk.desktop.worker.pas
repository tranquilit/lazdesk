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
    CapturePending: Boolean;
  end;

  /// Optional interface for retrieving native desktop worker counters.
  ILdDesktopWorkerMetrics = interface
    ['{4D73B1BE-C641-4279-9C3A-1975E63F238B}']
    /// Return a snapshot of the worker's command and timing statistics.
    function WorkerStats: TLdDesktopWorkerStats;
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
    dcClipPump, dcClipRead, dcClipWrite, dcClipCancel);
  TLdDesktopRequest = record
    Command: TLdDesktopCommand;
    Revision: QWord;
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
    Frame: TLdFrame;
    Layout: TLdDisplayLayout;
    Damage: TLdFrameDamage;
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
    fDriveGeneration, fDueUs, fLastCaptureAt: QWord;
    fAutoReady: Boolean;
    fCaptureResult: TLdDesktopCaptureResult;
    fStats: TLdDesktopWorkerStats;
    function Snapshot(out R: TLdDesktopReply; Poll: Boolean): TLdStatus;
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
    function WorkerStats: TLdDesktopWorkerStats;
  end;

  TLdDesktopProxy = class(TInterfacedObject, ILdCapture, ILdCapturePending, ILdCaptureSample,
    ILdCaptureLayout, ILdCaptureDrive, ILdDesktopGuard, ILdDesktopRevision, ILdDesktopGuardDiagnostics,
    ILdDesktopAccessDetails, ILdDesktopPoll,
    ILdCursorProvider, ILdInputInjector, ILdInputRecovery, ILdClipboard, ILdClipboardCancel,
    ILdDesktopWorkerMetrics)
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
    function Request(Command: TLdDesktopCommand; out Reply: TLdDesktopReply): TLdStatus;
  public
    constructor Create(const Options: TLdCaptureOptions; Factory: TLdDesktopServicesFactory;
      NeedClipboard, AllowUnverified, RequireGuard: Boolean);
    destructor Destroy; override;
    function Next(out Frame: TLdFrame): TLdStatus;
    function NextSample(out Sample: TLdCaptureSample): TLdStatus;
    function Pending: Boolean;
    procedure SetCaptureRate(FPS: Integer);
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

constructor TLdDesktopThread.Create(const Options: TLdCaptureOptions;
  Factory: TLdDesktopServicesFactory; NeedClipboard, AllowUnverified, RequireGuard: Boolean);
begin
  inherited Create(True);
  InitCriticalSection(fLock);
  FreeOnTerminate := False;
  if not Assigned(Factory) then
    raise ELazDesk.Create('Missing desktop services factory');
  fOptions := Options;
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

procedure TLdDesktopThread.Execute;
var
  Services: TLdDesktopServices;
  Guard: ILdDesktopGuard;
  RevisionProvider: ILdDesktopRevision;
  Diagnostics: ILdDesktopGuardDiagnostics;
  Details: ILdDesktopAccessDetails;
  LayoutProvider: ILdCaptureLayout;
  Recovery: ILdInputRecovery;
  Cancel: ILdClipboardCancel;
  Req: TLdDesktopRequest;
  Reply: TLdDesktopReply;
  Captured: TLdDesktopCaptureResult;
  HaveRpc, HaveCapture, Refresh, Closing, Authorized, AutoCapture: Boolean;
  StartRevision, EndRevision, Started, DriveGeneration, NowUs, Period: QWord;
  WaitMs: Cardinal;
  GuardStatus: TLdStatus;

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
      if Guard <> nil then R.Status := Guard.CheckAccess;
      Metadata(R);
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
    if Supports(Services.Capture, ILdCaptureDamage, DamageProvider) then
      if DamageProvider.DescribeDamage(Captured.Frame.Info, Captured.Damage) <> lsOk then
        Captured.Damage := Default(TLdFrameDamage);
    Captured.Layout := SurfaceLayout(Captured.Frame.Info.Width, Captured.Frame.Info.Height);
    if LayoutProvider <> nil then
    begin
      Captured.Status := LayoutProvider.DescribeLayout(Captured.Frame.Info, Captured.Layout);
      if Captured.Status = lsUnsupported then
      begin
        Captured.Layout := SurfaceLayout(Captured.Frame.Info.Width, Captured.Frame.Info.Height);
        Captured.Status := lsOk;
      end;
    end;
    if fOptions.SeparateCursor and (Services.Cursor <> nil) and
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
      fFactory(fOptions, fNeedClipboard, Services);
      if Services.Capture = nil then
        raise ELazDesk.Create('Desktop factory returned no capture');
      Supports(Services.Capture, ILdDesktopGuard, Guard);
      Supports(Services.Capture, ILdDesktopRevision, RevisionProvider);
      Supports(Services.Capture, ILdDesktopGuardDiagnostics, Diagnostics);
      Supports(Services.Capture, ILdCaptureLayout, LayoutProvider);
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
        Closing := fClosing;
        HaveRpc := not Closing and fRpcPending;
        Refresh := not Closing and not HaveRpc and fRefresh;
        NowUs := GetTickCount64*1000;
        AutoCapture := fCaptureRate > 0;
        DriveGeneration := fDriveGeneration;
        WaitMs := 100;
        if AutoCapture and not fLost and not fSuspendPending then
        begin
          if NowUs >= fDueUs then WaitMs := 0
          else if (fDueUs-NowUs+999) div 1000 < WaitMs then
            WaitMs := (fDueUs-NowUs+999) div 1000;
        end;
        HaveCapture := not Closing and not HaveRpc and not Refresh and
          ((AutoCapture and not fLost and not fSuspendPending and (WaitMs = 0)) or
           (not AutoCapture and (fCaptureState = dcsQueued)));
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
          if not (Captured.Status in [lsOk, lsAgain]) then
            Inc(fStats.CaptureFailures);
          if fLost or fSuspendPending or fClosing or (DriveGeneration <> fDriveGeneration) then
            fCaptureState := dcsIdle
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
    if fClosing or fEnded then
      Exit(lsClosed);
    Result := lsAgain;
    if fCaptureRate > 0 then
    begin
      if fAutoReady then
      begin
        Value := fCaptureResult;
        fCaptureResult := Default(TLdDesktopCaptureResult);
        fAutoReady := False;
        Result := Value.Status;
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
    if fCaptureRate = FPS then Exit;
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
    Exit;
  // The session checks access again before publication. This snapshot can
  // never be relabelled with a newer revision or a different layout.
  if Captured.Revision <> fRevision then
    Exit(lsAgain);
  Frame := Captured.Frame;
  fLastInfo := Frame.Info;
  fLastLayout := Captured.Layout;
  fLastDamage := Captured.Damage;
  fLastCursor := Captured.Cursor;
  fCursorSampled := Captured.CursorSampled;
  fLastRevision := Captured.Revision;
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
  Sample.SourceGeneration := Sample.Frame.Info.Sequence;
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

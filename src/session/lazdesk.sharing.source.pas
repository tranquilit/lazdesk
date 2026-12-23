unit lazdesk.sharing.source;

{$mode objfpc}{$H+}{$B-}

// The capture side of one sharing: native options, services, access decision,
// cadence and tolerated failures. It knows nothing about viewers or video.

interface

uses
  lazdesk.core,
  lazdesk.metrics,
  lazdesk.options,
  lazdesk.cursor,
  lazdesk.capture,
  lazdesk.desktop,
  lazdesk.desktop.worker,
  lazdesk.input,
  lazdesk.clipboard;

type
  /// Cumulative counters and durations of one sharing.
  TLdSharingMetrics = record
    StepTime, StepInterval, GuardTime, AuditTime, SendTime, ReadTime,
      FlushTime, ScheduleTime, AcquireTime, CaptureTime, TileTime,
      EncodeTime, SelectionTime, PreviewTime, InputTime, AckTime,
      CaptureRequestInterval, CaptureWaitTime, VideoCaptureInterval, DeltaPlanTime,
      EncoderQueueTime, EncoderWorkTime: TLdTiming;
    GuardPending, Suspensions, Resumptions, DamageHints, DeltaRejected,
      DeltaBytesSaved, EstimatedDeltaBytesSaved, AvoidedFullEncodes,
      FullSizeEstimate, SupersededEncodingJobs, CancelledEncodingJobs, EncodingJobs, StaleVideoDrops, CursorMessages, CursorModeChanges, AdaptiveChanges: QWord;
    CapturedFrames, VideoFrames, FullFrames, DeltaFrames, AckedFrames,
      NackedFrames, FragmentsSent, SentBytes, SendRetries, CaptureAgain: QWord;
    CaptureRequests, CapturePolls, DiscardedCaptures, MultiScreenDeltaFrames,
      DisplayFrames, ParallelFullFrames, MoveFrames: QWord;
  end;
  PLdSharingMetrics = ^TLdSharingMetrics;

  /// See TLdSharing.VerifyDesktop.
  TLdVerifyDesktop = function: Boolean of object;

  /// Consumers of the same source, each with its own cadence.
  TLdCaptureConsumer = (ccVideo, ccPreview);
  TLdCaptureDue = array[TLdCaptureConsumer] of Boolean;

  /// What the session wants during one step.
  TLdCaptureDemand = record
    NowMs, Epoch: QWord;
    /// Authenticated viewers want video, even if their window is full now.
    Viewers: Boolean;
    Needed: TLdCaptureDue;
    FPS: array[TLdCaptureConsumer] of Integer;
  end;

  /// Owner-thread object. Every access decision of the sharing goes through it.
  TLdShareSource = class
  private
    fMetrics: PLdSharingMetrics;
    fRevocation: ILdDesktopRevocation;
    fServices: TLdDesktopServices;
    fFeatures: TLdCaptureFeatures;
    fOptions: TLdCaptureOptions;
    fConfigured, fTrusted: Boolean;
    fVerifyDesktop: TLdVerifyDesktop;
    fAccessInfo: TLdDesktopAccessInfo;
    fInStep, fAuthorized: Boolean;
    fRevision, fGeneration: QWord;
    fInfo: TLdCaptureInfo;
    fDriveRate: Integer;
    // Deadlines in microseconds on the monotonic millisecond clock.
    fDeadline: array[TLdCaptureConsumer] of QWord;
    fRequested: TLdCaptureDue;
    fRequestAt, fRequestEpoch: QWord;
    fHasRequest: Boolean;
    fFailedAt, fFailureSeen: QWord;
    function CheckDesktop: TLdStatus;
    procedure Drive(FPS: Integer);
    procedure Advance(Consumer: TLdCaptureConsumer; const Demand: TLdCaptureDemand);
    function Schedule(const Demand: TLdCaptureDemand; out Due: TLdCaptureDue): Boolean;
    procedure KeepOptions(const Sharing: TLdOptions);
    function Hidden: Boolean;
    function Embedded: Boolean;
  public
    constructor Create(const Revocation: ILdDesktopRevocation; Metrics: PLdSharingMetrics);
    /// Use services vouched for by the host instead of a native desktop.
    procedure Adopt(const Capture: ILdCapture; const AInput: ILdInputInjector;
      const AClipboard: ILdClipboard);

    /// Set explicit native options before Open.
    procedure Configure(const Options: TLdCaptureOptions; const Sharing: TLdOptions;
      NeedClipboard: Boolean);
    /// Raise when the native options forbid these sharing options.
    procedure CheckCompatible(const Sharing: TLdOptions; NeedClipboard: Boolean);
    procedure SetBackend(const Name: string);
    /// Explicit options, or the defaults derived from the sharing options.
    function NativeOptions(const Sharing: TLdOptions): TLdCaptureOptions;
    function SetRate(FPS: Integer; const Sharing: TLdOptions; Started: Boolean): TLdStatus;
    function SetSize(MaxWidth, MaxHeight: Integer; const Sharing: TLdOptions;
      Started: Boolean): TLdStatus;

    /// DemandFPS is the native rate used when none was configured.
    procedure Open(const Sharing: TLdOptions; DemandFPS: Integer; NeedClipboard: Boolean);
    /// Stop autonomous acquisition until the next demand.
    procedure StopDrive;
    procedure Close;

    /// Decide access once for a whole step; Allowed then never starts an RPC.
    function BeginStep: TLdStatus;
    procedure EndStep;
    /// The desktop is temporarily unavailable for the rest of this step.
    procedure Withdraw;
    /// Current decision, including the host revocation latch.
    function Allowed: Boolean;
    /// The worker published a newer decision, to be read by the next step.
    function DecisionPending: Boolean;

    /// Adopt the current desktop revision; True when it had changed.
    function SyncRevision: Boolean;
    function AcceptRevision(Value: QWord): Boolean;
    function RevisionCurrent: Boolean;
    /// Adopt the producer generation; True when the producer was replaced.
    function AcceptGeneration(Value: QWord): Boolean;

    /// Take one sample if a consumer is due. lsAgain when there is none.
    function Acquire(const Demand: TLdCaptureDemand; out Sample: TLdCaptureSample;
      out Due: TLdCaptureDue): TLdStatus;
    procedure ResetDeadline(Consumer: TLdCaptureConsumer);
    procedure DelayDeadline(Consumer: TLdCaptureConsumer; UntilMs: QWord);
    /// Restart a cadence that was reset during this acquisition.
    procedure AnchorDeadline(Consumer: TLdCaptureConsumer; const Demand: TLdCaptureDemand);
    procedure ResetRequestStatistics;
    /// Whether this failure of an autonomous source is a short outage.
    function Tolerates(Status: TLdStatus; NowMs: QWord): Boolean;

    /// Metadata of the last authorized sample.
    procedure Remember(const Sample: TLdCaptureSample);
    procedure Forget;
    function LastInfo: TLdCaptureInfo;

    function Backend: string;
    function Autonomous: Boolean;
    function WorkerStats: TLdDesktopWorkerStats;
    /// A cursor can be read apart from the pixels.
    function CursorAvailable: Boolean;
    /// A multi-monitor source did not describe its displays.
    function LacksDisplays(const Sample: TLdCaptureSample): Boolean;
    property CursorEmbedded: Boolean read Embedded;
    property CursorHidden: Boolean read Hidden;
    property Input: ILdInputInjector read fServices.Input;
    property Clipboard: ILdClipboard read fServices.Clipboard;
    property Cursor: ILdCursorProvider read fServices.Cursor;
    property AccessInfo: TLdDesktopAccessInfo read fAccessInfo;
    property VerifyDesktop: TLdVerifyDesktop read fVerifyDesktop write fVerifyDesktop;
  end;

implementation

uses
  Math,
  SysUtils;

const
  FailureToleranceMs = 5000;
  // Unrelated failures separated by a quiet period are not one outage.
  FailureQuietMs = 2000;

constructor TLdShareSource.Create(const Revocation: ILdDesktopRevocation;
  Metrics: PLdSharingMetrics);
begin
  inherited Create;
  fRevocation := Revocation;
  fMetrics := Metrics;
end;

procedure TLdShareSource.Adopt(const Capture: ILdCapture; const AInput: ILdInputInjector;
  const AClipboard: ILdClipboard);
begin
  fTrusted := True;
  fServices.Capture := Capture;
  fServices.Input := AInput;
  fServices.Clipboard := AClipboard;
  Supports(Capture, ILdCursorProvider, fServices.Cursor);
end;

procedure CheckModes(const Native: TLdCaptureOptions; const Sharing: TLdOptions;
  NeedClipboard: Boolean);
begin
  if (Native.Region.W <> 0) and ((Sharing.Monitor > 0) or Sharing.AllowControl) then
    raise ELazDesk.Create('Region sharing requires view-only and Monitor=0 or -1');
  if (Native.FPS > 0) and not Sharing.AsyncCapture then
    raise ELazDesk.Create('Independent native cadence requires AsyncCapture');
  if (Native.Isolated or Native.PortalMultiple) and (Sharing.AllowControl or NeedClipboard) then
    raise ELazDesk.Create('This native capture mode does not support control or clipboard');
end;

procedure TLdShareSource.Configure(const Options: TLdCaptureOptions; const Sharing: TLdOptions;
  NeedClipboard: Boolean);
begin
  if fServices.Capture <> nil then
    raise ELazDesk.Create('Native source must be configured before Start');
  if not ValidCaptureOptions(Options, True) or (Options.Revocation <> nil) or
    Options.AllowUnverifiedGuard or Options.DisableSessionGuard then
    raise ELazDesk.Create('Invalid native source configuration');
  CheckModes(Options, Sharing, NeedClipboard);
  fOptions := Options;
  fOptions.AllowInput := False;  // granted from the sharing options by Open
  fConfigured := True;
end;

procedure TLdShareSource.CheckCompatible(const Sharing: TLdOptions; NeedClipboard: Boolean);
var
  Candidate: TLdCaptureOptions;
begin
  if not fConfigured then
    Exit;
  Candidate := fOptions;
  Candidate.Backend := Sharing.Backend;
  if not ValidCaptureOptions(Candidate, True) then
    raise ELazDesk.Create('Backend incompatible with native options');
  CheckModes(Candidate, Sharing, NeedClipboard);
end;

procedure TLdShareSource.SetBackend(const Name: string);
begin
  fOptions.Backend := Name;
end;

function TLdShareSource.NativeOptions(const Sharing: TLdOptions): TLdCaptureOptions;
begin
  if fConfigured then
    Exit(fOptions);
  Result := DefaultCaptureOptions;
  Result.Backend := Sharing.Backend;
  Result.FPS := 0;
  Result.SeparateCursor := True;
end;

procedure TLdShareSource.KeepOptions(const Sharing: TLdOptions);
begin
  fOptions := NativeOptions(Sharing);
  fConfigured := True;
end;

function TLdShareSource.SetRate(FPS: Integer; const Sharing: TLdOptions;
  Started: Boolean): TLdStatus;
begin
  if (FPS < 0) or (FPS > 60) then
    Exit(lsInvalid);
  if ((FPS > 0) and not Sharing.AsyncCapture) or (Started and not Autonomous) then
    Exit(lsUnsupported);
  KeepOptions(Sharing);
  fOptions.FPS := FPS;
  // Never start without demand. Zero follows the demand of the next step.
  if (FPS > 0) and (fDriveRate > 0) then
    Drive(FPS);
  Result := lsOk;
end;

function TLdShareSource.SetSize(MaxWidth, MaxHeight: Integer; const Sharing: TLdOptions;
  Started: Boolean): TLdStatus;
begin
  if (MaxWidth < 0) or (MaxHeight < 0) or (MaxWidth > LDMaxSide) or (MaxHeight > LDMaxSide) then
    Exit(lsInvalid);
  if Started then
  begin
    if fFeatures.Size = nil then
      Exit(lsUnsupported);
    if not Allowed then
      Exit(lsDenied);
    Result := fFeatures.Size.SetCaptureSize(MaxWidth, MaxHeight);
    if Result <> lsOk then
      Exit;
  end
  else if fServices.Capture <> nil then
    Exit(lsUnsupported);
  KeepOptions(Sharing);
  fOptions.MaxWidth := MaxWidth;
  fOptions.MaxHeight := MaxHeight;
  Result := lsOk;
end;

procedure TLdShareSource.Open(const Sharing: TLdOptions; DemandFPS: Integer;
  NeedClipboard: Boolean);
var
  O: TLdCaptureOptions;
begin
  O := NativeOptions(Sharing);
  CheckModes(O, Sharing, NeedClipboard);
  O.Revocation := fRevocation;
  // Explicit, local host attestation. The callback is evaluated again at every
  // decision; a native denial is never overridable.
  O.AllowUnverifiedGuard := Assigned(fVerifyDesktop) and fVerifyDesktop();
  O.AllowInput := Sharing.AllowControl;
  if O.FPS = 0 then
    O.FPS := DemandFPS;
  if not Sharing.IncludeCursor then
    O.CursorMode := ncmHidden;
  O.SeparateCursor := O.CursorMode <> ncmEmbedded;
  if fServices.Capture = nil then
    if SameText(O.Backend, 'synthetic') or SameText(O.Backend, 'synthetic-dual') then
    begin
      fServices.Capture := CreateCapture(O);
      fTrusted := True;
    end
    else
      OpenDesktopServices(O, NeedClipboard, fServices);
  fFeatures := QueryCaptureFeatures(fServices.Capture);
  if fFeatures.Binding <> nil then
    fFeatures.Binding.BindRevocation(fRevocation);
  if not Sharing.AsyncCapture then
    fFeatures.Drive := nil;
  if Autonomous then
    fFeatures.Drive.SetCaptureRate(0)
  else if fConfigured and (fOptions.FPS > 0) then
    raise ELazDesk.Create('Capture source does not support autonomous rate');
end;

procedure TLdShareSource.Drive(FPS: Integer);
begin
  if not Autonomous or (fDriveRate = FPS) then
    Exit;
  fFeatures.Drive.SetCaptureRate(FPS);
  fDriveRate := FPS;
end;

procedure TLdShareSource.StopDrive;
begin
  // Unconditional: also discards samples that were already acquired.
  if Autonomous then
    fFeatures.Drive.SetCaptureRate(0);
  fDriveRate := 0;
end;

procedure TLdShareSource.Close;
var
  Capture: ILdCapture;
begin
  Forget;
  Capture := fServices.Capture;
  fFeatures := Default(TLdCaptureFeatures);
  fServices := Default(TLdDesktopServices);
  if Capture <> nil then
    Capture.Close;
end;

function TLdShareSource.CheckDesktop: TLdStatus;
var
  Started: QWord;
  Reason: string;
begin
  Started := GetTickCount64;
  fAccessInfo := Default(TLdDesktopAccessInfo);
  Result := lsDenied;
  try
    if fRevocation.Revoked(Reason) then
    begin
      fAccessInfo.Revoked := True;
      Exit;
    end;
    if fFeatures.Guard = nil then
    begin
      if fTrusted then
        Result := lsOk;
      Exit;
    end;
    if fInStep and (fFeatures.Poll <> nil) then
      Result := fFeatures.Poll.PollAccess
    else
      Result := fFeatures.Guard.CheckAccess;
    if fFeatures.Access <> nil then
      fAccessInfo := fFeatures.Access.AccessDetails;
    if fAccessInfo.Revoked then
      Result := lsDenied;
    if (Result = lsUnsupported) and Assigned(fVerifyDesktop) and fVerifyDesktop() then
      Result := lsOk;
  finally
    case Result of
      lsOk: fAccessInfo.Reason := darNone;
      lsDenied: fAccessInfo.Reason := darDenied;
      lsClosed: fAccessInfo.Reason := darClosed;
      lsUnsupported, lsAgain, lsSuspended: fAccessInfo.Reason := darUnavailable;
    else
      fAccessInfo.Reason := darNativeError;
    end;
    fAccessInfo.Status := Result;
    fAccessInfo.CheckedAt := Started;
    ObserveTiming(fMetrics^.GuardTime, GetTickCount64 - Started);
  end;
end;

function TLdShareSource.BeginStep: TLdStatus;
begin
  fInStep := True;
  Result := CheckDesktop;
  fAuthorized := Result = lsOk;
end;

procedure TLdShareSource.EndStep;
begin
  fInStep := False;
end;

procedure TLdShareSource.Withdraw;
begin
  fAuthorized := False;
end;

function TLdShareSource.Allowed: Boolean;
var
  Reason: string;
begin
  if fRevocation.Revoked(Reason) then
    Exit(False);
  if not fInStep then
    Exit(CheckDesktop = lsOk);
  Result := fAuthorized and not DecisionPending;
end;

function TLdShareSource.DecisionPending: Boolean;
begin
  Result := (fFeatures.Poll <> nil) and not fFeatures.Poll.IsCurrent;
end;

function TLdShareSource.RevisionCurrent: Boolean;
begin
  Result := (fFeatures.Revision = nil) or (fFeatures.Revision.Revision = fRevision);
end;

function TLdShareSource.AcceptRevision(Value: QWord): Boolean;
begin
  Result := (fFeatures.Revision <> nil) and (Value <> fRevision);
  if Result then
    fRevision := Value;
end;

function TLdShareSource.SyncRevision: Boolean;
begin
  Result := (fFeatures.Revision <> nil) and AcceptRevision(fFeatures.Revision.Revision);
end;

function TLdShareSource.AcceptGeneration(Value: QWord): Boolean;
begin
  Result := (fGeneration <> 0) and (Value <> fGeneration);
  fGeneration := Value;
end;

procedure TLdShareSource.ResetDeadline(Consumer: TLdCaptureConsumer);
begin
  fDeadline[Consumer] := 0;
  fRequested[Consumer] := False;
end;

procedure TLdShareSource.DelayDeadline(Consumer: TLdCaptureConsumer; UntilMs: QWord);
begin
  fDeadline[Consumer] := UntilMs * 1000;
end;

procedure TLdShareSource.AnchorDeadline(Consumer: TLdCaptureConsumer;
  const Demand: TLdCaptureDemand);
begin
  if fDeadline[Consumer] = 0 then
    Advance(Consumer, Demand);
end;

// Preserve the requested phase despite the timer quantization of Step. After
// an idle or stalled period, start again instead of replaying missed slots.
procedure TLdShareSource.Advance(Consumer: TLdCaptureConsumer; const Demand: TLdCaptureDemand);
var
  NowUs, Period: QWord;
begin
  NowUs := Demand.NowMs * 1000;
  Period := (1000000 + Demand.FPS[Consumer] - 1) div Demand.FPS[Consumer];
  if (fDeadline[Consumer] = 0) or ((NowUs >= fDeadline[Consumer]) and
    (NowUs - fDeadline[Consumer] >= Period)) then
    fDeadline[Consumer] := NowUs + Period
  else if NowUs >= fDeadline[Consumer] then
    Inc(fDeadline[Consumer], Period);
end;

// Returns False when nothing must be read during this step.
function TLdShareSource.Schedule(const Demand: TLdCaptureDemand; out Due: TLdCaptureDue): Boolean;
var
  Consumer: TLdCaptureConsumer;
  Rate: Integer;
begin
  for Consumer in TLdCaptureConsumer do
    Due[Consumer] := Demand.Needed[Consumer] and
      (Demand.NowMs * 1000 >= fDeadline[Consumer]);
  if Autonomous then
  begin
    Rate := 0;
    if Demand.Viewers then
      Rate := Demand.FPS[ccVideo];
    if Demand.Needed[ccPreview] then
      Rate := Max(Rate, Demand.FPS[ccPreview]);
    if (Rate > 0) and fConfigured and (fOptions.FPS > 0) then
      Rate := fOptions.FPS;
    Drive(Rate);
    // Samples arrive on their own: only read the mailbox when one is due.
    fRequestAt := Demand.NowMs;
    fRequestEpoch := Demand.Epoch;
    fRequested := Default(TLdCaptureDue);
    Result := Due[ccVideo] or Due[ccPreview];
    if Result then
      Inc(fMetrics^.CapturePolls);
    Exit;
  end;
  if (fFeatures.Pending <> nil) and fFeatures.Pending.Pending then
  begin
    // Read as soon as possible, even before the next deadline. This also
    // drains a result whose consumer vanished or whose epoch ended.
    Inc(fMetrics^.CapturePolls);
    for Consumer in TLdCaptureConsumer do
      Due[Consumer] := Demand.Needed[Consumer] and (Due[Consumer] or fRequested[Consumer]);
    Exit(True);
  end;
  if not (Due[ccVideo] or Due[ccPreview]) then
    Exit(False);
  if fHasRequest then
    ObserveTiming(fMetrics^.CaptureRequestInterval, Demand.NowMs - fRequestAt);
  fHasRequest := True;
  fRequestAt := Demand.NowMs;
  fRequestEpoch := Demand.Epoch;
  fRequested := Due;
  Inc(fMetrics^.CaptureRequests);
  // Limit requests, not completed captures: synchronous and worker-backed
  // sources follow the same schedule.
  for Consumer in TLdCaptureConsumer do
    if Due[Consumer] then
      Advance(Consumer, Demand);
  Result := True;
end;

function TLdShareSource.Acquire(const Demand: TLdCaptureDemand; out Sample: TLdCaptureSample;
  out Due: TLdCaptureDue): TLdStatus;
var
  Started: QWord;
  Consumer: TLdCaptureConsumer;
begin
  Sample := Default(TLdCaptureSample);
  if not Schedule(Demand, Due) then
    Exit(lsAgain);
  Started := GetTickCount64;
  try
    Result := AcquireSample(fFeatures, Sample, Assigned(fVerifyDesktop), @Allowed);
  finally
    ObserveTiming(fMetrics^.CaptureTime, GetTickCount64 - Started);
  end;
  if Result = lsAgain then
    Inc(fMetrics^.CaptureAgain);
  if Result <> lsOk then
    Exit;
  Inc(fMetrics^.CapturedFrames);
  ObserveTiming(fMetrics^.CaptureWaitTime, GetTickCount64 - fRequestAt);
  if (fRequestEpoch <> Demand.Epoch) or not (Due[ccVideo] or Due[ccPreview]) then
  begin
    Inc(fMetrics^.DiscardedCaptures);
    Sample := Default(TLdCaptureSample);
    Exit(lsAgain);
  end;
  // A consumer whose deadline arrived while a request was pending shares it.
  for Consumer in TLdCaptureConsumer do
    if Due[Consumer] and not fRequested[Consumer] then
      Advance(Consumer, Demand);
end;

procedure TLdShareSource.ResetRequestStatistics;
begin
  fHasRequest := False;
end;

function TLdShareSource.Tolerates(Status: TLdStatus; NowMs: QWord): Boolean;
begin
  if Status = lsOk then
    fFailedAt := 0;
  // A native worker retries a failed acquisition by itself. Tolerate a short
  // outage (display mode change, GPU reset), never a denial.
  if (Status <> lsFailed) or not Autonomous then
    Exit(False);
  if (fFailedAt = 0) or (NowMs - fFailureSeen > FailureQuietMs) then
    fFailedAt := NowMs;
  fFailureSeen := NowMs;
  Result := NowMs - fFailedAt < FailureToleranceMs;
end;

procedure TLdShareSource.Remember(const Sample: TLdCaptureSample);
begin
  fInfo := CaptureMetadata(Sample);
end;

procedure TLdShareSource.Forget;
begin
  fInfo := Default(TLdCaptureInfo);
end;

function TLdShareSource.LastInfo: TLdCaptureInfo;
var
  Reason: string;
begin
  Result := Default(TLdCaptureInfo);
  if fRevocation.Revoked(Reason) then
    Exit;
  if fFeatures.Poll <> nil then
  begin
    if DecisionPending or ((fFeatures.Revision <> nil) and
      (fInfo.DesktopRevision <> fFeatures.Revision.Revision)) then
      Exit;
  end
  else if not Allowed then
    Exit;
  Result := fInfo;
  Result.Layout.Items := Copy(fInfo.Layout.Items);
  Result.Damage.Areas := Copy(fInfo.Damage.Areas);
  Result.Sources := Copy(fInfo.Sources);
end;

function TLdShareSource.Backend: string;
begin
  Result := '';
  if fFeatures.Capture <> nil then
    Result := fFeatures.Capture.Backend;
end;

function TLdShareSource.Autonomous: Boolean;
begin
  Result := fFeatures.Drive <> nil;
end;

function TLdShareSource.WorkerStats: TLdDesktopWorkerStats;
var
  Metrics: ILdDesktopWorkerMetrics;
begin
  Result := Default(TLdDesktopWorkerStats);
  if Supports(fFeatures.Capture, ILdDesktopWorkerMetrics, Metrics) then
    Result := Metrics.WorkerStats;
end;

function TLdShareSource.Hidden: Boolean;
begin
  Result := fConfigured and (fOptions.CursorMode = ncmHidden);
end;

function TLdShareSource.Embedded: Boolean;
begin
  Result := (fFeatures.Capture <> nil) and
    (capCursorEmbedded in fFeatures.Capture.Capabilities);
end;

function TLdShareSource.CursorAvailable: Boolean;
begin
  Result := (fServices.Cursor <> nil) and (fFeatures.Capture <> nil) and not Hidden and
    not Embedded;
end;

function TLdShareSource.LacksDisplays(const Sample: TLdCaptureSample): Boolean;
var
  Name: string;
begin
  Name := Backend;
  Result := (Length(Sample.Layout.Items) = 0) and
    not (fConfigured and (fOptions.Region.W > 0)) and
    ((Name = 'gdi') or (Name = 'dxgi') or (Name = 'x11'));
end;

end.

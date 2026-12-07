unit lazdesk.capture.feed;

{$mode objfpc}{$H+}{$B-}

interface

uses
  SysUtils,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.desktop,
  lazdesk.pipeline,
  lazdesk.transport;

type
  /// Owner-thread only, like ILdCapture. Frames are immutable. Each reader has
  // its own publication cursor; slow readers skip intermediate samples.
  TLdCaptureFeedStats = record
    AccessChecks, Published, Snapshots, TransformHits, TransformMisses: QWord;
    BudgetDrops, UncachedTransforms, RetainedBytes, UnchangedReuses: QWord;
  end;

  /// Optional feed interface exposing retained-buffer and reuse statistics.
  ILdCaptureFeedMetrics = interface
    ['{C7849273-5CA0-4A56-A429-690D5523C8B5}']
    /// Return the current capture-feed counters.
    function Stats: TLdCaptureFeedStats;
  end;

  /// Optional feed service for sharing a derived frame between consumers.
  ILdDerivedFrameCache = interface
    ['{C7849273-5CA0-4A56-A429-690D5523C8B6}']
    /// Obtain a transformed sample frame, reusing an identical cached transformation when
    // possible.
    function Transform(const Source: TLdCaptureSample; const Area: TLdRect;
      W, H: Integer; Fmt: TLdPixelFormat; out Frame: TLdFrame): TLdStatus;
  end;

  /// Owner-thread latest-sample feed with independent capture readers.
  ILdCaptureFeed = interface
    ['{910F36B5-59A7-4F86-9CC9-BC9438C22702}']
    /// Acquire and publish a sample directly from the source; do not also pump it through a
    // pipeline.
    function Pump: TLdStatus;
    /// Return the current fresh authorized sample without advancing a reader.
    function Snapshot(out Sample: TLdCaptureSample): TLdStatus;
    /// Create an independent reader of this feed's latest published samples.
    function NewReader: ILdCapture;
    /// Check authorization and invalidate retained data on loss of access.
    function CheckAccess: TLdStatus;
    /// Return the native desktop revision observed by the feed.
    function Revision: QWord;
    /// Return the source selection revision observed by the feed.
    function ShareRevision: QWord;
    /// Invalidate the feed and all readers; release retained sample references.
    procedure Close;
  end;

/// Create a feed over Source with a maximum sample age and optional retention budget.
function CreateCaptureFeed(const Source: ILdCapture;
  AllowUnverified: Boolean = False; MaxAgeMs: Cardinal = 1000;
  const Budget: ILdQueueBudget = nil;
  const Revocation: ILdDesktopRevocation = nil): ILdCaptureFeed;

implementation

uses
  lazdesk.processing;

type
  TLdCaptureFeed = class(TInterfacedObject, ILdCaptureFeed, ILdSampleSink,
    ILdDesktopGuard, ILdDesktopRevision, ILdShareRevision, ILdDesktopGuardDiagnostics,
    ILdCaptureFeedMetrics, ILdDerivedFrameCache, ILdDesktopAccessDetails)
  private
    FSource: ILdCapture;
    FGuard: ILdDesktopGuard;
    FRevocation: ILdDesktopRevocation;
    FRevision: ILdDesktopRevision;
    FShareRevision: ILdShareRevision;
    FSample: TLdCaptureSample;
    FStoredAt, FGeneration, FObserved, FObservedShare, FLastSourceSequence: QWord;
    FMaxAge: Cardinal;
    FAllowUnverified, FClosed, FLost: Boolean;
    FDiagnostic: string;
    FLastAccess: TLdDesktopAccessInfo;
    FStats: TLdCaptureFeedStats;
    FDerived: TLdFrame;
    FDerivedArea: TLdRect;
    FDerivedGeneration: QWord;
    FBudget: ILdQueueBudget;
    FSampleBytes, FDerivedBytes: QWord;
    function SetCharge(var Charge: QWord; Bytes: QWord): Boolean;
    procedure ClearDerived;
    procedure Invalidate;
    function CheckRevocation: Boolean;
  public
    constructor Create(const Source: ILdCapture; AllowUnverified: Boolean; MaxAgeMs: Cardinal;
      const Budget: ILdQueueBudget; const Revocation: ILdDesktopRevocation);
    destructor Destroy; override;
    function Stats: TLdCaptureFeedStats;
    function Transform(const Source: TLdCaptureSample; const Area: TLdRect;
      W, H: Integer; Fmt: TLdPixelFormat; out Frame: TLdFrame): TLdStatus;
    function Pump: TLdStatus;
    function ConsumeSample(const Sample: TLdCaptureSample): TLdStatus;
    function Snapshot(out Sample: TLdCaptureSample): TLdStatus;
    function NewReader: ILdCapture;
    function CheckAccess: TLdStatus;
    function Revision: QWord;
    function ShareRevision: QWord;
    function GuardDiagnostic: string;
    function AccessDetails: TLdDesktopAccessInfo;
    procedure Close;
  end;

  TLdFeedReader = class(TInterfacedObject, ILdCapture, ILdCaptureSample,
    ILdCaptureLayout, ILdDesktopGuard, ILdDesktopRevision, ILdShareRevision, ILdDesktopGuardDiagnostics,
    ILdDesktopAccessDetails)
  private
    FFeed: ILdCaptureFeed;
    FLast: TLdCaptureSample;
    FSeen: QWord;
    FClosed: Boolean;
  public
    constructor Create(const Feed: ILdCaptureFeed);
    function NextSample(out Sample: TLdCaptureSample): TLdStatus;
    function Next(out Frame: TLdFrame): TLdStatus;
    function DescribeLayout(const Info: TLdFrameInfo; out Layout: TLdDisplayLayout): TLdStatus;
    function CheckAccess: TLdStatus;
    function Revision: QWord;
    function ShareRevision: QWord;
    function GuardDiagnostic: string;
    function AccessDetails: TLdDesktopAccessInfo;
    function Backend: string;
    function Capabilities: TLdCapabilities;
    procedure Close;
  end;

constructor TLdCaptureFeed.Create(const Source: ILdCapture; AllowUnverified: Boolean; MaxAgeMs: Cardinal;
  const Budget: ILdQueueBudget; const Revocation: ILdDesktopRevocation);
begin
  inherited Create;
  if (Source = nil) or (MaxAgeMs = 0) then
    raise ELazDesk.Create('Invalid capture feed');
  FSource := Source;
  FLastAccess.Status := lsAgain;
  FLastAccess.Reason := darUnavailable;
  FBudget := Budget;
  FRevocation := Revocation;
  FMaxAge := MaxAgeMs;
  FAllowUnverified := AllowUnverified;
  Supports(Source, ILdDesktopGuard, FGuard);
  Supports(Source, ILdDesktopRevision, FRevision);
  Supports(Source, ILdShareRevision, FShareRevision);
  if FRevision <> nil then
    FObserved := FRevision.Revision;
  if FShareRevision <> nil then
    FObservedShare := FShareRevision.ShareRevision;
end;

destructor TLdCaptureFeed.Destroy;
begin
  Close;
  inherited Destroy;
end;

function TLdCaptureFeed.SetCharge(var Charge: QWord; Bytes: QWord): Boolean;
begin
  if FBudget <> nil then
  begin
    if Bytes > Charge then
    begin
      if not FBudget.Reserve(Bytes - Charge) then
        Exit(False);
    end
    else if Bytes < Charge then
      FBudget.Release(Charge - Bytes);
  end;
  Charge := Bytes;
  Result := True;
end;

procedure TLdCaptureFeed.ClearDerived;
begin
  FDerived := Default(TLdFrame);
  FDerivedGeneration := 0;
  SetCharge(FDerivedBytes, 0);
end;

procedure TLdCaptureFeed.Invalidate;
begin
  ClearDerived;
  FSample := Default(TLdCaptureSample);
  SetCharge(FSampleBytes, 0);
  FStoredAt := 0;
  FLastSourceSequence := 0;
end;

function TLdCaptureFeed.CheckRevocation: Boolean;
var
  Reason: string;
begin
  Result := (FRevocation <> nil) and FRevocation.Revoked(Reason);
  if not Result then
    Exit;
  FLost := True;
  FDiagnostic := Reason;
  FLastAccess.Status := lsDenied;
  FLastAccess.Reason := darDenied;
  FLastAccess.Revoked := True;
  FLastAccess.CheckedAt := GetTickCount64;
  FLastAccess.Diagnostic := Reason;
  Invalidate;
end;

function TLdCaptureFeed.CheckAccess: TLdStatus;
var
  A: TLdDesktopAccessInfo;
  R, SR: QWord;
begin
  if FClosed then
    Exit(lsClosed);
  if FLost then
    Exit(lsDenied);
  if CheckRevocation then
    Exit(lsDenied);
  Inc(FStats.AccessChecks);
  A := QueryDesktopAccess(FGuard);
  FLastAccess := A;
  FDiagnostic := A.Diagnostic;
  if CheckRevocation then
    Exit(lsDenied);
  if not ((A.Status = lsOk) or (FAllowUnverified and (A.Status = lsUnsupported))) then
  begin
    Invalidate;
    FLost := True;
    Exit(lsDenied);
  end;
  R := 0;
  if FRevision <> nil then
    R := FRevision.Revision;
  SR := 0;
  if FShareRevision <> nil then
    SR := FShareRevision.ShareRevision;
  if (R <> FObserved) or (SR <> FObservedShare) then
  begin
    FObserved := R;
    FObservedShare := SR;
    Invalidate;
  end;
  if (FSample.SourceGeneration <> 0) and (GetTickCount64 - FStoredAt >= FMaxAge) then
    Invalidate;
  Result := lsOk;
end;

function TLdCaptureFeed.Revision: QWord;
begin
  Result := FObserved;
end;

function TLdCaptureFeed.ShareRevision: QWord;
begin
  Result := FObservedShare;
end;

function TLdCaptureFeed.GuardDiagnostic: string;
begin
  Result := FDiagnostic;
end;

function TLdCaptureFeed.AccessDetails: TLdDesktopAccessInfo;
begin
  Result := FLastAccess;
  if FLost then
  begin
    Result.Status := lsDenied;
    Result.Reason := darDenied;
    Result.Revoked := True;
  end;
  if FClosed then
  begin
    Result.Status := lsClosed;
    Result.Reason := darClosed;
  end;
end;

function TLdCaptureFeed.Pump: TLdStatus;
var
  S: TLdCaptureSample;
begin
  Result := CheckAccess;
  if Result <> lsOk then
    Exit;
  Result := AcquireSample(FSource, S, FAllowUnverified);
  if Result = lsOk then
    Result := ConsumeSample(S)
  else if not (Result in [lsAgain, lsFull]) then
  begin
    Invalidate;
    FLost := True;
  end;
end;

function TLdCaptureFeed.ConsumeSample(const Sample: TLdCaptureSample): TLdStatus;
var
  D: TLdFrameDamage;
  Published: TLdCaptureSample;
begin
  Result := CheckAccess;
  if Result <> lsOk then
    Exit;
  if not ValidCaptureSample(Sample) then
  begin
    Invalidate;
    Exit(lsInvalid);
  end;
  if (Sample.DesktopRevision <> FObserved) or (Sample.ShareRevision <> FObservedShare) then
    Exit(lsAgain);
  if FGeneration = High(QWord) then
  begin
    Invalidate;
    FLost := True;
    Exit(lsFailed);
  end;
  // Charge retained cache bytes, not all native/transient or downstream memory.
  // Evict the optional derived entry before dropping a required source sample.
  if not SetCharge(FSampleBytes, Length(Sample.Frame.Pixels)) then
  begin
    ClearDerived;
    if not SetCharge(FSampleBytes, Length(Sample.Frame.Pixels)) then
    begin
      Inc(FStats.BudgetDrops);
      Invalidate;
      Exit(lsFull);
    end;
  end;
  D := Default(TLdFrameDamage);
  if (FSample.SourceGeneration <> 0) and
    (FSample.Frame.Info.Width = Sample.Frame.Info.Width) and
    (FSample.Frame.Info.Height = Sample.Frame.Info.Height) and
    (FSample.Frame.Info.Format = Sample.Frame.Info.Format) and
    (FSample.Frame.Info.Stride = Sample.Frame.Info.Stride) then
  begin
    if Pointer(FSample.Frame.Pixels) = Pointer(Sample.Frame.Pixels) then
    begin
      D.Kind := dkUnchanged;
      D.BaseSequence := FGeneration;
    end
    else if ValidDamage(Sample.Damage, Sample.Frame.Info) and
      (Sample.Damage.BaseSequence = FLastSourceSequence) and (FLastSourceSequence <> 0) then
    begin
      D := Sample.Damage;
      D.BaseSequence := FGeneration;
      D.Areas := Copy(D.Areas);
    end;
  end;
  Published := Sample;
  // Trusted unchanged hints are relative to the exact previous native frame.
  // Keep the already published immutable storage even when a backend allocated
  // a fresh identical buffer; this also preserves the derived cache identity.
  if (D.Kind = dkUnchanged) and
    (Pointer(FSample.Frame.Pixels) <> Pointer(Sample.Frame.Pixels)) then
  begin
    Published.Frame.Pixels := FSample.Frame.Pixels;
    Inc(FStats.UnchangedReuses);
  end;
  FLastSourceSequence := Sample.Frame.Info.Sequence;
  Inc(FGeneration);
  Inc(FStats.Published);
  // Immutable buffers may be republished by an unchanged native capture.
  // Both references are alive here, so pointer identity cannot be allocator reuse.
  if (FDerivedGeneration <> 0) and (FSample.SourceGeneration <> 0) and
    (Pointer(FSample.Frame.Pixels) = Pointer(Published.Frame.Pixels)) and
    (FSample.Frame.Info.Width = Sample.Frame.Info.Width) and
    (FSample.Frame.Info.Height = Sample.Frame.Info.Height) and
    (FSample.Frame.Info.Format = Sample.Frame.Info.Format) and
    (FSample.Frame.Info.Stride = Sample.Frame.Info.Stride) then
  begin
    FDerivedGeneration := FGeneration;
    FDerived.Info.Sequence := FGeneration;
    FDerived.Info.TimeMs := Sample.Frame.Info.TimeMs;
  end
  else
    ClearDerived;
  FSample := Published;
  FSample.Damage := D;
  FSample.SourceGeneration := FGeneration;
  FSample.Frame.Info.Sequence := FGeneration;
  FSample.Layout.Items := Copy(Sample.Layout.Items);
  FStoredAt := GetTickCount64;
end;

function TLdCaptureFeed.Snapshot(out Sample: TLdCaptureSample): TLdStatus;
begin
  Sample := Default(TLdCaptureSample);
  Result := CheckAccess;
  if Result <> lsOk then
    Exit;
  if FSample.SourceGeneration = 0 then
    Exit(lsAgain);
  Inc(FStats.Snapshots);
  Sample := FSample;
  Sample.Layout.Items := Copy(FSample.Layout.Items);
  Sample.Damage.Areas := Copy(FSample.Damage.Areas);
end;

function TLdCaptureFeed.Stats: TLdCaptureFeedStats;
begin
  Result := FStats;
  Result.RetainedBytes := FSampleBytes + FDerivedBytes;
end;

function TLdCaptureFeed.Transform(const Source: TLdCaptureSample; const Area: TLdRect;
  W, H: Integer; Fmt: TLdPixelFormat; out Frame: TLdFrame): TLdStatus;
var
  Bytes: QWord;
begin
  Frame := Default(TLdFrame);
  Result := CheckAccess;
  if Result <> lsOk then
    Exit;
  // Only derive from the current authorized sample, never from a caller's
  // stale/mutated copy. Generation is local to this feed.
  if (FSample.SourceGeneration = 0) or (Source.SourceGeneration <> FSample.SourceGeneration) or
    (Source.DesktopRevision <> FSample.DesktopRevision) or
    (Source.ShareRevision <> FSample.ShareRevision) then
      Exit(lsAgain);
  if (FDerivedGeneration = FSample.SourceGeneration) and (FDerivedArea.X = Area.X) and
    (FDerivedArea.Y = Area.Y) and (FDerivedArea.W = Area.W) and (FDerivedArea.H = Area.H) and
    (FDerived.Info.Width = W) and (FDerived.Info.Height = H) and (FDerived.Info.Format = Fmt) then
  begin
    Inc(FStats.TransformHits);
    Frame := FDerived;
    Exit(lsOk);
  end;
  Inc(FStats.TransformMisses);
  Result := TransformFrame(FSample.Frame, Area, W, H, Fmt, Frame);
  if Result <> lsOk then
    Exit;
  Result := CheckAccess;
  if (Result <> lsOk) or (Source.SourceGeneration <> FSample.SourceGeneration) then
  begin
    Frame := Default(TLdFrame);
    if Result = lsOk then
      Result := lsAgain;
    Exit;
  end;
  // A single bounded entry. Budget pressure only disables caching, not delivery.
  ClearDerived;
  Bytes := Length(Frame.Pixels);
  if Pointer(Frame.Pixels) = Pointer(FSample.Frame.Pixels) then
    Bytes := 0;
  if not SetCharge(FDerivedBytes, Bytes) then
  begin
    Inc(FStats.UncachedTransforms);
    Exit(lsOk);
  end;
  FDerived := Frame;
  FDerivedArea := Area;
  FDerivedGeneration := FSample.SourceGeneration;
end;

function TLdCaptureFeed.NewReader: ILdCapture;
begin
  Result := TLdFeedReader.Create(Self as ILdCaptureFeed);
end;

procedure TLdCaptureFeed.Close;
begin
  FClosed := True;
  Invalidate;
  FGuard := nil;
  FRevocation := nil;
  FRevision := nil;
  FShareRevision := nil;
  FSource := nil;  // source lifetime is owned by the caller
end;

constructor TLdFeedReader.Create(const Feed: ILdCaptureFeed);
begin
  inherited Create;
  FFeed := Feed;
end;

function TLdFeedReader.CheckAccess: TLdStatus;
begin
  if FClosed then
    Exit(lsClosed);
  Result := FFeed.CheckAccess;
  if (Result <> lsOk) or (FLast.DesktopRevision <> FFeed.Revision) or
    (FLast.ShareRevision <> FFeed.ShareRevision) then
    FLast := Default(TLdCaptureSample);
end;

function TLdFeedReader.Revision: QWord;
begin
  Result := 0;
  if not FClosed then
    Result := FFeed.Revision;
end;

function TLdFeedReader.ShareRevision: QWord;
begin
  Result := 0;
  if not FClosed then
    Result := FFeed.ShareRevision;
end;

function TLdFeedReader.GuardDiagnostic: string;
var
  D: ILdDesktopGuardDiagnostics;
begin
  Result := '';
  if Supports(FFeed, ILdDesktopGuardDiagnostics, D) then
    Result := D.GuardDiagnostic;
end;

function TLdFeedReader.AccessDetails: TLdDesktopAccessInfo;
var
  D: ILdDesktopAccessDetails;
begin
  Result := Default(TLdDesktopAccessInfo);
  Result.Status := lsAgain;
  Result.Reason := darUnavailable;
  if Supports(FFeed, ILdDesktopAccessDetails, D) then
    Result := D.AccessDetails;
  if FClosed then
  begin
    Result.Status := lsClosed;
    Result.Reason := darClosed;
  end;
end;

function TLdFeedReader.NextSample(out Sample: TLdCaptureSample): TLdStatus;
begin
  Sample := Default(TLdCaptureSample);
  Result := CheckAccess;
  if Result <> lsOk then
    Exit;
  Result := FFeed.Snapshot(Sample);
  if Result <> lsOk then
    Exit;
  if Sample.SourceGeneration = FSeen then
  begin
    Sample := Default(TLdCaptureSample);
    Exit(lsAgain);
  end;
  if Sample.Damage.BaseSequence <> FSeen then
    Sample.Damage := Default(TLdFrameDamage);
  FSeen := Sample.SourceGeneration;
  FLast := Sample;
  FLast.Frame.Pixels := '';  // retain only metadata needed by DescribeLayout
  FLast.Layout.Items := Copy(Sample.Layout.Items);
end;

function TLdFeedReader.Next(out Frame: TLdFrame): TLdStatus;
var
  S: TLdCaptureSample;
begin
  Result := NextSample(S);
  Frame := S.Frame;
end;

function TLdFeedReader.DescribeLayout(const Info: TLdFrameInfo; out Layout: TLdDisplayLayout): TLdStatus;
begin
  Layout := Default(TLdDisplayLayout);
  Result := CheckAccess;
  if Result <> lsOk then
    Exit;
  if (Info.Sequence = 0) or (Info.Sequence <> FLast.Frame.Info.Sequence) or
    (Info.Width <> FLast.Frame.Info.Width) or (Info.Height <> FLast.Frame.Info.Height) or
    (Info.Format <> FLast.Frame.Info.Format) or (Info.Stride <> FLast.Frame.Info.Stride) then
      Exit(lsAgain);
  Layout := FLast.Layout;
  Layout.Items := Copy(Layout.Items);
end;

function TLdFeedReader.Backend: string;
begin
  Result := 'feed';
end;

function TLdFeedReader.Capabilities: TLdCapabilities;
begin
  Result := [capCapture];
end;

procedure TLdFeedReader.Close;
begin
  FClosed := True;
  FLast := Default(TLdCaptureSample);
  FFeed := nil;
end;

function CreateCaptureFeed(const Source: ILdCapture; AllowUnverified: Boolean;
  MaxAgeMs: Cardinal; const Budget: ILdQueueBudget;
  const Revocation: ILdDesktopRevocation): ILdCaptureFeed;
begin
  Result := TLdCaptureFeed.Create(Source, AllowUnverified, MaxAgeMs, Budget, Revocation);
end;

end.

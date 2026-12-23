unit lazdesk.platform.capture;

{$mode objfpc}
{$H+}
{$B-}

// The native desktop context: one backend and one access guard. This unit
// contains no operating-system code; see kvm_backend_* for the adapters.

interface

uses
  lazdesk.core,
  lazdesk.capture,
  lazdesk.desktop,
  kvm_monitors,
  lazdesk.platform.backend,
  lazdesk.platform.guard;

type
  /// Capture, damage and layout of one authorized native source.
  // Create, call and close on one thread; the guard may be used elsewhere.
  TLdNativeCapture = class(TInterfacedObject, ILdCapture, ILdCaptureSample, ILdGuardedCapture,
    ILdCaptureLayout, ILdCaptureDamage, ILdCaptureActivity, ILdCaptureSize, ILdDesktopContext,
    ILdDesktopGuard, ILdDesktopGuardDiagnostics, ILdDesktopAccessDetails, ILdDesktopRevision,
    ILdNativeContext)
  private
    FBackend: TLdNativeBackend;
    FGuard: TLdNativeGuard;
    FName: string;
    FRegion: TLdRect;
    FCursorMode: TLdNativeCursorMode;
    FMaxW, FMaxH, FRate: Integer;
    FInput, FCanCapture, FClosed, FLeased: Boolean;
    FResetEpoch, FRestarts: QWord;
    // Last published image. Damage is only meaningful while FChained.
    FChained: Boolean;
    FChainRevision, FSequence, FNativeSequence, FImageMs: QWord;
    FObserved, FConverted: QWord;
    FPrevious: TLdFrame;
    FDamage: TLdFrameDamage;
    procedure AcquireLease;
    procedure ReleaseLease;
    function Access(Force: Boolean): TLdStatus;
    procedure BreakChain;
    function ReplaceFailed: TLdStatus;
    function Capture(out Sample: TLdCaptureSample): TLdStatus;
    procedure Publish(var Image: TLdNativeImage; Chained: Boolean; var Sample: TLdCaptureSample);
    function MonitorLayout(const Info: TLdFrameInfo): TLdDisplayLayout;
  public
    constructor Create(const Options: TLdCaptureOptions; NeedCapture: Boolean);
    destructor Destroy; override;
    procedure Close;
    function Backend: string;
    function Capabilities: TLdCapabilities;
    function Next(out Frame: TLdFrame): TLdStatus;
    function NextSample(out Sample: TLdCaptureSample): TLdStatus;
    function OwnsAccessChecks: Boolean;
    function DescribeDamage(const Info: TLdFrameInfo; out Damage: TLdFrameDamage): TLdStatus;
    function DescribeLayout(const Info: TLdFrameInfo; out Layout: TLdDisplayLayout): TLdStatus;
    function SetActivity(FPS: Integer): TLdStatus;
    function SetCaptureSize(MaxWidth, MaxHeight: Integer): TLdStatus;
    function CheckAccess: TLdStatus;
    function GuardDiagnostic: string;
    function AccessDetails: TLdDesktopAccessInfo;
    function Revision: QWord;
    function Guard: TLdNativeGuard;
    function Source: TLdNativeBackend;
    function Surface: TKvmMonitor;
    function CursorMode: TLdNativeCursorMode;
  end;

implementation

uses
  SysUtils,
  {$IFDEF WINDOWS}
  kvm_backend_windows,
  {$ENDIF}
  {$IFDEF LINUX}
  kvm_backend_linux,
  {$ENDIF}
  {$IFDEF DARWIN}
  kvm_backend_mac,
  {$ENDIF}
  kvm_frame;

var
  LeaseLock: TRTLCriticalSection;
  Leased: Boolean;

function SizeLimit(Value: Integer): Integer;
begin
  Result := Value;
  if Result = 0 then
    Result := LDMaxSide;
end;

constructor TLdNativeCapture.Create(const Options: TLdCaptureOptions; NeedCapture: Boolean);
var
  Config: TLdBackendConfig;
  Policy: TLdGuardPolicy;
  Reason, Fallback: string;
begin
  inherited Create;
  if not ValidCaptureOptions(Options) then
    raise ELazDesk.Create('Invalid capture configuration');
  if Options.Isolated then
    raise ELazDesk.Create('Isolated helper must be opened through the worker');
  if Options.DisableSessionGuard and not SessionGuardOptional then
    raise ELazDesk.Create('Disabling the OS session guard is supported only on Linux');
  if Options.AllowInput and (Options.Region.W <> 0) then
    raise ELazDesk.Create('Native region capture is viewing-only');
  if (Options.Revocation <> nil) and Options.Revocation.Revoked(Reason) then
    raise ELazDesk.Create('Desktop access revoked before startup');
  FCanCapture := NeedCapture;
  FInput := Options.AllowInput;
  FRegion := Options.Region;
  FCursorMode := Options.CursorMode;
  FRate := Options.FPS;
  FMaxW := SizeLimit(Options.MaxWidth);
  FMaxH := SizeLimit(Options.MaxHeight);
  if FInput and ExclusiveInputContext then
    AcquireLease;

  Config := Default(TLdBackendConfig);
  Config.FPS := Options.FPS;
  Config.WholeDesktop := (Options.Monitor = 0) and (Options.ExpectedNativeID = 0);
  Config.Region := Options.Region;
  Config.FastScaling := Options.FastScaling;
  Config.CursorMode := Options.CursorMode;
  Config.SeparateCursor := Options.SeparateCursor;
  Config.AllowInput := Options.AllowInput;
  Config.NeedCapture := NeedCapture;
  Config.PortalMultiple := Options.PortalMultiple;
  Config.Cancel := Options.Revocation;
  FBackend := OpenNativeBackend(LowerCase(Options.Backend), Config, Fallback);
  FName := FBackend.Name;
  if Options.PortalMultiple and not FBackend.OwnsLayout then
    raise ELazDesk.Create('PortalMultiple is only supported by Wayland');
  if FInput then
    FInput := FBackend.ControlAvailable(Reason);

  Policy := Default(TLdGuardPolicy);
  Policy.Revocation := Options.Revocation;
  Policy.AllowUnverified := Options.AllowUnverifiedGuard;
  Policy.DisableSessionGuard := Options.DisableSessionGuard;
  Policy.Input := FInput;
  Policy.Monitor := Options.Monitor;
  Policy.ExpectedNativeID := Options.ExpectedNativeID;
  Policy.Region := Options.Region;
  FGuard := TLdNativeGuard.Create(Policy, FBackend);
  if Fallback <> '' then
    FGuard.SetFallback(Fallback);
end;

destructor TLdNativeCapture.Destroy;
begin
  Close;
  FGuard.Free;
  inherited Destroy;
end;

procedure TLdNativeCapture.Close;
begin
  if FClosed then
    Exit;
  FClosed := True;
  FPrevious := Default(TLdFrame);
  try
    if FGuard <> nil then
      FGuard.Close;
    FreeAndNil(FBackend);
  finally
    ReleaseLease;
  end;
end;

procedure TLdNativeCapture.AcquireLease;
begin
  EnterCriticalSection(LeaseLock);
  try
    if Leased then
      raise ELazDesk.Create('Native interactive desktop already leased');
    Leased := True;
    FLeased := True;
  finally
    LeaveCriticalSection(LeaseLock);
  end;
end;

procedure TLdNativeCapture.ReleaseLease;
begin
  if not FLeased then
    Exit;
  EnterCriticalSection(LeaseLock);
  Leased := False;
  FLeased := False;
  LeaveCriticalSection(LeaseLock);
end;

function TLdNativeCapture.Backend: string;
begin
  Result := FName;
end;

function TLdNativeCapture.Guard: TLdNativeGuard;
begin
  Result := FGuard;
end;

function TLdNativeCapture.Source: TLdNativeBackend;
begin
  Result := FBackend;
end;

function TLdNativeCapture.Surface: TKvmMonitor;
begin
  Result := MonitorRegion(FGuard.State.Monitor, FRegion);
end;

function TLdNativeCapture.CursorMode: TLdNativeCursorMode;
begin
  Result := FCursorMode;
end;

function TLdNativeCapture.CheckAccess: TLdStatus;
begin
  Result := FGuard.Check;
end;

function TLdNativeCapture.GuardDiagnostic: string;
begin
  Result := FGuard.Details.Diagnostic;
end;

function TLdNativeCapture.AccessDetails: TLdDesktopAccessInfo;
begin
  Result := FGuard.Details;
end;

function TLdNativeCapture.Revision: QWord;
begin
  Result := FGuard.State.Revision;
end;

function TLdNativeCapture.Capabilities: TLdCapabilities;
begin
  Result := [];
  if FClosed or not FGuard.Alive then
    Exit;
  if FCanCapture then
    Result := Result + [capCapture, capMultiInstance];
  if not FBackend.OwnsLayout then
    Include(Result, capMonitorSelection);
  if FBackend.PromptsForPermission then
    Include(Result, capPermissionPrompt);
  if FGuard.InputAllowed then
    Result := Result + [capMouse, capKeyboard];
  if FBackend.CursorEmbedded then
    Include(Result, capCursorEmbedded);
end;

// One decision under the configured policy, reduced to a capture result.
function TLdNativeCapture.Access(Force: Boolean): TLdStatus;
begin
  Result := FGuard.Check(Force);
  if FGuard.Allows(Result) then
    Result := lsOk
  else if not (Result in [lsUnsupported, lsSuspended]) then
    Result := lsDenied;
end;

procedure TLdNativeCapture.BreakChain;
begin
  FChained := False;
  FDamage := Default(TLdFrameDamage);
end;

function TLdNativeCapture.Next(out Frame: TLdFrame): TLdStatus;
var
  Sample: TLdCaptureSample;
begin
  Result := NextSample(Sample);
  Frame := Sample.Frame;
end;

function TLdNativeCapture.NextSample(out Sample: TLdCaptureSample): TLdStatus;
begin
  Sample := Default(TLdCaptureSample);
  if FClosed then
    Exit(lsClosed);
  if not FCanCapture then
    Exit(lsUnsupported);
  try
    Result := Capture(Sample);
  except
    Result := lsFailed;
  end;
  if Result = lsOk then
    Exit;
  // A failed or discarded acquisition is not a reference for later damage.
  BreakChain;
  Sample := Default(TLdCaptureSample);
end;

function TLdNativeCapture.OwnsAccessChecks: Boolean;
begin
  Result := True;
end;

// Access is decided before the acquisition, then again before publishing its
// pixels. Any revision change in between discards them.
function TLdNativeCapture.Capture(out Sample: TLdCaptureSample): TLdStatus;
var
  State: TLdGuardState;
  Image: TLdNativeImage;
  NativeStatus: TLdStatus;
  Chained: Boolean;
begin
  Sample := Default(TLdCaptureSample);
  Result := Access(False);
  if Result <> lsOk then
    Exit;
  State := FGuard.State;
  if State.ResetEpoch <> FResetEpoch then
  begin
    FBackend.Reset;
    FResetEpoch := State.ResetEpoch;
  end;
  Chained := FChained and (FChainRevision = State.Revision);
  BreakChain;
  Image := Default(TLdNativeImage);
  Image.NewPixels := True;
  Image.DamageCount := -1;
  NativeStatus := FBackend.Acquire(State.Monitor, FMaxW, FMaxH, Image);
  if Image.Restarted then
    FGuard.NextRevision;
  if NativeStatus <> lsOk then
  begin
    Result := ReplaceFailed;
    if Result <> lsOk then
      Exit;
  end;
  Result := Access(FBackend.NeedsFreshCheck);
  if Result <> lsOk then
    Exit;
  if FGuard.State.Revision <> State.Revision then
    Exit(lsAgain);
  if NativeStatus <> lsOk then
    Exit(NativeStatus);
  if (Image.Geometry <> 0) and (Image.Geometry <> State.Geometry) then
    Exit(lsAgain);
  if (FCursorMode in [ncmHidden, ncmSeparate]) and FBackend.CursorEmbedded then
    Exit(lsUnsupported);
  Sample.DesktopRevision := State.Revision;
  Sample.SourceGeneration := State.SourceEpoch + FRestarts;
  Publish(Image, Chained, Sample);
  if not ValidFrame(Sample.Frame) then
    Exit(lsInvalid);
  Result := DescribeLayout(Sample.Frame.Info, Sample.Layout);
end;

// Replace a backend that cannot work, only within the same authorized desktop.
// Returns lsOk when there is nothing to replace, lsAgain once replaced.
function TLdNativeCapture.ReplaceFailed: TLdStatus;
var
  Replacement: TLdNativeBackend;
  Reason: string;
begin
  Replacement := FBackend.CreateFallback(Reason);
  if Replacement = nil then
    Exit(lsOk);
  // The failure may be a protected desktop being shown: decide again first.
  Result := Access(True);
  if Result <> lsOk then
  begin
    Replacement.Free;
    Exit;
  end;
  FGuard.ReplaceBackend(Replacement, Reason);
  FBackend.Free;
  FBackend := Replacement;
  FName := FBackend.Name;
  Result := lsAgain;
end;

procedure TLdNativeCapture.Publish(var Image: TLdNativeImage; Chained: Boolean;
  var Sample: TLdCaptureSample);
begin
  Inc(FSequence);
  Sample.Frame.Info.Width := Image.Pixels.Width;
  Sample.Frame.Info.Height := Image.Pixels.Height;
  Sample.Frame.Info.Stride := Image.Pixels.Width * 3;
  Sample.Frame.Info.Format := pfRGB24;
  if Image.Pixels.Order = kpoBGR then
    Sample.Frame.Info.Format := pfBGR24;
  Sample.Frame.Info.Sequence := FSequence;
  Sample.Frame.Pixels := Image.Pixels.RGB;

  // Exact native damage needs an uninterrupted chain. Other sources compare
  // immutable output pixels: compositor damage may omit skipped frames.
  if Chained then
  begin
    if Image.ExactDamage then
      FDamage := Image.Damage
    else if not Image.NewPixels then
      FDamage.Kind := dkUnchanged;
    if FDamage.Kind = dkUnknown then
      FDamage := CompareCaptureDamage(FPrevious, Sample.Frame)
    else
      FDamage.BaseSequence := FPrevious.Info.Sequence;
    Image.NewPixels := FDamage.Kind <> dkUnchanged;
    if not Image.NewPixels then
      Sample.Frame.Pixels := FPrevious.Pixels;  // keep one copy of equal images
  end;
  if Image.NewPixels or (FNativeSequence = 0) then
  begin
    Inc(FNativeSequence);
    FImageMs := GetTickCount64;
  end;
  if Image.Sequence <> 0 then
    FNativeSequence := Image.Sequence;
  Sample.Frame.Info.TimeMs := FImageMs;
  FPrevious := Sample.Frame;
  FChainRevision := Sample.DesktopRevision;
  FChained := True;

  Inc(FObserved);
  if Image.NewPixels then
    Inc(FConverted);
  Sample.NativeSequence := FNativeSequence;
  Sample.NativeTimeNs := Image.TimeNs;
  Sample.NewNativeImage := Image.NewPixels;
  Sample.ProtectedMasked := Image.ProtectedMasked;
  Sample.CursorSampled := Image.CursorSampled;
  Sample.Cursor := Image.Cursor;
  Sample.NativeDamageCount := Image.DamageCount;
  Sample.NativeDamageKnown := Image.DamageCount >= 0;
  DescribeDamage(Sample.Frame.Info, Sample.Damage);
  Sample.Sources := FBackend.SourceStats;
  if Sample.Sources = nil then
  begin
    // A virtual desktop is one capture surface: do not manufacture
    // per-monitor measurements from the combined image.
    SetLength(Sample.Sources, 1);
    Sample.Sources[0] := Default(TLdCaptureSourceMetrics);
    Sample.Sources[0].DisplayId := FGuard.State.Monitor.NativeID;
    Sample.Sources[0].Width := Sample.Frame.Info.Width;
    Sample.Sources[0].Height := Sample.Frame.Info.Height;
    Sample.Sources[0].Observations := FObserved;
    Sample.Sources[0].Converted := FConverted;
    Sample.Sources[0].NativeTimeNs := Image.TimeNs;
  end;
  Sample.PublishedAtMs := GetTickCount64;
end;

function TLdNativeCapture.DescribeDamage(const Info: TLdFrameInfo;
  out Damage: TLdFrameDamage): TLdStatus;
begin
  Damage := Default(TLdFrameDamage);
  if FClosed or not FChained or (Info.Sequence <> FSequence) or
    (FChainRevision <> FGuard.State.Revision) then
    Exit(lsAgain);
  if ValidDamage(FDamage, Info) then
  begin
    Damage := FDamage;
    Damage.Areas := Copy(Damage.Areas);
  end;
  Result := lsOk;
end;

function TLdNativeCapture.DescribeLayout(const Info: TLdFrameInfo;
  out Layout: TLdDisplayLayout): TLdStatus;
begin
  Layout := SurfaceLayout(Info.Width, Info.Height);
  if FClosed or not FCanCapture then
    Exit(lsClosed);
  Result := lsOk;
  if not FBackend.OwnsLayout then
  begin
    Layout := MonitorLayout(Info);
    if not ValidDisplayLayout(Layout) then
      Layout := SurfaceLayout(Info.Width, Info.Height);
    Exit;
  end;
  // The portal authorizes only its own surface: never advertise the screens
  // of an unrelated X11 connection.
  Layout := FBackend.Layout;
  if not ValidDisplayLayout(Layout) or (Layout.Width <> Info.Width) or
    (Layout.Height <> Info.Height) then
    Result := lsAgain;
end;

function TLdNativeCapture.MonitorLayout(const Info: TLdFrameInfo): TLdDisplayLayout;
var
  State: TLdGuardState;
  Items: TKvmMonitors;
  Target: TKvmMonitor;
  Area: TLdRect;
  I: Integer;

  function ToRect(const M: TKvmMonitor): TLdRect;
  begin
    Result.X := M.Bounds.X;
    Result.Y := M.Bounds.Y;
    Result.W := M.Bounds.W;
    Result.H := M.Bounds.H;
  end;

begin
  Result := SurfaceLayout(Info.Width, Info.Height);
  State := FGuard.State;
  Target := MonitorRegion(State.Monitor, FRegion);
  Result.Bounds := ToRect(Target);
  if FRegion.W <> 0 then
    Exit;  // isolated region, not a physical monitor layout
  if (Target.NativeID = 0) and FBackend.HasVirtualDesktop then
    // Index zero is the virtual desktop itself, not a physical screen.
    Items := Copy(State.Topology, 1, Length(State.Topology) - 1)
  else
  begin
    SetLength(Items, 1);
    Items[0] := Target;
  end;
  if Length(Items) > LDMaxDisplays then
    SetLength(Items, LDMaxDisplays);
  SetLength(Result.Items, Length(Items));
  for I := 0 to High(Items) do
  begin
    Result.Items[I] := Default(TLdDisplay);
    Result.Items[I].Id := Items[I].NativeID;
    Result.Items[I].Name := Items[I].Name;
    if (Items[I].Name = '') or (Length(Items[I].Name) > LDMaxDisplayName) then
      Result.Items[I].Name := 'Display ' + IntToStr(I + 1);
    Result.Items[I].Bounds := ToRect(Items[I]);
    Result.Items[I].PixelWidth := Items[I].PixelW;
    Result.Items[I].PixelHeight := Items[I].PixelH;
  end;
  for I := 0 to High(Items) do
    if not DisplayArea(Result, I, Area) then
      // No exact crop inside the authorized source: describe one surface.
      Exit(SurfaceLayout(Info.Width, Info.Height));
end;

function TLdNativeCapture.SetActivity(FPS: Integer): TLdStatus;
begin
  if FClosed then
    Exit(lsClosed);
  if not (FPS in [0..60]) then
    Exit(lsInvalid);
  if FPS = FRate then
    Exit(lsOk);
  FRate := FPS;
  if FPS = 0 then
    FBackend.Reset
  else
    FBackend.SetRate(FPS);
  if (FPS = 0) or FBackend.RateRestartsSource then
  begin
    Inc(FRestarts);
    BreakChain;
    FPrevious := Default(TLdFrame);
  end;
  Result := lsOk;
end;

function TLdNativeCapture.SetCaptureSize(MaxWidth, MaxHeight: Integer): TLdStatus;
begin
  if FClosed then
    Exit(lsClosed);
  if (MaxWidth < 0) or (MaxWidth > LDMaxSide) or (MaxHeight < 0) or (MaxHeight > LDMaxSide) then
    Exit(lsInvalid);
  if (SizeLimit(MaxWidth) = FMaxW) and (SizeLimit(MaxHeight) = FMaxH) then
    Exit(lsOk);
  FMaxW := SizeLimit(MaxWidth);
  FMaxH := SizeLimit(MaxHeight);
  BreakChain;
  FPrevious := Default(TLdFrame);
  FGuard.NextRevision;
  Result := lsOk;
end;

initialization
  InitCriticalSection(LeaseLock);

finalization
  DoneCriticalSection(LeaseLock);

end.

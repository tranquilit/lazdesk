unit lazdesk.capture;

{$mode objfpc}
{$H+}
{$pointermath on}

interface

uses
  SysUtils,
  lazdesk.core,
  lazdesk.cursor,
  lazdesk.desktop;

type
  /// Portable capture interface providing frames and backend information.
  ILdCapture = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A11}']
    /// Acquire the next frame, returning a status rather than assuming a frame is available.
    function Next(out Frame: TLdFrame): TLdStatus;
    /// Return the capture backend identifier.
    function Backend: string;
    /// Return the capture backend's advertised features.
    function Capabilities: TLdCapabilities;
    /// Stop acquisition and release capture resources.
    procedure Close;
  end;

  /// Cumulative counters for a single authorized producer, scoped to its
  // native context lifetime. Counters may reset on a native restart.
  // DisplayId=0 identifies an opaque surface;
  // Wayland uses a session-relative source id, not a physical OS monitor id.
  TLdCaptureSourceMetrics = packed record
    DisplayId: QWord;
    Width, Height: Cardinal;
    /// Native observations; includes cached reads for DXGI, producer buffers for PipeWire.
    Observations: QWord;
    /// Pixel conversions or changed-image observations, as reported by backend.
    Converted: QWord;
    /// Intermediate producer buffers skipped before publication (when known).
    Skipped: QWord;
    NativeTimeNs: QWord;
    /// Bit 0: Skipped is measured; other bits reserved.
    Flags: QWord;
  end;
  TLdCaptureSourceMetricsArray = array of TLdCaptureSourceMetrics;

  /// An immutable frame and its authorized geometry from one acquisition.
  TLdCaptureSample = record
    Frame: TLdFrame;
    Layout: TLdDisplayLayout;
    DesktopRevision, ShareRevision: QWord;
    /// Lifetime of the native source, independent of image sequence.
    SourceGeneration: QWord;
    /// Source-local sequence of native observations (zero when not reported).
    NativeSequence: QWord;
    /// Native monotonic timestamp in nanoseconds (zero if unavailable).
    // Compare only within the same source generation and native clock.
    NativeTimeNs: QWord;
    /// Local monotonic time at publication, not the native presentation time.
    PublishedAtMs: QWord;
    /// True if the producer knows that these are new native pixels.
    NewNativeImage: Boolean;
    /// Backend reports that the operating system masked protected content.
    ProtectedMasked: Boolean;
    Damage: TLdFrameDamage;
    /// Advisory producer-reported rectangle count, not a delta authorization.
    NativeDamageKnown: Boolean;
    NativeDamageCount: Integer;
    Sources: TLdCaptureSourceMetricsArray;
    /// Optional cursor sampled on the capture thread, avoiding a synchronous RPC.
    CursorSampled: Boolean;
    Cursor: TLdCursor;
  end;

  /// Metadata-only snapshot suitable for diagnostics; never retains pixels.
  TLdCaptureInfo = record
    Frame: TLdFrameInfo;
    Layout: TLdDisplayLayout;
    DesktopRevision, ShareRevision, SourceGeneration, NativeSequence,
      NativeTimeNs, PublishedAtMs: QWord;
    NewNativeImage, ProtectedMasked: Boolean;
    Damage: TLdFrameDamage;
    /// Advisory producer-reported rectangle count, not a delta authorization.
    NativeDamageKnown: Boolean;
    NativeDamageCount: Integer;
    Sources: TLdCaptureSourceMetricsArray;
  end;

  /// Application-selected surface revision, independent of OS authorization.
  ILdShareRevision = interface
    ['{910F36B5-59A7-4F86-9CC9-BC9438C22706}']
    /// Return the current application-selected surface revision.
    function ShareRevision: QWord;
  end;

  /// Optional sample-aware capture contract carrying geometry, revisions and damage.
  ILdCaptureSample = interface
    ['{910F36B5-59A7-4F86-9CC9-BC9438C22701}']
    /// Acquire a frame together with its associated layout and revision metadata.
    function NextSample(out Sample: TLdCaptureSample): TLdStatus;
  end;

  /// The source owns its access transaction: NextSample decides before and after
  // the acquisition, discards pixels of a superseded revision and stamps the
  // sample. Its caller only keeps one decision, right before publication.
  ILdGuardedCapture = interface
    ['{5E6D3A44-7E0B-4C0D-8E0A-3B7B5F6E2C19}']
    function OwnsAccessChecks: Boolean;
  end;

  /// Optional last-acquisition metadata, owner thread, valid only for Info.
  ILdCaptureDamage = interface
    ['{9DF42AB8-7A31-4DBB-9B9B-45F1742A2A11}']
    /// Return damage metadata for the exact supplied frame information, if available.
    function DescribeDamage(const Info: TLdFrameInfo; out Damage: TLdFrameDamage): TLdStatus;
  end;

  /// Optional request-driven capture: lsAgain while a worker owns a request.
  // An owner scheduler may poll earlier instead of waiting a full frame period.
  ILdCapturePending = interface
    ['{678C1861-9CEE-40DC-8291-91671C59D6C2}']
    /// Report whether a request remains outstanding in the capture implementation.
    function Pending: Boolean;
  end;

  /// Demand-driven continuous acquisition. The native worker owns cadence
  // and a one-sample mailbox; zero stops and discards unpublished samples.
  ILdCaptureDrive = interface
    ['{6F6C8CE7-0A08-4FA5-9478-AA13B0D3901C}']
    procedure SetCaptureRate(FPS: Integer);
  end;

  /// Native production control, called only on the source's owning thread.
  // Zero suspends production and invalidates native caches; positive values
  // request a rate (which push sources may implement as a ceiling).
  ILdCaptureActivity = interface
    ['{F1C3B834-68CE-4F86-9C10-C56A17A58DA1}']
    function SetActivity(FPS: Integer): TLdStatus;
  end;

  /// Optional configuration of the already authorized source.
  // No monitor identity change or permission expansion is implicit.
  ILdCaptureSize = interface
    ['{95D57128-A1C7-4CDA-906F-C5E56E4558FE}']
    function SetCaptureSize(MaxWidth, MaxHeight: Integer): TLdStatus;
  end;

  /// Bind a host revocation signal before acquiring or publishing frames.
  ILdCaptureRevocation = interface
    ['{826EB33C-0684-4B78-A364-1FA80D268142}']
    procedure BindRevocation(const Signal: ILdDesktopRevocation);
  end;

  /// Optional service for enumerating displays exposed by a capture backend.
  ILdDisplayProvider = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A12}']
    /// Return the display descriptors available from the source.
    function Displays(out Items: TLdDisplays): TLdStatus;
  end;

  /// Describes ONLY the authorized source associated with the given frame.
  // Called on the source owner thread immediately after a successful Next.
  ILdCaptureLayout = interface
    ['{37CE156E-4F8E-4F08-A928-00C6F0A44981}']
    /// Describe the authorized pixel surface corresponding to the specified acquisition.
    function DescribeLayout(const Info: TLdFrameInfo;
      out Layout: TLdDisplayLayout): TLdStatus;
  end;

  /// Native cursor acquisition policy: automatic follows the host preference.
  // Hidden requests no cursor in the pixels. Separate requires a supported
  // cursor metadata channel; embedded requests native cursor rendering.
  TLdNativeCursorMode = (ncmAuto, ncmHidden, ncmEmbedded, ncmSeparate);

  /// Backend, monitor index, capture rate and native interaction/security options.
  TLdCaptureOptions = record
    Backend: string;
    Monitor, FPS: Integer;
    /// Optional pin to a native monitor identifier; zero means use the index.
    ExpectedNativeID: QWord;
    /// Native output size ceiling; zero means native size.
    MaxWidth, MaxHeight: Integer;
    /// Region relative to the selected source's logical bounds (empty = all).
    Region: TLdRect;
    /// Prefer low-cost nearest-neighbour scaling for CPU/native GDI paths.
    // Default False uses filtered scaling where supported.
    FastScaling: Boolean;
    /// Shared irreversible host revocation signal; retained by the worker.
    Revocation: ILdDesktopRevocation;
    AllowInput, SeparateCursor: Boolean;
    CursorMode: TLdNativeCursorMode;
    /// Wayland only: request multiple authorized outputs in one consent dialog.
    // View-only; layout is an isolated montage, never an input coordinate space.
    PortalMultiple: Boolean;
    /// Optional process-isolated capture for bounded host-side cancellation.
    // View-only, no clipboard. Requires the trusted helper beside the executable.
    Isolated: Boolean;
    StartupTimeoutMs, OperationTimeoutMs: Cardinal;
    /// Explicit host attestation only; never overrides native denial.
    AllowUnverifiedGuard: Boolean;
    // Explicit Linux-only override of the logind session check. Defaults to
    // False. Native permissions, connection lifetime and topology checks remain.
    DisableSessionGuard: Boolean;
  end;

  /// Startup registry callback used to instantiate a capture backend.
  TLdCaptureFactory = function(const Options: TLdCaptureOptions): ILdCapture;

type
  /// Host decision used instead of the source's own guard.
  TLdAccessGate = function: Boolean of object;

  /// All optional contracts of one source, resolved once by its owner.
  // Clear the record on the owner thread before closing the source.
  TLdCaptureFeatures = record
    Capture: ILdCapture;
    Samples: ILdCaptureSample;
    Layout: ILdCaptureLayout;
    Damage: ILdCaptureDamage;
    Pending: ILdCapturePending;
    Drive: ILdCaptureDrive;
    Activity: ILdCaptureActivity;
    Size: ILdCaptureSize;
    Binding: ILdCaptureRevocation;
    ShareRevision: ILdShareRevision;
    /// NextSample already decides access around the acquisition.
    Guarded: Boolean;
    Guard: ILdDesktopGuard;
    Poll: ILdDesktopPoll;
    Revision: ILdDesktopRevision;
    Diagnostics: ILdDesktopGuardDiagnostics;
    Access: ILdDesktopAccessDetails;
  end;

/// Resolve the optional contracts of a source; absent ones are nil.
function QueryCaptureFeatures(const Source: ILdCapture): TLdCaptureFeatures;
/// Read one sample from any source, completing it when the source only returns
// frames. Performs no access check: the caller owns the transaction.
function ReadSourceSample(const Source: TLdCaptureFeatures; Revision: QWord;
  out Sample: TLdCaptureSample): TLdStatus;
/// Bound the optional metadata and detach every array from the producer.
procedure DetachSample(var Sample: TLdCaptureSample);

/// Acquire a validated sample with access and revision checks before and after capture.
function AcquireSample(const Source: ILdCapture; out Sample: TLdCaptureSample;
  AllowUnverified: Boolean = False; Gate: TLdAccessGate = nil): TLdStatus; overload;
function AcquireSample(const Source: TLdCaptureFeatures; out Sample: TLdCaptureSample;
  AllowUnverified: Boolean = False; Gate: TLdAccessGate = nil): TLdStatus; overload;
/// Check frame, layout, sequence and matching pixel dimensions.
function ValidCaptureSample(const Sample: TLdCaptureSample): Boolean;
/// Compare two validated immutable CPU frames: exact conservative tile damage.
function CompareCaptureDamage(const Previous, Current: TLdFrame): TLdFrameDamage;
/// The only place where a sample is reduced to its metadata.
function CaptureMetadata(const Sample: TLdCaptureSample): TLdCaptureInfo;
/// Return the default capture backend and conservative interaction settings.
function DefaultCaptureOptions: TLdCaptureOptions;
/// Validate capture configuration without accessing a native desktop.
function ValidCaptureOptions(const O: TLdCaptureOptions; AllowDemandFPS: Boolean = False): Boolean;
/// Registration is a startup-only operation. No global capture instance.
procedure RegisterCapture(const Name: string; Factory: TLdCaptureFactory);
type
  /// List of registered capture factory names.
  TLdCaptureBackendNames = array of string;
/// Startup registry, not a promise that runtime libraries/permissions exist.
function RegisteredCaptureBackends: TLdCaptureBackendNames;
/// Instantiate the registered backend selected in Options.
function CreateCapture(const Options: TLdCaptureOptions): ILdCapture;
/// Create a deterministic in-memory test capture of the requested dimensions.
function CreateSyntheticCapture(W, H: Integer): ILdCapture;

implementation

function CaptureMetadata(const Sample: TLdCaptureSample): TLdCaptureInfo;
begin
  Result := Default(TLdCaptureInfo);
  Result.Frame := Sample.Frame.Info;
  Result.Layout := Sample.Layout;
  Result.Layout.Items := Copy(Sample.Layout.Items);
  Result.DesktopRevision := Sample.DesktopRevision;
  Result.ShareRevision := Sample.ShareRevision;
  Result.SourceGeneration := Sample.SourceGeneration;
  Result.NativeSequence := Sample.NativeSequence;
  Result.NativeTimeNs := Sample.NativeTimeNs;
  Result.PublishedAtMs := Sample.PublishedAtMs;
  Result.NewNativeImage := Sample.NewNativeImage;
  Result.ProtectedMasked := Sample.ProtectedMasked;
  Result.NativeDamageKnown := Sample.NativeDamageKnown;
  Result.NativeDamageCount := Sample.NativeDamageCount;
  Result.Sources := Copy(Sample.Sources);
  Result.Damage := Sample.Damage;
  Result.Damage.Areas := Copy(Sample.Damage.Areas);
end;

function CompareCaptureDamage(const Previous, Current: TLdFrame): TLdFrameDamage;
const
  Tile = 64;
var
  X, Y, TX, TY, W, H, Bpp, OffsetA, OffsetB, N: Integer;
  Different: Boolean;
  DirtyPixels: Int64;
  Areas: TLdRects;
begin
  Result := Default(TLdFrameDamage);
  if not ValidFrame(Previous) or not ValidFrame(Current) or
    (Previous.Info.Sequence = 0) or (Previous.Info.Sequence >= Current.Info.Sequence) or
    (Previous.Info.Width <> Current.Info.Width) or (Previous.Info.Height <> Current.Info.Height) or
    (Previous.Info.Format <> Current.Info.Format) then
    Exit;
  Bpp := BytesPerPixel(Current.Info.Format);
  SetLength(Areas, LDMaxPatches);
  N := 0;
  DirtyPixels := 0;
  TY := 0;
  while TY < Current.Info.Height do
  begin
    H := Current.Info.Height - TY;
    if H > Tile then
      H := Tile;
    TX := 0;
    while TX < Current.Info.Width do
    begin
      W := Current.Info.Width - TX;
      if W > Tile then
        W := Tile;
      Different := False;
      for Y := TY to TY + H - 1 do
      begin
        OffsetA := Y * Previous.Info.Stride + TX * Bpp + 1;
        OffsetB := Y * Current.Info.Stride + TX * Bpp + 1;
        if not CompareMem(@Previous.Pixels[OffsetA], @Current.Pixels[OffsetB], W * Bpp) then
        begin
          Different := True;
          Break;
        end;
      end;
      if Different then
      begin
        Inc(DirtyPixels, Int64(W) * H);
        if (N = LDMaxPatches) or
          (DirtyPixels * 2 > Int64(Current.Info.Width) * Current.Info.Height) then
        begin
          Result.Kind := dkFull;
          Exit;
        end;
        // Only merge horizontally adjacent tiles in the same row.
        X := N - 1;
        if (X >= 0) and (Areas[X].Y = TY) and (Areas[X].X + Areas[X].W = TX) then
          Inc(Areas[X].W, W)
        else
        begin
          Areas[N].X := TX;
          Areas[N].Y := TY;
          Areas[N].W := W;
          Areas[N].H := H;
          Inc(N);
        end;
      end;
      Inc(TX, W);
    end;
    Inc(TY, H);
  end;
  Result.BaseSequence := Previous.Info.Sequence;
  if N = 0 then
    Result.Kind := dkUnchanged
  else
  begin
    SetLength(Areas, N);
    Result.Kind := dkRegions;
    Result.Areas := Areas;
  end;
end;

function ValidCaptureSample(const Sample: TLdCaptureSample): Boolean;
begin
  Result := ValidFrame(Sample.Frame) and (Sample.Frame.Info.Sequence <> 0) and
    ValidDisplayLayout(Sample.Layout) and
    (Sample.Layout.Width = Sample.Frame.Info.Width) and
    (Sample.Layout.Height = Sample.Frame.Info.Height);
end;

function QueryCaptureFeatures(const Source: ILdCapture): TLdCaptureFeatures;
var
  Transaction: ILdGuardedCapture;
begin
  Result := Default(TLdCaptureFeatures);
  Result.Capture := Source;
  if Source = nil then
    Exit;
  Supports(Source, ILdCaptureSample, Result.Samples);
  Supports(Source, ILdCaptureLayout, Result.Layout);
  Supports(Source, ILdCaptureDamage, Result.Damage);
  Supports(Source, ILdCapturePending, Result.Pending);
  Supports(Source, ILdCaptureDrive, Result.Drive);
  Supports(Source, ILdCaptureActivity, Result.Activity);
  Supports(Source, ILdCaptureSize, Result.Size);
  Supports(Source, ILdCaptureRevocation, Result.Binding);
  Supports(Source, ILdShareRevision, Result.ShareRevision);
  Result.Guarded := (Result.Samples <> nil) and
    Supports(Source, ILdGuardedCapture, Transaction) and Transaction.OwnsAccessChecks;
  Supports(Source, ILdDesktopGuard, Result.Guard);
  Supports(Source, ILdDesktopPoll, Result.Poll);
  Supports(Source, ILdDesktopRevision, Result.Revision);
  Supports(Source, ILdDesktopGuardDiagnostics, Result.Diagnostics);
  Supports(Source, ILdDesktopAccessDetails, Result.Access);
end;

procedure DetachSample(var Sample: TLdCaptureSample);
begin
  if not ValidDamage(Sample.Damage, Sample.Frame.Info) then
    Sample.Damage := Default(TLdFrameDamage);
  Sample.Damage.Areas := Copy(Sample.Damage.Areas);
  if Length(Sample.Sources) > LDMaxDisplays then
    Sample.Sources := nil
  else
    Sample.Sources := Copy(Sample.Sources);
  if not Sample.NativeDamageKnown or (Sample.NativeDamageCount < 0) or
    (Sample.NativeDamageCount > 512) then
  begin
    Sample.NativeDamageKnown := False;
    Sample.NativeDamageCount := 0;
  end;
  Sample.Layout.Items := Copy(Sample.Layout.Items);
end;

function ReadSourceSample(const Source: TLdCaptureFeatures; Revision: QWord;
  out Sample: TLdCaptureSample): TLdStatus;
begin
  Sample := Default(TLdCaptureSample);
  if Source.Samples <> nil then
    Exit(Source.Samples.NextSample(Sample));
  Result := Source.Capture.Next(Sample.Frame);
  if Result <> lsOk then
    Exit;
  Sample.DesktopRevision := Revision;
  if Source.Damage <> nil then
    if Source.Damage.DescribeDamage(Sample.Frame.Info, Sample.Damage) <> lsOk then
      Sample.Damage := Default(TLdFrameDamage);
  Result := lsUnsupported;
  if Source.Layout <> nil then
    Result := Source.Layout.DescribeLayout(Sample.Frame.Info, Sample.Layout);
  if Result = lsUnsupported then
  begin
    Sample.Layout := SurfaceLayout(Sample.Frame.Info.Width, Sample.Frame.Info.Height);
    Result := lsOk;
  end;
end;

function AcquireSample(const Source: ILdCapture; out Sample: TLdCaptureSample;
  AllowUnverified: Boolean; Gate: TLdAccessGate): TLdStatus;
begin
  Result := AcquireSample(QueryCaptureFeatures(Source), Sample, AllowUnverified, Gate);
end;

function AcquireSample(const Source: TLdCaptureFeatures; out Sample: TLdCaptureSample;
  AllowUnverified: Boolean; Gate: TLdAccessGate): TLdStatus;
var
  Before, ShareBefore: QWord;
  Value: TLdCaptureSample;

  function Allowed: Boolean;
  begin
    if Assigned(Gate) then
      Exit(Gate());
    Result := DesktopAccessAllowed(Source.Guard, AllowUnverified);
  end;

  function DesktopRevision: QWord;
  begin
    Result := 0;
    if Source.Revision <> nil then
      Result := Source.Revision.Revision;
  end;

  function ShareRevision: QWord;
  begin
    Result := 0;
    if Source.ShareRevision <> nil then
      Result := Source.ShareRevision.ShareRevision;
  end;

begin
  Sample := Default(TLdCaptureSample);
  if Source.Capture = nil then
    Exit(lsInvalid);
  // An external gate is the host's own decision and always comes first.
  if (Assigned(Gate) or not Source.Guarded) and not Allowed then
    Exit(lsDenied);
  Before := DesktopRevision;
  ShareBefore := ShareRevision;
  Result := ReadSourceSample(Source, Before, Value);
  if Source.Guarded and (Result = lsOk) then
    Before := Value.DesktopRevision;
  if (Source.Samples = nil) and (Result = lsOk) then
    Value.ShareRevision := ShareBefore;
  // Check again even when acquisition failed: no stale sample escapes.
  if not Allowed then
    Exit(lsDenied);
  if (DesktopRevision <> Before) or (ShareRevision <> ShareBefore) then
    Exit(lsAgain);
  if Result <> lsOk then
    Exit;
  if (Source.ShareRevision <> nil) and (Value.ShareRevision <> ShareBefore) then
    Exit(lsAgain);
  if (Source.Revision <> nil) and (Value.DesktopRevision <> Before) then
    Exit(lsAgain);
  if not ValidCaptureSample(Value) then
    Exit(lsInvalid);
  if Value.SourceGeneration = 0 then
    Value.SourceGeneration := 1;
  if Value.PublishedAtMs = 0 then
    Value.PublishedAtMs := GetTickCount64;
  DetachSample(Value);
  Sample := Value;
end;

type
  TLdFactoryEntry = record
    Name: string;
    Factory: TLdCaptureFactory;
  end;

  TLdSynthetic = class(TInterfacedObject, ILdCapture, ILdCaptureLayout)
  private
    FW, FH: Integer;
    FSeq: QWord;
    FClosed, FDual: Boolean;
  public
    constructor Create(W, H: Integer; Dual: Boolean = False);
    function DescribeLayout(const Info: TLdFrameInfo;
      out Layout: TLdDisplayLayout): TLdStatus;
    function Next(out Frame: TLdFrame): TLdStatus;
    function Backend: string;
    function Capabilities: TLdCapabilities;
    procedure Close;
  end;

var
  Factories: array of TLdFactoryEntry;

function DefaultCaptureOptions: TLdCaptureOptions;
begin
  Result := Default(TLdCaptureOptions);
  Result.Backend := 'auto';
  Result.FPS := 15;
  Result.StartupTimeoutMs := 180000;
  Result.OperationTimeoutMs := 3000;
end;

function ValidCaptureOptions(const O: TLdCaptureOptions; AllowDemandFPS: Boolean): Boolean;
var
  HasRegion: Boolean;
begin
  HasRegion := (O.Region.X <> 0) or (O.Region.Y <> 0) or
    (O.Region.W <> 0) or (O.Region.H <> 0);
  Result := (O.Backend <> '') and (O.Monitor >= 0) and
    ((O.FPS in [1..60]) or (AllowDemandFPS and (O.FPS = 0))) and
    (O.MaxWidth >= 0) and (O.MaxWidth <= LDMaxSide) and
    (O.MaxHeight >= 0) and (O.MaxHeight <= LDMaxSide) and
    (not HasRegion or ((O.Region.X >= 0) and (O.Region.Y >= 0) and
      (O.Region.W > 0) and (O.Region.H > 0) and
      (Int64(O.Region.X) + O.Region.W <= LDMaxSide) and
      (Int64(O.Region.Y) + O.Region.H <= LDMaxSide))) and
    (not O.PortalMultiple or (not HasRegion and not O.AllowInput and (O.Monitor = 0) and
      (SameText(O.Backend, 'auto') or SameText(O.Backend, 'wayland')) and
      (O.CursorMode <> ncmSeparate))) and
    (not (O.Isolated or HasRegion) or not O.AllowInput) and
    ((O.StartupTimeoutMs = 0) or ((O.StartupTimeoutMs >= 1000) and (O.StartupTimeoutMs <= 300000))) and
    ((O.OperationTimeoutMs = 0) or ((O.OperationTimeoutMs >= 100) and (O.OperationTimeoutMs <= 30000)));
end;

procedure RegisterCapture(const Name: string; Factory: TLdCaptureFactory);
var
  I: Integer;
begin
  if (Name = '') or not Assigned(Factory) then
    raise ELazDesk.Create('Invalid factory');
  for I := 0 to High(Factories) do
    if SameText(Name, Factories[I].Name) then
      raise ELazDesk.Create('Duplicate capture: ' + Name);
  I := Length(Factories);
  SetLength(Factories, I + 1);
  Factories[I].Name := Name;
  Factories[I].Factory := Factory;
end;

function RegisteredCaptureBackends: TLdCaptureBackendNames;
var
  I: Integer;
begin
  SetLength(Result, Length(Factories));
  for I := 0 to High(Factories) do
    Result[I] := Factories[I].Name;
end;

function CreateCapture(const Options: TLdCaptureOptions): ILdCapture;
var
  I: Integer;
begin
  for I := 0 to High(Factories) do
    if SameText(Options.Backend, Factories[I].Name) then
      Exit(Factories[I].Factory(Options));
  raise ELazDesk.Create('Capture backend not registered: ' + Options.Backend);
end;

constructor TLdSynthetic.Create(W, H: Integer; Dual: Boolean);
var
  F: TLdFrame;
begin
  inherited Create;
  F := NewFrame(W, H, pfRGB24, 0, 0);
  FW := W;
  FH := H;
  FDual := Dual;
end;

function TLdSynthetic.Next(out Frame: TLdFrame): TLdStatus;
var
  X, Y: Integer;
  P: PByte;
begin
  Frame := Default(TLdFrame);
  if FClosed then
    Exit(lsClosed);
  Inc(FSeq);
  Frame := NewFrame(FW, FH, pfRGB24, FSeq, GetTickCount64);
  P := Pointer(Frame.Pixels);
  for Y := 0 to FH - 1 do
    for X := 0 to FW - 1 do
    begin
      P[0] := Byte((X + FSeq) and 255);
      P[1] := Byte(Y and 255);
      P[2] := Byte((X xor Y) and 255);
      Inc(P, 3);
    end;
  Result := lsOk;
end;

function TLdSynthetic.Backend: string;
begin
  if FDual then
    Result := 'synthetic-dual'
  else
    Result := 'synthetic';
end;

function TLdSynthetic.DescribeLayout(const Info: TLdFrameInfo;
  out Layout: TLdDisplayLayout): TLdStatus;
var
  I: Integer;
begin
  Layout := SurfaceLayout(Info.Width, Info.Height);
  if FClosed then
    Exit(lsClosed);
  if (Info.Width <> FW) or (Info.Height <> FH) then
    Exit(lsInvalid);
  if FDual then
  begin
    Layout.Bounds.X := -(FW div 2);
    SetLength(Layout.Items, 2);
    for I := 0 to 1 do
    begin
      Layout.Items[I].Id := I + 1;
      Layout.Items[I].Name := 'Synthetic display ' + IntToStr(I + 1);
      Layout.Items[I].Bounds.X := Layout.Bounds.X + I * (FW div 2);
      Layout.Items[I].Bounds.W := FW div 2;
      Layout.Items[I].Bounds.H := FH;
      Layout.Items[I].PixelWidth := FW div 2;
      Layout.Items[I].PixelHeight := FH;
    end;
  end;
  Result := lsOk;
end;

function TLdSynthetic.Capabilities: TLdCapabilities;
begin
  Result := [capCapture, capMultiInstance];
end;

procedure TLdSynthetic.Close;
begin
  FClosed := True;
end;

function CreateSyntheticCapture(W, H: Integer): ILdCapture;
begin
  Result := TLdSynthetic.Create(W, H);
end;

function SyntheticFactory(const Options: TLdCaptureOptions): ILdCapture;
begin
  Result := CreateSyntheticCapture(640, 360);
end;

function SyntheticDualFactory(const Options: TLdCaptureOptions): ILdCapture;
begin
  if Options.Monitor <> 0 then
    raise ELazDesk.Create('Synthetic dual source uses monitor=0');
  Result := TLdSynthetic.Create(1280, 360, True);
end;

initialization
  RegisterCapture('synthetic', @SyntheticFactory);
  RegisterCapture('synthetic-dual', @SyntheticDualFactory);
end.

unit lazdesk.capture.selection;

{$mode objfpc}{$H+}{$B-}

interface

uses
  SysUtils,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.desktop,
  lazdesk.capture.feed,
  lazdesk.processing,
  lazdesk.pipeline,
  lazdesk.cursor,
  lazdesk.input,
  lazdesk.scheduler;

type
  /// Select the complete authorized surface, one display or a pixel region.
  TLdSelectionKind = (skEntireDesktop, skDisplay, skRegion);

  /// Selection geometry and maximum output dimensions; zero limits mean no resizing limit.
  TLdShareOptions = record
    Kind: TLdSelectionKind;
    DisplayID: QWord;
    Region: TLdRect;  // pixel coordinates relative to the complete source
    MaxWidth, MaxHeight: Integer;  // zero = no limit; never upscale
  end;

  /// Resolved source rectangle, output dimensions and source/selection revisions.
  TLdSelectionGeometry = record
    Area: TLdRect;
    SourceWidth, SourceHeight, TargetWidth, TargetHeight: Integer;
    DesktopRevision, ShareRevision: QWord;
  end;

  /// Optional interface exposing the current resolved selection geometry.
  ILdSelectionGeometry = interface
    ['{910F36B5-59A7-4F86-9CC9-BC9438C22707}']
    /// Return valid resolved geometry for the current authorized sample.
    function Geometry(out Value: TLdSelectionGeometry): TLdStatus;
  end;

  /// Optional demand controls for an independently scheduled capture reader.
  ILdPreviewControl = interface
    ['{C7849273-5CA0-4A56-A429-690D5523C8B4}']
    /// Enable or suspend this preview's frame demand.
    procedure SetEnabled(Value: Boolean);
    /// Report whether the preview's demand is active.
    function Enabled: Boolean;
    /// Set the preview's maximum frame cadence.
    procedure SetMaxFPS(Value: Integer);
    /// Return the preview's configured maximum cadence.
    function MaxFPS: Integer;
  end;

  /// A prepared selection is single-use, bound to its owner and revision.
  // Commit is owner-thread only, without further native queries. The capture
  // still validates authorization and geometry before emitting any sample.
  ILdPreparedSelection = interface
    ['{D83142F5-1475-4A3C-A40A-55512BB29641}']
    /// Apply the prepared selection transaction.
    function Commit: TLdStatus;
  end;

  /// Optional interface for validating a selection before committing it.
  ILdSelectionPreparation = interface
    ['{D83142F5-1475-4A3C-A40A-55512BB29642}']
    /// Validate and prepare a selection change without applying it immediately.
    function PrepareOptions(const Value: TLdShareOptions;
      out Prepared: ILdPreparedSelection): TLdStatus;
  end;

  /// Owner-thread interface for querying and changing a capture selection.
  ILdCaptureSelection = interface
    ['{910F36B5-59A7-4F86-9CC9-BC9438C22705}']
    /// Return the currently applied selection options.
    function Options: TLdShareOptions;
    /// Check the requested selection against current authorized source geometry.
    function ValidateOptions(const Value: TLdShareOptions): TLdStatus;
    /// Apply a validated selection and invalidate its previous frame reference.
    function ApplyOptions(const Value: TLdShareOptions): TLdStatus;
  end;

/// A stable capture adapter. It never acquires the native desktop.
// Input/cursor adapters are explicit opt-ins. Keyboard/clipboard permissions
// are NOT isolated to the selected display or region.
function ValidShareOptions(const Value: TLdShareOptions): Boolean;
/// Compare the selection and output-size parameters for equality.
function SameShareOptions(const A, B: TLdShareOptions): Boolean;
/// Zero means the full approved desktop, including pixel-coordinate regions.
function SelectionDisplayID(const Value: TLdShareOptions): QWord;
/// Create an independently selected reader over the shared capture feed.
function CreateSelectedCapture(const Feed: ILdCaptureFeed;
  const Options: TLdShareOptions; const Demand: ILdCaptureDemand = nil): ILdCapture;
/// Create a sample processor that applies the supplied selection.
function CreateSelectionProcessor(const Options: TLdShareOptions): ILdSampleProcessor;
/// Map normalized pointer input to the selected source; other input remains native-context scoped.
function CreateSelectedInput(const Selection: ILdCapture;
  const Native: ILdInputInjector): ILdInputInjector;
/// Map a native cursor into the selected pixel surface.
function CreateSelectedCursor(const Selection: ILdCapture;
  const Native: ILdCursorProvider): ILdCursorProvider;
/// Project a normalized point in the selection into source coordinates.
function MapSelectedPoint(const Value: TLdSelectionGeometry; X, Y: Word;
  out NX, NY: Word): Boolean;
/// Transform cursor position and shape into the selected surface geometry.
function MapSelectedCursor(const Value: TLdSelectionGeometry; const Source: TLdCursor;
  out Dest: TLdCursor): TLdStatus;
/// Resolve selection geometry and return transformed pixels and metadata.
function SelectSample(const Source: TLdCaptureSample; const Options: TLdShareOptions;
  out Dest: TLdCaptureSample): TLdStatus;

implementation

uses
  lazdesk.serialization;

type
  TLdSelectionProcessor = class(TInterfacedObject, ILdSampleProcessor)
  private FOptions: TLdShareOptions;
  public
    constructor Create(const Options: TLdShareOptions);
    function ProcessSample(const Source: TLdCaptureSample; out Dest: TLdCaptureSample): TLdStatus;
  end;
  TLdCaptureSelection = class(TInterfacedObject, ILdCapture, ILdCaptureSample,
    ILdCaptureSelection, ILdSelectionGeometry, ILdCaptureLayout, ILdDesktopGuard, ILdDesktopRevision, ILdShareRevision,
    ILdDesktopGuardDiagnostics, ILdPreviewControl, ILdSelectionPreparation, ILdDesktopAccessDetails)
  private
    FDemand: ILdCaptureDemand;
    FDisplayDemand: ILdDisplayDemand;
    FFeed: ILdCaptureFeed;
    FOptions: TLdShareOptions;
    FLast: TLdCaptureSample;
    FGeometry: TLdSelectionGeometry;
    FSourceLayout: RawByteString;
    FSeen, FEpoch, FNativeEpoch, FSourceShareEpoch, FSeq: QWord;
    FClosed: Boolean;
    procedure Changed;
    function CommitOptions(const Value: TLdShareOptions; ExpectedEpoch, ExpectedNative: QWord): TLdStatus;
  public
    constructor Create(const Feed: ILdCaptureFeed; const Options: TLdShareOptions;
      const Demand: ILdCaptureDemand);
    procedure SetEnabled(Value: Boolean);
    function Enabled: Boolean;
    procedure SetMaxFPS(Value: Integer);
    function MaxFPS: Integer;
    function Geometry(out Value: TLdSelectionGeometry): TLdStatus;
    function Options: TLdShareOptions;
    function ValidateOptions(const Value: TLdShareOptions): TLdStatus;
    function PrepareOptions(const Value: TLdShareOptions;
      out Prepared: ILdPreparedSelection): TLdStatus;
    function ApplyOptions(const Value: TLdShareOptions): TLdStatus;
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

  TLdPreparedSelection = class(TInterfacedObject, ILdPreparedSelection)
  private
    FOwner: TLdCaptureSelection;
    FKeepAlive: ILdCaptureSelection;
    FOptions: TLdShareOptions;
    FEpoch, FNativeEpoch: QWord;
  public
    constructor Create(Owner: TLdCaptureSelection; const Value: TLdShareOptions);
    function Commit: TLdStatus;
  end;

  TLdSelectedInput = class(TInterfacedObject, ILdInputInjector,
    ILdInputRecovery, ILdInputShortcutGate)
  private
    FSelection: ILdSelectionGeometry;
    FNative: ILdInputInjector;
  public
    constructor Create(const Selection: ILdCapture; const Native: ILdInputInjector);
    function Inject(const E: TLdInputEvent): TLdStatus;
    procedure ReleaseAll;
    function RetryRelease: TLdStatus;
    function ShortcutReady: TLdStatus;
  end;

  TLdSelectedCursor = class(TInterfacedObject, ILdCursorProvider)
  private
    FSelection: ILdSelectionGeometry;
    FNative: ILdCursorProvider;
    FSourceShape, FMappedShape: TLdCursor;
    FShapeGeometry: TLdSelectionGeometry;
  public
    constructor Create(const Selection: ILdCapture; const Native: ILdCursorProvider);
    function ReadCursor(out Cursor: TLdCursor): TLdStatus;
  end;

function ValidShareOptions(const Value: TLdShareOptions): Boolean;
begin
  Result := (Value.MaxWidth >= 0) and (Value.MaxWidth <= LDMaxSide) and
    (Value.MaxHeight >= 0) and (Value.MaxHeight <= LDMaxSide);
  if not Result then
    Exit;
  case Value.Kind of
    skEntireDesktop: ;
    skDisplay: ;  // the layout, not the numeric ID, defines validity
    skRegion: Result := ValidRect(Value.Region, LDMaxSide, LDMaxSide);
  else
    Result := False;
  end;
end;

function SameShareOptions(const A, B: TLdShareOptions): Boolean;
begin
  Result := (A.Kind = B.Kind) and (A.MaxWidth = B.MaxWidth) and
    (A.MaxHeight = B.MaxHeight);
  if not Result then
    Exit;
  case A.Kind of
    skDisplay: Result := A.DisplayID = B.DisplayID;
    skRegion: Result := (A.Region.X = B.Region.X) and (A.Region.Y = B.Region.Y) and
      (A.Region.W = B.Region.W) and (A.Region.H = B.Region.H);
  end;
end;

function ResolveGeometry(const Source: TLdCaptureSample; const Options: TLdShareOptions;
  out Value: TLdSelectionGeometry; out L: TLdDisplayLayout): TLdStatus;
var
  A, B: TLdRect;
  I, W, H: Integer;
  Scale: Double;
begin
  Value := Default(TLdSelectionGeometry);
  L := Default(TLdDisplayLayout);
  if not ValidCaptureSample(Source) or not ValidShareOptions(Options) then
    Exit(lsInvalid);
  L := Source.Layout;
  L.Items := Copy(Source.Layout.Items);
  A := Default(TLdRect);
  A.W := L.Width;
  A.H := L.Height;
  case Options.Kind of
    skEntireDesktop: ;
    skDisplay:
      begin
        I := 0;
        while (I < Length(L.Items)) and (L.Items[I].Id <> Options.DisplayID) do
          Inc(I);
        if I >= Length(L.Items) then
          Exit(lsAgain);  // never fall back to entire desktop
        if not DisplayArea(L, I, A) then
          Exit(lsInvalid);
        L.Bounds := L.Items[I].Bounds;
        L.Items[0] := L.Items[I];
        SetLength(L.Items, 1);
      end;
    skRegion:
      begin
        A := Options.Region;
        if not ValidRect(A, L.Width, L.Height) then
          Exit(lsInvalid);
        // Region is opaque: retain its desktop-logical origin and extent.
        B.X := L.Bounds.X + Int64(A.X) * L.Bounds.W div L.Width;
        B.Y := L.Bounds.Y + Int64(A.Y) * L.Bounds.H div L.Height;
        B.W := L.Bounds.X + Int64(A.X + A.W) * L.Bounds.W div L.Width - B.X;
        B.H := L.Bounds.Y + Int64(A.Y + A.H) * L.Bounds.H div L.Height - B.Y;
        L.Bounds := B;
        L.Items := nil;
      end;
  else
    Exit(lsInvalid);
  end;
  Scale := 1;
  if (Options.MaxWidth > 0) and (A.W > Options.MaxWidth) then
    Scale := Options.MaxWidth / A.W;
  if (Options.MaxHeight > 0) and (A.H * Scale > Options.MaxHeight) then
    Scale := Options.MaxHeight / A.H;
  W := Trunc(A.W * Scale);
  if W < 1 then
    W := 1;
  H := Trunc(A.H * Scale);
  if H < 1 then
    H := 1;
  L.Width := W;
  L.Height := H;
  if not ValidDisplayLayout(L) then
    Exit(lsInvalid);
  Value.Area := A;
  Value.SourceWidth := Source.Frame.Info.Width;
  Value.SourceHeight := Source.Frame.Info.Height;
  Value.TargetWidth := W;
  Value.TargetHeight := H;
  Value.DesktopRevision := Source.DesktopRevision;
  Value.ShareRevision := Source.ShareRevision;
  Result := lsOk;
end;

// Nearest-neighbour output pixels sample floor(x * area.w / target.w).
// Ceil bounds conservatively preserve all changed source pixels.
function ProjectDamage(const Source: TLdCaptureSample; const G: TLdSelectionGeometry): TLdFrameDamage;
var
  I, N: Integer;
  R, T: TLdRect;
begin
  Result := Default(TLdFrameDamage);
  if not ValidDamage(Source.Damage, Source.Frame.Info) or
    not (Source.Damage.Kind in [dkRegions, dkUnchanged]) then
      Exit;
  Result.Kind := dkUnchanged;
  Result.BaseSequence := Source.Damage.BaseSequence;
  SetLength(Result.Areas, Length(Source.Damage.Areas));
  N := 0;
  for I := 0 to High(Source.Damage.Areas) do
    if IntersectArea(Source.Damage.Areas[I], G.Area, R) then
    begin
      T.X := (Int64(R.X - G.Area.X) * G.TargetWidth + G.Area.W - 1) div G.Area.W;
      T.Y := (Int64(R.Y - G.Area.Y) * G.TargetHeight + G.Area.H - 1) div G.Area.H;
      T.W := (Int64(R.X - G.Area.X + R.W) * G.TargetWidth + G.Area.W - 1) div G.Area.W - T.X;
      T.H := (Int64(R.Y - G.Area.Y + R.H) * G.TargetHeight + G.Area.H - 1) div G.Area.H - T.Y;
      if (T.W > 0) and (T.H > 0) then
      begin
        Result.Areas[N] := T;
        Inc(N);
      end;
    end;
  SetLength(Result.Areas, N);
  if N <> 0 then
    Result.Kind := dkRegions;
end;

function SelectResolvedSample(const Source: TLdCaptureSample; const G: TLdSelectionGeometry;
  const L: TLdDisplayLayout; out Dest: TLdCaptureSample): TLdStatus;
var
  F: TLdFrame;
begin
  Dest := Default(TLdCaptureSample);
  Result := TransformFrame(Source.Frame, G.Area, G.TargetWidth, G.TargetHeight,
    Source.Frame.Info.Format, F);
  if Result <> lsOk then
    Exit;
  Dest := Source;
  Dest.Frame := F;
  Dest.Layout := L;
  Dest.Damage := ProjectDamage(Source, G);
end;

function SelectSample(const Source: TLdCaptureSample; const Options: TLdShareOptions;
  out Dest: TLdCaptureSample): TLdStatus;
var
  G: TLdSelectionGeometry;
  L: TLdDisplayLayout;
begin
  Dest := Default(TLdCaptureSample);
  Result := ResolveGeometry(Source, Options, G, L);
  if Result = lsOk then
    Result := SelectResolvedSample(Source, G, L, Dest);
end;

function MapSelectedPoint(const Value: TLdSelectionGeometry; X, Y: Word;
  out NX, NY: Word): Boolean;
var
  PX, PY: Integer;
begin
  NX := 0;
  NY := 0;
  if (Value.TargetWidth < 1) or (Value.TargetHeight < 1) then
    Exit(False);
  PX := (Int64(X) * (Value.TargetWidth - 1) + 32767) div 65535;
  PY := (Int64(Y) * (Value.TargetHeight - 1) + 32767) div 65535;
  Result := MapViewportPoint(Value.Area, Value.SourceWidth, Value.SourceHeight,
    PX, PY, Value.TargetWidth, Value.TargetHeight, NX, NY);
end;

function MapCursorShape(const Value: TLdSelectionGeometry; const Source: TLdCursor;
  const Cached: TLdCursor; UseCache: Boolean; out Dest: TLdCursor): TLdStatus;
var
  X, Y, W, H: Integer;
  F, T: TLdFrame;
  R: TLdRect;
begin
  Dest := Default(TLdCursor);
  if not ValidCursor(Source) or not ValidRect(Value.Area, Value.SourceWidth, Value.SourceHeight) or
    (Value.TargetWidth < 1) or (Value.TargetWidth > Value.Area.W) or
    (Value.TargetHeight < 1) or (Value.TargetHeight > Value.Area.H) then
      Exit(lsInvalid);
  if not Source.Visible then
  begin
    Dest := Source;
    Exit(lsOk);
  end;
  X := (Int64(Source.X) * (Value.SourceWidth - 1) + 32767) div 65535 - Value.Area.X;
  Y := (Int64(Source.Y) * (Value.SourceHeight - 1) + 32767) div 65535 - Value.Area.Y;
  if (X < 0) or (X >= Value.Area.W) or (Y < 0) or (Y >= Value.Area.H) then
  begin
    Dest.VisibilityKnown := True;
    Exit(lsOk);  // cursor hotspot outside the shared region: no shape disclosed
  end;
  Dest := Source;
  Dest.X := 0;
  Dest.Y := 0;
  if Value.Area.W > 1 then
    Dest.X := Int64(X) * 65535 div (Value.Area.W - 1);
  if Value.Area.H > 1 then
    Dest.Y := Int64(Y) * 65535 div (Value.Area.H - 1);
  W := Integer(Source.Width) * Value.TargetWidth div Value.Area.W;
  H := Integer(Source.Height) * Value.TargetHeight div Value.Area.H;
  if W < 1 then
    W := 1;
  if H < 1 then
    H := 1;
  if (W <> Source.Width) or (H <> Source.Height) then
  begin
    if UseCache and (Cached.Width = W) and (Cached.Height = H) then
      T.Pixels := Cached.PremultipliedBGRA
    else
    begin
      F := Default(TLdFrame);
      F.Info.Width := Source.Width;
      F.Info.Height := Source.Height;
      F.Info.Format := pfBGRA32;
      F.Info.Stride := Source.Width * 4;
      F.Info.Sequence := 1;
      F.Pixels := Source.PremultipliedBGRA;
      R.X := 0;
      R.Y := 0;
      R.W := Source.Width;
      R.H := Source.Height;
      Result := TransformFrame(F, R, W, H, pfBGRA32, T);
      if Result <> lsOk then
      begin
        Dest := Default(TLdCursor);
        Exit;
      end;
    end;
    Dest.Width := W;
    Dest.Height := H;
    Dest.HotX := Integer(Source.HotX) * W div Source.Width;
    Dest.HotY := Integer(Source.HotY) * H div Source.Height;
    Dest.PremultipliedBGRA := T.Pixels;
  end;
  Result := lsOk;
end;

function MapSelectedCursor(const Value: TLdSelectionGeometry; const Source: TLdCursor;
  out Dest: TLdCursor): TLdStatus;
begin
  Result := MapCursorShape(Value, Source, Default(TLdCursor), False, Dest);
end;

constructor TLdSelectedInput.Create(const Selection: ILdCapture; const Native: ILdInputInjector);
begin
  inherited Create;
  if (Native = nil) or not Supports(Selection, ILdSelectionGeometry, FSelection) then
    raise ELazDesk.Create('Missing selection geometry or native injector');
  FNative := Native;
end;

function TLdSelectedInput.Inject(const E: TLdInputEvent): TLdStatus;
var
  G: TLdSelectionGeometry;
  M: TLdInputEvent;
begin
  if not ValidInput(E) then
    Exit(lsInvalid);
  Result := FSelection.Geometry(G);
  if Result <> lsOk then
    Exit;
  M := E;
  if E.Kind in [ikMove, ikButton, ikWheel] then
    if not MapSelectedPoint(G, E.X, E.Y, M.X, M.Y) then
      Exit(lsInvalid);
  Result := FNative.Inject(M);
end;

procedure TLdSelectedInput.ReleaseAll;
begin
  FNative.ReleaseAll;
end;

function TLdSelectedInput.RetryRelease: TLdStatus;
var
  R: ILdInputRecovery;
begin
  if Supports(FNative, ILdInputRecovery, R) then
    Result := R.RetryRelease
  else
    Result := lsOk;
end;

function TLdSelectedInput.ShortcutReady: TLdStatus;
var
  S: ILdInputShortcutGate;
  G: TLdSelectionGeometry;
begin
  Result := FSelection.Geometry(G);
  if (Result = lsOk) and Supports(FNative, ILdInputShortcutGate, S) then
    Result := S.ShortcutReady;
end;

constructor TLdSelectedCursor.Create(const Selection: ILdCapture; const Native: ILdCursorProvider);
begin
  inherited Create;
  if (Native = nil) or not Supports(Selection, ILdSelectionGeometry, FSelection) then
    raise ELazDesk.Create('Missing selection geometry or native cursor');
  FNative := Native;
end;

function TLdSelectedCursor.ReadCursor(out Cursor: TLdCursor): TLdStatus;
var
  G, After: TLdSelectionGeometry;
  C: TLdCursor;
  Cached: Boolean;
begin
  Cursor := Default(TLdCursor);
  Result := FSelection.Geometry(G);
  if Result <> lsOk then
    Exit;
  Result := FNative.ReadCursor(C);
  if Result <> lsOk then
    Exit;
  Result := FSelection.Geometry(After);
  if Result <> lsOk then
    Exit;
  if (G.DesktopRevision <> After.DesktopRevision) or
    (G.ShareRevision <> After.ShareRevision) then
      Exit(lsAgain);
  Cached := C.Visible and FMappedShape.Visible and
    (After.DesktopRevision = FShapeGeometry.DesktopRevision) and
    (After.ShareRevision = FShapeGeometry.ShareRevision) and
    (After.Area.W = FShapeGeometry.Area.W) and (After.Area.H = FShapeGeometry.Area.H) and
    (After.TargetWidth = FShapeGeometry.TargetWidth) and (After.TargetHeight = FShapeGeometry.TargetHeight) and
    (C.Width = FSourceShape.Width) and (C.Height = FSourceShape.Height) and
    (C.HotX = FSourceShape.HotX) and (C.HotY = FSourceShape.HotY) and
    (C.ShapeRevision = FSourceShape.ShapeRevision) and
    (C.PremultipliedBGRA = FSourceShape.PremultipliedBGRA);
  Result := MapCursorShape(After, C, FMappedShape, Cached, Cursor);
  if (Result = lsOk) and Cursor.Visible then
  begin
    FSourceShape := C;
    FMappedShape := Cursor;
    FShapeGeometry := After;
  end
  else
  begin
    FSourceShape := Default(TLdCursor);
    FMappedShape := Default(TLdCursor);
  end;
end;

function CreateSelectedInput(const Selection: ILdCapture; const Native: ILdInputInjector): ILdInputInjector;
begin
  Result := TLdSelectedInput.Create(Selection, Native);
end;

function CreateSelectedCursor(const Selection: ILdCapture; const Native: ILdCursorProvider): ILdCursorProvider;
begin
  Result := TLdSelectedCursor.Create(Selection, Native);
end;

constructor TLdSelectionProcessor.Create(const Options: TLdShareOptions);
begin
  inherited Create;
  FOptions := Options;
end;

function TLdSelectionProcessor.ProcessSample(const Source: TLdCaptureSample;
  out Dest: TLdCaptureSample): TLdStatus;
begin
  Result := SelectSample(Source, FOptions, Dest);
end;

function CreateSelectionProcessor(const Options: TLdShareOptions): ILdSampleProcessor;
begin
  Result := TLdSelectionProcessor.Create(Options);
end;

function SelectionDisplayID(const Value: TLdShareOptions): QWord;
begin
  Result := 0;
  if Value.Kind = skDisplay then
    Result := Value.DisplayID;
end;

constructor TLdCaptureSelection.Create(const Feed: ILdCaptureFeed; const Options: TLdShareOptions;
  const Demand: ILdCaptureDemand);
begin
  inherited Create;
  if Feed = nil then
    raise ELazDesk.Create('Missing capture feed');
  FFeed := Feed;
  FDemand := Demand;
  Supports(Demand, ILdDisplayDemand, FDisplayDemand);
  if FDisplayDemand <> nil then
    FDisplayDemand.SetDisplayID(SelectionDisplayID(Options));
  FOptions := Options;
  FNativeEpoch := Feed.Revision;
  FSourceShareEpoch := Feed.ShareRevision;
  FEpoch := 1;
end;

procedure TLdCaptureSelection.Changed;
begin
  if FEpoch = High(QWord) then
    raise ELazDesk.Create('Selection revision exhausted');
  Inc(FEpoch);
  FSeen := 0;
  FLast := Default(TLdCaptureSample);
  FSourceLayout := '';
end;

function TLdCaptureSelection.CheckAccess: TLdStatus;
var
  R, SR: QWord;
begin
  if FClosed then
    Exit(lsClosed);
  Result := FFeed.CheckAccess;
  if Result <> lsOk then
  begin
    FLast := Default(TLdCaptureSample);
    Exit;
  end;
  R := FFeed.Revision;
  SR := FFeed.ShareRevision;
  if R <> FNativeEpoch then
  begin
    FNativeEpoch := R;
    FSeen := 0;
    FLast := Default(TLdCaptureSample);
  end;
  if SR <> FSourceShareEpoch then
  begin
    FSourceShareEpoch := SR;
    Changed;
  end;
end;

function TLdCaptureSelection.Revision: QWord;
begin
  Result := FNativeEpoch;
end;

function TLdCaptureSelection.ShareRevision: QWord;
begin
  Result := FEpoch;
end;

function TLdCaptureSelection.Options: TLdShareOptions;
begin
  Result := FOptions;
end;

function TLdCaptureSelection.ValidateOptions(const Value: TLdShareOptions): TLdStatus;
var
  S: TLdCaptureSample;
  G: TLdSelectionGeometry;
  L: TLdDisplayLayout;
  R, SR: QWord;
begin
  if not ValidShareOptions(Value) then
    Exit(lsInvalid);
  Result := CheckAccess;
  if Result <> lsOk then
    Exit;
  R := FNativeEpoch;
  SR := FEpoch;
  Result := FFeed.Snapshot(S);
  if Result <> lsOk then
    Exit;
  if FDisplayDemand <> nil then
  begin
    Result := FDisplayDemand.ValidateLayout(SelectionDisplayID(Value), S.Layout);
    if Result <> lsOk then
      Exit;
  end;
  Result := ResolveGeometry(S, Value, G, L);
  if Result <> lsOk then
    Exit;
  Result := CheckAccess;
  if Result <> lsOk then
    Exit;
  if (R <> FNativeEpoch) or (SR <> FEpoch) then
    Exit(lsAgain);
end;

constructor TLdPreparedSelection.Create(Owner: TLdCaptureSelection;
  const Value: TLdShareOptions);
begin
  inherited Create;
  FOwner := Owner;
  FKeepAlive := Owner as ILdCaptureSelection;
  FOptions := Value;
  FEpoch := Owner.FEpoch;
  FNativeEpoch := Owner.FNativeEpoch;
end;

function TLdPreparedSelection.Commit: TLdStatus;
begin
  if FOwner = nil then
    Exit(lsClosed);
  try
    Result := FOwner.CommitOptions(FOptions, FEpoch, FNativeEpoch);
  finally
    FOwner := nil;
    FKeepAlive := nil;
  end;
end;

function TLdCaptureSelection.PrepareOptions(const Value: TLdShareOptions;
  out Prepared: ILdPreparedSelection): TLdStatus;
begin
  Prepared := nil;
  Result := ValidateOptions(Value);
  if Result <> lsOk then
    Exit;
  if (FEpoch = High(QWord)) and not SameShareOptions(FOptions, Value) then
    Exit(lsFull);
  Prepared := TLdPreparedSelection.Create(Self, Value);
end;

function TLdCaptureSelection.CommitOptions(const Value: TLdShareOptions;
  ExpectedEpoch, ExpectedNative: QWord): TLdStatus;
begin
  if FClosed then
    Exit(lsClosed);
  if (FEpoch <> ExpectedEpoch) or (FNativeEpoch <> ExpectedNative) then
    Exit(lsAgain);
  if SameShareOptions(FOptions, Value) then
    Exit(lsOk);
  if FEpoch = High(QWord) then
    Exit(lsFull);
  Changed;
  FOptions := Value;
  if FDisplayDemand <> nil then
    FDisplayDemand.SetDisplayID(SelectionDisplayID(Value));
  if (FDemand <> nil) and FDemand.Enabled then
  begin
    FDemand.SetEnabled(False);
    FDemand.SetEnabled(True);
  end;
  Result := lsOk;
end;

function TLdCaptureSelection.ApplyOptions(const Value: TLdShareOptions): TLdStatus;
var
  Prepared: ILdPreparedSelection;
begin
  Result := PrepareOptions(Value, Prepared);
  if Result = lsOk then
    Result := Prepared.Commit;
end;

function TLdCaptureSelection.NextSample(out Sample: TLdCaptureSample): TLdStatus;
var
  S, T: TLdCaptureSample;
  Epoch, NativeEpoch: QWord;
  G: TLdSelectionGeometry;
  L: TLdDisplayLayout;
  Cache: ILdDerivedFrameCache;
begin
  Sample := Default(TLdCaptureSample);
  Result := CheckAccess;
  if Result <> lsOk then
    Exit;
  if (FDemand <> nil) and not FDemand.Due(GetTickCount64) then
    Exit(lsAgain);
  Epoch := FEpoch;
  NativeEpoch := FNativeEpoch;
  Result := FFeed.Snapshot(S);
  if Result <> lsOk then
    Exit;
  if S.SourceGeneration = FSeen then
    Exit(lsAgain);
  if FDisplayDemand <> nil then
  begin
    Result := FDisplayDemand.ValidateLayout(SelectionDisplayID(FOptions), S.Layout);
    if Result <> lsOk then
      Exit;
  end;
  Result := ResolveGeometry(S, FOptions, G, L);
  if Result <> lsOk then
    Exit;
  if Supports(FFeed, ILdDerivedFrameCache, Cache) then
  begin
    T := S;
    Result := Cache.Transform(S, G.Area, G.TargetWidth, G.TargetHeight, S.Frame.Info.Format, T.Frame);
    T.Layout := L;
    T.Damage := ProjectDamage(S, G);
  end
  else
    Result := SelectResolvedSample(S, G, L, T);
  if Result <> lsOk then
    Exit;
  Result := CheckAccess;
  if Result <> lsOk then
    Exit;
  if (FEpoch <> Epoch) or (FNativeEpoch <> NativeEpoch) then
    Exit(lsAgain);
  if FSeq = High(QWord) then
    Exit(lsFailed);
  // A skipped generation or changed selection invalidates the relative hint.
  if (FSeen = 0) or (T.Damage.BaseSequence <> FSeen) or
    (FSourceLayout <> PackDisplayLayout(S.Layout)) then
    T.Damage := Default(TLdFrameDamage)
  else
    T.Damage.BaseSequence := FSeq;
  Inc(FSeq);
  FSeen := S.SourceGeneration;
  T.Frame.Info.Sequence := FSeq;
  T.DesktopRevision := FNativeEpoch;
  T.ShareRevision := FEpoch;
  G.ShareRevision := FEpoch;
  FGeometry := G;
  FSourceLayout := PackDisplayLayout(S.Layout);
  FLast := T;
  FLast.Frame.Pixels := '';  // layout metadata only
  FLast.Layout.Items := Copy(T.Layout.Items);
  Sample := T;
  if FDemand <> nil then
    FDemand.Delivered(GetTickCount64);
end;

function TLdCaptureSelection.Next(out Frame: TLdFrame): TLdStatus;
var
  S: TLdCaptureSample;
begin
  Result := NextSample(S);
  Frame := S.Frame;
end;

function TLdCaptureSelection.Geometry(out Value: TLdSelectionGeometry): TLdStatus;
var
  S: TLdCaptureSample;
begin
  Value := Default(TLdSelectionGeometry);
  Result := CheckAccess;
  if Result <> lsOk then
    Exit;
  if FLast.Frame.Info.Sequence = 0 then
    Exit(lsAgain);
  Result := FFeed.Snapshot(S);
  if Result <> lsOk then
    Exit;
  // Refuse stale geometry even if a legacy source forgot to bump its epoch.
  if (S.DesktopRevision <> FGeometry.DesktopRevision) or
    (PackDisplayLayout(S.Layout) <> FSourceLayout) then
      Exit(lsAgain);
  Value := FGeometry;
end;

function TLdCaptureSelection.DescribeLayout(const Info: TLdFrameInfo; out Layout: TLdDisplayLayout): TLdStatus;
begin
  Layout := Default(TLdDisplayLayout);
  Result := CheckAccess;
  if Result <> lsOk then
    Exit;
  if (Info.Sequence = 0) or (Info.Sequence <> FLast.Frame.Info.Sequence) or
    (Info.Width <> FLast.Frame.Info.Width) or (Info.Height <> FLast.Frame.Info.Height) or
    (Info.Stride <> FLast.Frame.Info.Stride) or (Info.Format <> FLast.Frame.Info.Format) then
      Exit(lsAgain);
  Layout := FLast.Layout;
  Layout.Items := Copy(Layout.Items);
end;

function TLdCaptureSelection.GuardDiagnostic: string;
var
  D: ILdDesktopGuardDiagnostics;
begin
  Result := '';
  if Supports(FFeed, ILdDesktopGuardDiagnostics, D) then
    Result := D.GuardDiagnostic;
end;

function TLdCaptureSelection.AccessDetails: TLdDesktopAccessInfo;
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

function TLdCaptureSelection.Backend: string;
begin
  Result := 'selection';
end;

function TLdCaptureSelection.Capabilities: TLdCapabilities;
begin
  Result := [capCapture, capMonitorSelection];
end;

procedure TLdCaptureSelection.Close;
begin
  FClosed := True;
  FLast := Default(TLdCaptureSample);
  FDisplayDemand := nil;
  FDemand := nil;
  FFeed := nil;
end;

procedure TLdCaptureSelection.SetEnabled(Value: Boolean);
begin
  if FDemand = nil then
    raise ELazDesk.Create('Not a scheduled preview');
  if FDemand.Enabled <> Value then
  begin
    FDemand.SetEnabled(Value);
    FSeen := 0;
    FLast := Default(TLdCaptureSample);
  end;
end;

function TLdCaptureSelection.Enabled: Boolean;
begin
  Result := not FClosed and ((FDemand = nil) or FDemand.Enabled);
end;

procedure TLdCaptureSelection.SetMaxFPS(Value: Integer);
begin
  if FDemand = nil then
    raise ELazDesk.Create('Not a scheduled preview');
  FDemand.SetMaxFPS(Value);
end;

function TLdCaptureSelection.MaxFPS: Integer;
begin
  Result := 0;
  if FDemand <> nil then
    Result := FDemand.MaxFPS;
end;

function CreateSelectedCapture(const Feed: ILdCaptureFeed; const Options: TLdShareOptions;
  const Demand: ILdCaptureDemand): ILdCapture;
begin
  Result := TLdCaptureSelection.Create(Feed, Options, Demand);
end;

end.

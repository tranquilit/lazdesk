unit lazdesk.platform.backend;

{$mode objfpc}
{$H+}
{$B-}

// Internal contracts between the portable native context and one operating
// system adapter. Adding a backend means adding one class in a kvm_backend_*
// unit; access control, revisions, damage and layouts stay common.

interface

uses
  lazdesk.core,
  lazdesk.capture,
  lazdesk.cursor,
  lazdesk.desktop,
  lazdesk.input,
  kvm_frame,
  kvm_geometry,
  kvm_monitors,
  kvm_wire;

type
  /// What a backend may know: image source and quality, never access policy.
  TLdBackendConfig = record
    FPS: Integer;
    /// The host did not select one physical monitor.
    WholeDesktop: Boolean;
    Region: TLdRect;
    FastScaling: Boolean;
    CursorMode: TLdNativeCursorMode;
    SeparateCursor: Boolean;
    AllowInput, NeedCapture: Boolean;
    PortalMultiple: Boolean;
    /// Interrupts a local consent dialog that is still open.
    Cancel: ILdDesktopRevocation;
  end;

  /// State of the producer, independent of the login session.
  TLdSourceState = record
    /// lsOk, lsSuspended (temporarily stopped) or lsDenied (permission lost).
    Status: TLdStatus;
    /// Opaque geometry identifier; zero when the source has none.
    Geometry: QWord;
    /// The display configuration may have changed since the previous call.
    TopologyHint: Boolean;
  end;

  /// One native acquisition, before access is checked again.
  TLdNativeImage = record
    Pixels: TRgbFrame;
    /// The producer knows that these are new pixels.
    NewPixels: Boolean;
    /// Producer sequence and monotonic time; zero when not reported.
    Sequence, TimeNs, Geometry: QWord;
    ProtectedMasked: Boolean;
    /// Damage is exact for this backend rather than an advisory hint.
    ExactDamage: Boolean;
    Damage: TLdFrameDamage;
    /// Advisory rectangle count; negative when not reported.
    DamageCount: Integer;
    /// The native context was reopened: previous pixels are not a reference.
    Restarted: Boolean;
    CursorSampled: Boolean;
    Cursor: TLdCursor;
  end;

  /// Operating-system decision about the login session owning the desktop.
  TLdSessionProbe = class
  public
    /// Verified tells whether an earlier poll already proved access: only then
    // may a protected or locked desktop be reported as lsSuspended.
    function Poll(Verified: Boolean; out Diagnostic: string;
      out NativeError: Cardinal): TLdStatus; virtual; abstract;
    /// Last-moment check that the native connection is still the same one.
    function StillBound(out Diagnostic: string): Boolean; virtual;
    /// False when lsOk only means that the host disabled the session check.
    function ProvesAccess: Boolean; virtual;
  end;

  /// Sends events to the desktop. Never checks access: the caller does.
  TLdNativeInjector = class
  public
    procedure Send(const E: TLdInputEvent; const Bounds: TKvmBounds); virtual; abstract;
    /// Translate a logical key into physical transitions (AltGr on Linux).
    procedure Key(Code: Word; Down: Boolean; Action: TLdKeyAction); virtual;
    procedure ResetKeys; virtual;
    /// The backend itself suspends modifiers while it types text.
    function HandlesTextModifiers: Boolean; virtual;
  end;

  /// One native image source, used by its owner thread only.
  // PollSource is the exception: the guard may call it from another thread, but
  // never concurrently with itself.
  TLdNativeBackend = class
  protected
    FConfig: TLdBackendConfig;
  public
    constructor Create(const Config: TLdBackendConfig); virtual;
    function Name: string; virtual; abstract;
    function CreateSessionProbe(DisableSessionGuard: Boolean): TLdSessionProbe; virtual; abstract;
    function CreateInjector: TLdNativeInjector; virtual; abstract;
    function ControlAvailable(out Reason: string): Boolean; virtual;
    function PollSource: TLdSourceState; virtual;
    /// The caller initializes Image with NewPixels=True and DamageCount=-1.
    function Acquire(const Monitor: TKvmMonitor; MaxW, MaxH: Integer;
      var Image: TLdNativeImage): TLdStatus; virtual; abstract;
    /// Drop native buffers and cached pixels; the source stays authorized.
    procedure Reset; virtual; abstract;
    procedure SetRate(FPS: Integer); virtual;
    /// Native buffers must be rebuilt after a protected desktop was shown.
    function ResetOnResume: Boolean; virtual;
    /// Changing the rate starts a new native stream.
    function RateRestartsSource: Boolean; virtual;
    /// Replacement usable for the same authorized desktop, or nil.
    function CreateFallback(out Reason: string): TLdNativeBackend; virtual;
    /// The source selects its own displays (Wayland portal).
    function OwnsLayout: Boolean; virtual;
    function Layout: TLdDisplayLayout; virtual;
    /// Monitor index zero covers all displays rather than the primary one.
    function HasVirtualDesktop: Boolean; virtual;
    /// A geometry change of the same displays does not end the context.
    function FollowsTopology: Boolean; virtual;
    /// The session can change during a capture: never reuse a recent decision.
    function NeedsFreshCheck: Boolean; virtual;
    function PromptsForPermission: Boolean; virtual;
    /// PollSource and the injector may run on another thread during Acquire.
    function ParallelInput: Boolean; virtual;
    function CursorEmbedded: Boolean; virtual;
    function ReadCursor(const Surface: TKvmMonitor; out Cursor: TLdCursor): TLdStatus; virtual;
    /// Per-output counters, or nil when the source is a single surface.
    function SourceStats: TLdCaptureSourceMetricsArray; virtual;
  end;

function SameMonitor(const A, B: TKvmMonitor): Boolean;
/// The part of a monitor selected by a region; an empty region keeps it whole.
function MonitorRegion(const Monitor: TKvmMonitor; const Region: TLdRect): TKvmMonitor;
/// Convert a visible native shape to the portable cursor description.
function CursorFromShape(Visible: Boolean; X, Y: Word; const Shape: TKvmCursorShape): TLdCursor;
/// Native pointer action of a move or button event: 0 move, 1 press, 2 release.
function MouseAction(const E: TLdInputEvent): Byte;

implementation

function SameMonitor(const A, B: TKvmMonitor): Boolean;
begin
  Result := (A.NativeID = B.NativeID) and (A.Bounds.X = B.Bounds.X) and
    (A.Bounds.Y = B.Bounds.Y) and (A.Bounds.W = B.Bounds.W) and (A.Bounds.H = B.Bounds.H) and
    (A.PixelW = B.PixelW) and (A.PixelH = B.PixelH);
end;

function CursorFromShape(Visible: Boolean; X, Y: Word; const Shape: TKvmCursorShape): TLdCursor;
begin
  Result := Default(TLdCursor);
  Result.VisibilityKnown := True;
  Result.PositionKnown := Visible;
  Result.Visible := Visible;
  Result.X := X;
  Result.Y := Y;
  if not Visible then
    Exit;
  Result.Width := Shape.Width;
  Result.Height := Shape.Height;
  Result.HotX := Shape.HotX;
  Result.HotY := Shape.HotY;
  Result.ShapeRevision := Shape.Revision;
  Result.PremultipliedBGRA := Shape.Pixels;
end;

function MouseAction(const E: TLdInputEvent): Byte;
begin
  if E.Kind <> ikButton then
    Result := 0
  else if E.Down then
    Result := 1
  else
    Result := 2;
end;

function TLdSessionProbe.StillBound(out Diagnostic: string): Boolean;
begin
  Diagnostic := '';
  Result := True;
end;

function TLdSessionProbe.ProvesAccess: Boolean;
begin
  Result := True;
end;

procedure TLdNativeInjector.Key(Code: Word; Down: Boolean; Action: TLdKeyAction);
begin
  Action(Code, Down);
end;

procedure TLdNativeInjector.ResetKeys;
begin
end;

function TLdNativeInjector.HandlesTextModifiers: Boolean;
begin
  Result := False;
end;

constructor TLdNativeBackend.Create(const Config: TLdBackendConfig);
begin
  inherited Create;
  FConfig := Config;
end;

function MonitorRegion(const Monitor: TKvmMonitor; const Region: TLdRect): TKvmMonitor;
begin
  Result := Monitor;
  if Region.W = 0 then
    Exit;
  Inc(Result.Bounds.X, Region.X);
  Inc(Result.Bounds.Y, Region.Y);
  Result.Bounds.W := Region.W;
  Result.Bounds.H := Region.H;
  Result.PixelW := Region.W;
  Result.PixelH := Region.H;
end;

function TLdNativeBackend.ControlAvailable(out Reason: string): Boolean;
begin
  Reason := '';
  Result := True;
end;

function TLdNativeBackend.PollSource: TLdSourceState;
begin
  Result := Default(TLdSourceState);
  Result.Status := lsOk;
end;

procedure TLdNativeBackend.SetRate(FPS: Integer);
begin
end;

function TLdNativeBackend.ResetOnResume: Boolean;
begin
  Result := False;
end;

function TLdNativeBackend.RateRestartsSource: Boolean;
begin
  Result := False;
end;

function TLdNativeBackend.CreateFallback(out Reason: string): TLdNativeBackend;
begin
  Reason := '';
  Result := nil;
end;

function TLdNativeBackend.OwnsLayout: Boolean;
begin
  Result := False;
end;

function TLdNativeBackend.Layout: TLdDisplayLayout;
begin
  Result := Default(TLdDisplayLayout);
end;

function TLdNativeBackend.HasVirtualDesktop: Boolean;
begin
  Result := True;
end;

function TLdNativeBackend.FollowsTopology: Boolean;
begin
  Result := True;
end;

function TLdNativeBackend.NeedsFreshCheck: Boolean;
begin
  Result := False;
end;

function TLdNativeBackend.PromptsForPermission: Boolean;
begin
  Result := False;
end;

function TLdNativeBackend.ParallelInput: Boolean;
begin
  Result := False;
end;

function TLdNativeBackend.CursorEmbedded: Boolean;
begin
  Result := False;
end;

function TLdNativeBackend.ReadCursor(const Surface: TKvmMonitor; out Cursor: TLdCursor): TLdStatus;
begin
  Cursor := Default(TLdCursor);
  Result := lsUnsupported;
end;

function TLdNativeBackend.SourceStats: TLdCaptureSourceMetricsArray;
begin
  Result := nil;
end;

end.

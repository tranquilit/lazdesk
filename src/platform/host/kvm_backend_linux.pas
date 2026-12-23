unit kvm_backend_linux;

{$mode objfpc}
{$H+}
{$B-}

// X11 and Wayland portal adapters of the native desktop context.

interface

uses
  lazdesk.platform.backend;

const
  NativeBackendNames: array[0..1] of string = ('x11', 'wayland');
  /// One interactive context per process, including its consent dialog.
  ExclusiveInputContext = True;
  /// The host may disable logind; connection and topology checks remain.
  SessionGuardOptional = True;

/// Open the named backend or the one of the current session for 'auto'.
// Raises ELazDesk. Fallback is always empty on Linux.
function OpenNativeBackend(const Name: string; const Config: TLdBackendConfig;
  out Fallback: string): TLdNativeBackend;

implementation

uses
  SysUtils,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.cursor,
  lazdesk.input,
  kvm_frame,
  kvm_geometry,
  kvm_monitors,
  kvm_wire,
  kvm_capture_x11,
  kvm_cursor_x11,
  kvm_inject_x11,
  kvm_x11_session,
  kvm_wayland,
  kvm_desktop_linux;

const
  // Cursor modes of the ScreenCast portal.
  PortalCursorHidden = 1;
  PortalCursorEmbedded = 2;
  PortalCursorMetadata = 4;

type
  /// Hides the synthetic Ctrl that accompanies AltGr on Windows viewers.
  TLdLinuxInjector = class(TLdNativeInjector)
  private
    FAltGr: TLdAltGrState;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Key(Code: Word; Down: Boolean; Action: TLdKeyAction); override;
    procedure ResetKeys; override;
  end;

  TLdX11Injector = class(TLdLinuxInjector)
  public
    procedure Send(const E: TLdInputEvent; const Bounds: TKvmBounds); override;
    function HandlesTextModifiers: Boolean; override;
  end;

  /// The portal owns its coordinate space: bounds are not used.
  TLdPortalInjector = class(TLdLinuxInjector)
  private
    FPortal: TKvmWaylandCapture;
  public
    constructor Create(Portal: TKvmWaylandCapture);
    procedure Send(const E: TLdInputEvent; const Bounds: TKvmBounds); override;
  end;

  TLdX11Backend = class(TLdNativeBackend)
  private
    FX11: TKvmX11Capture;
  public
    constructor Create(const Config: TLdBackendConfig); override;
    destructor Destroy; override;
    function Name: string; override;
    function CreateSessionProbe(DisableSessionGuard: Boolean): TLdSessionProbe; override;
    function CreateInjector: TLdNativeInjector; override;
    function ControlAvailable(out Reason: string): Boolean; override;
    function ParallelInput: Boolean; override;
    function PollSource: TLdSourceState; override;
    function Acquire(const Monitor: TKvmMonitor; MaxW, MaxH: Integer;
      var Image: TLdNativeImage): TLdStatus; override;
    procedure Reset; override;
    function CursorEmbedded: Boolean; override;
    function ReadCursor(const Surface: TKvmMonitor; out Cursor: TLdCursor): TLdStatus; override;
  end;

  TLdPortalBackend = class(TLdNativeBackend)
  private
    FPortal: TKvmWaylandCapture;
  public
    constructor Create(const Config: TLdBackendConfig); override;
    destructor Destroy; override;
    function Name: string; override;
    function CreateSessionProbe(DisableSessionGuard: Boolean): TLdSessionProbe; override;
    function CreateInjector: TLdNativeInjector; override;
    function PollSource: TLdSourceState; override;
    function Acquire(const Monitor: TKvmMonitor; MaxW, MaxH: Integer;
      var Image: TLdNativeImage): TLdStatus; override;
    procedure Reset; override;
    procedure SetRate(FPS: Integer); override;
    function OwnsLayout: Boolean; override;
    function Layout: TLdDisplayLayout; override;
    function PromptsForPermission: Boolean; override;
    function CursorEmbedded: Boolean; override;
    function ReadCursor(const Surface: TKvmMonitor; out Cursor: TLdCursor): TLdStatus; override;
    function SourceStats: TLdCaptureSourceMetricsArray; override;
  end;

var
  ConnectionLock: TRTLCriticalSection;
  ConnectionUsers: Integer;

procedure AcquireConnection;
begin
  EnterCriticalSection(ConnectionLock);
  Inc(ConnectionUsers);
  LeaveCriticalSection(ConnectionLock);
end;

procedure ReleaseConnection;
begin
  EnterCriticalSection(ConnectionLock);
  try
    Dec(ConnectionUsers);
    if ConnectionUsers = 0 then
      CloseX11Session;
  finally
    LeaveCriticalSection(ConnectionLock);
  end;
end;

constructor TLdLinuxInjector.Create;
begin
  inherited Create;
  FAltGr := TLdAltGrState.Create;
end;

destructor TLdLinuxInjector.Destroy;
begin
  FAltGr.Free;
  inherited Destroy;
end;

procedure TLdLinuxInjector.Key(Code: Word; Down: Boolean; Action: TLdKeyAction);
begin
  FAltGr.Apply(Code, Down, Action);
end;

procedure TLdLinuxInjector.ResetKeys;
begin
  FAltGr.Reset;
end;

procedure TLdX11Injector.Send(const E: TLdInputEvent; const Bounds: TKvmBounds);
begin
  case E.Kind of
    ikMove, ikButton:
      InjectMouse(MouseAction(E), Byte(E.Code), E.X, E.Y, Bounds);
    ikKey:
      InjectKey(E.Down, Word(E.Code));
    ikText:
      InjectText(E.Code);
    ikWheel:
      InjectWheel(E.Wheel, E.Code = 1);
  end;
end;

function TLdX11Injector.HandlesTextModifiers: Boolean;
begin
  Result := True;  // from the actual XKB state
end;

constructor TLdPortalInjector.Create(Portal: TKvmWaylandCapture);
begin
  inherited Create;
  FPortal := Portal;
end;

procedure TLdPortalInjector.Send(const E: TLdInputEvent; const Bounds: TKvmBounds);
begin
  case E.Kind of
    ikMove, ikButton:
      FPortal.WaylandMouse(MouseAction(E), Byte(E.Code), E.X, E.Y);
    ikKey:
      FPortal.WaylandKey(E.Down, Word(E.Code));
    ikText:
      FPortal.WaylandText(E.Code);
    ikWheel:
      FPortal.WaylandWheel(E.Wheel, E.Code = 1);
  end;
end;

constructor TLdX11Backend.Create(const Config: TLdBackendConfig);
var
  Reason: string;
begin
  inherited Create(Config);
  AcquireConnection;
  FX11 := TKvmX11Capture.Create;
  FX11.FastScaling := Config.FastScaling;
  FX11.SetSeparateCursor((Config.CursorMode in [ncmHidden, ncmSeparate]) or
    ((Config.CursorMode = ncmAuto) and Config.SeparateCursor));
  if not CheckX11Display(Reason) then
    raise ELazDesk.Create(Reason);
end;

destructor TLdX11Backend.Destroy;
begin
  FX11.Free;
  ReleaseConnection;
  inherited Destroy;
end;

function TLdX11Backend.Name: string;
begin
  Result := 'x11';
end;

function TLdX11Backend.CreateSessionProbe(DisableSessionGuard: Boolean): TLdSessionProbe;
begin
  Result := TLdX11SessionProbe.Create(DisableSessionGuard);
end;

function TLdX11Backend.CreateInjector: TLdNativeInjector;
begin
  Result := TLdX11Injector.Create;
end;

function TLdX11Backend.ControlAvailable(out Reason: string): Boolean;
begin
  Result := CheckX11Control(Reason);
end;

function TLdX11Backend.ParallelInput: Boolean;
begin
  Result := True;  // every Xlib call holds the connection lock
end;

function TLdX11Backend.PollSource: TLdSourceState;
begin
  Result := inherited PollSource;
  Result.TopologyHint := FX11.TopologyChanged;
end;

function TLdX11Backend.Acquire(const Monitor: TKvmMonitor; MaxW, MaxH: Integer;
  var Image: TLdNativeImage): TLdStatus;
begin
  if not FX11.CaptureRegionRgb(MonitorRegion(Monitor, FConfig.Region), MaxW, MaxH,
    Image.Pixels) then
    Exit(lsFailed);
  Image.NewPixels := FX11.LastChanged;
  Result := lsOk;
end;

procedure TLdX11Backend.Reset;
begin
  FX11.CloseCapture;
end;

function TLdX11Backend.CursorEmbedded: Boolean;
begin
  Result := FX11.CursorEmbedded and (FConfig.CursorMode <> ncmHidden);
end;

function TLdX11Backend.ReadCursor(const Surface: TKvmMonitor; out Cursor: TLdCursor): TLdStatus;
var
  D: Pointer;
  X, Y: Word;
  Visible: Boolean;
  Shape: TKvmCursorShape;
begin
  Cursor := Default(TLdCursor);
  D := LockX11;
  try
    if (D = nil) or not ReadX11Cursor(D, Surface, X, Y, Visible, Shape) then
      Exit(lsUnsupported);
  finally
    UnlockX11;
  end;
  Cursor := CursorFromShape(Visible, X, Y, Shape);
  Result := lsOk;
end;

constructor TLdPortalBackend.Create(const Config: TLdBackendConfig);
var
  Reason: string;
  Mode: Integer;
begin
  inherited Create(Config);
  Mode := PortalCursorEmbedded;
  case Config.CursorMode of
    ncmHidden: Mode := PortalCursorHidden;
    ncmSeparate: Mode := PortalCursorMetadata;
  end;
  if Config.PortalMultiple and (Mode = PortalCursorMetadata) then
    raise ELazDesk.Create('Multiple portal streams require hidden or embedded cursor');
  FPortal := TKvmWaylandCapture.Create;
  if not FPortal.OpenWayland(Config.AllowInput, Config.FPS, Reason, Config.Cancel,
    Config.PortalMultiple, Mode, Config.Region, Config.FastScaling) then
    raise ELazDesk.Create(Reason);
end;

destructor TLdPortalBackend.Destroy;
begin
  FPortal.Free;
  inherited Destroy;
end;

function TLdPortalBackend.Name: string;
begin
  Result := 'wayland';
end;

function TLdPortalBackend.CreateSessionProbe(DisableSessionGuard: Boolean): TLdSessionProbe;
begin
  Result := TLdPortalSessionProbe.Create(DisableSessionGuard);
end;

function TLdPortalBackend.CreateInjector: TLdNativeInjector;
begin
  Result := TLdPortalInjector.Create(FPortal);
end;

function TLdPortalBackend.PollSource: TLdSourceState;
begin
  Result := inherited PollSource;
  if FPortal.WaylandAlive then
    Result.Geometry := FPortal.WaylandGeometry;
  // The user or the compositor ended the authorized stream.
  if Result.Geometry = 0 then
    Result.Status := lsDenied;
end;

function TLdPortalBackend.Acquire(const Monitor: TKvmMonitor; MaxW, MaxH: Integer;
  var Image: TLdNativeImage): TLdStatus;
begin
  Result := FPortal.CaptureWaylandSample(MaxW, MaxH, Image.Pixels, Image.Sequence,
    Image.Geometry, Image.TimeNs, Image.NewPixels);
  Image.DamageCount := FPortal.LastDamageCount;
  if FConfig.CursorMode = ncmSeparate then
  begin
    Image.CursorSampled := True;
    Image.Cursor := FPortal.LastCursor;
  end;
end;

procedure TLdPortalBackend.Reset;
begin
  FPortal.PauseWayland;
end;

procedure TLdPortalBackend.SetRate(FPS: Integer);
begin
  FPortal.SetWaylandRate(FPS);
end;

function TLdPortalBackend.OwnsLayout: Boolean;
begin
  Result := True;
end;

function TLdPortalBackend.Layout: TLdDisplayLayout;
begin
  Result := FPortal.Layout;
  Result.Items := Copy(Result.Items);
end;

function TLdPortalBackend.PromptsForPermission: Boolean;
begin
  Result := True;
end;

function TLdPortalBackend.CursorEmbedded: Boolean;
begin
  Result := FConfig.CursorMode in [ncmAuto, ncmEmbedded];
end;

function TLdPortalBackend.ReadCursor(const Surface: TKvmMonitor; out Cursor: TLdCursor): TLdStatus;
begin
  Cursor := Default(TLdCursor);
  if not FPortal.WaylandAlive then
    Exit(lsUnsupported);
  Cursor := FPortal.LastCursor;
  Result := lsOk;
end;

function TLdPortalBackend.SourceStats: TLdCaptureSourceMetricsArray;
begin
  Result := FPortal.SourceStats;
end;

function OpenNativeBackend(const Name: string; const Config: TLdBackendConfig;
  out Fallback: string): TLdNativeBackend;
var
  Selected: string;
begin
  Fallback := '';
  Selected := Name;
  if Selected = 'auto' then
    if LowerCase(GetEnvironmentVariable('XDG_SESSION_TYPE')) = 'wayland' then
      Selected := 'wayland'
    else
      Selected := 'x11';
  if Selected = 'x11' then
    Result := TLdX11Backend.Create(Config)
  else if Selected = 'wayland' then
  begin
    if not Config.WholeDesktop then
      raise ELazDesk.Create('Wayland monitor selection belongs to the portal');
    Result := TLdPortalBackend.Create(Config);
  end
  else
    raise ELazDesk.Create('Unsupported native backend');
end;

initialization
  InitCriticalSection(ConnectionLock);

finalization
  DoneCriticalSection(ConnectionLock);

end.

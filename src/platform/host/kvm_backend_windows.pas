unit kvm_backend_windows;

{$mode objfpc}
{$H+}
{$B-}

// GDI and DXGI adapters of the native desktop context.

interface

uses
  lazdesk.platform.backend;

const
  NativeBackendNames: array[0..1] of string = ('gdi', 'dxgi');
  /// Interactive contexts may coexist; only the injector itself is exclusive.
  ExclusiveInputContext = False;
  /// The session check cannot be disabled on Windows.
  SessionGuardOptional = False;

/// Open the named backend or the best one for 'auto'. Raises ELazDesk.
// Fallback explains why a preferred backend was not used.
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
  kvm_capture_win,
  kvm_capture_dxgi,
  kvm_inject_win,
  kvm_desktop_windows;

type
  TLdWindowsInjector = class(TLdNativeInjector)
  private
    FMouse: TKvmWinMouseState;
  public
    procedure Send(const E: TLdInputEvent; const Bounds: TKvmBounds); override;
  end;

  /// Session, input and cursor services shared by both capture APIs.
  TLdWindowsBackend = class(TLdNativeBackend)
  private
    FCursor: TKvmWinCursorReader;
  public
    destructor Destroy; override;
    function CreateSessionProbe(DisableSessionGuard: Boolean): TLdSessionProbe; override;
    function CreateInjector: TLdNativeInjector; override;
    function NeedsFreshCheck: Boolean; override;
    function ParallelInput: Boolean; override;
    function ReadCursor(const Surface: TKvmMonitor; out Cursor: TLdCursor): TLdStatus; override;
  end;

  TLdGdiBackend = class(TLdWindowsBackend)
  private
    FGdi: TKvmGdiCapture;
  public
    constructor Create(const Config: TLdBackendConfig); override;
    destructor Destroy; override;
    function Name: string; override;
    function Acquire(const Monitor: TKvmMonitor; MaxW, MaxH: Integer;
      var Image: TLdNativeImage): TLdStatus; override;
    procedure Reset; override;
  end;

  TLdDxgiBackend = class(TLdWindowsBackend)
  private
    FDxgi: TKvmDxgiCapture;
    FGeneration: QWord;
    FMayFallBack: Boolean;
  public
    constructor Create(const Config: TLdBackendConfig); override;
    destructor Destroy; override;
    function Name: string; override;
    /// Resolve the bridge; must succeed before the first acquisition.
    function Open(MayFallBack: Boolean; out Reason: string): Boolean;
    function Acquire(const Monitor: TKvmMonitor; MaxW, MaxH: Integer;
      var Image: TLdNativeImage): TLdStatus; override;
    procedure Reset; override;
    function ResetOnResume: Boolean; override;
    function CreateFallback(out Reason: string): TLdNativeBackend; override;
    function CursorEmbedded: Boolean; override;
    function SourceStats: TLdCaptureSourceMetricsArray; override;
  end;

procedure TLdWindowsInjector.Send(const E: TLdInputEvent; const Bounds: TKvmBounds);
begin
  case E.Kind of
    ikMove, ikButton:
      InjectMouseAtBounds(MouseAction(E), Byte(E.Code), E.X, E.Y, Bounds, FMouse);
    ikKey:
      InjectKey(E.Down, Word(E.Code));
    ikText:
      InjectText(E.Code);
    ikWheel:
      InjectWheel(E.Wheel, E.Code = 1);
  end;
end;

destructor TLdWindowsBackend.Destroy;
begin
  FCursor.Free;
  inherited Destroy;
end;

function TLdWindowsBackend.CreateSessionProbe(DisableSessionGuard: Boolean): TLdSessionProbe;
begin
  Result := TLdWindowsSessionProbe.Create;
end;

function TLdWindowsBackend.CreateInjector: TLdNativeInjector;
begin
  Result := TLdWindowsInjector.Create;
end;

function TLdWindowsBackend.NeedsFreshCheck: Boolean;
begin
  Result := True;
end;

function TLdWindowsBackend.ParallelInput: Boolean;
begin
  Result := True;  // SendInput does not depend on the capture handles
end;

function TLdWindowsBackend.ReadCursor(const Surface: TKvmMonitor; out Cursor: TLdCursor): TLdStatus;
var
  X, Y: Word;
  Visible: Boolean;
  Shape: TKvmCursorShape;
begin
  if FCursor = nil then
    FCursor := TKvmWinCursorReader.Create;
  Visible := FCursor.Read(Surface.Bounds, X, Y, Shape);
  Cursor := CursorFromShape(Visible, X, Y, Shape);
  Result := lsOk;
end;

constructor TLdGdiBackend.Create(const Config: TLdBackendConfig);
begin
  inherited Create(Config);
  FGdi := TKvmGdiCapture.Create;
  FGdi.FastScaling := Config.FastScaling;
end;

destructor TLdGdiBackend.Destroy;
begin
  FGdi.Free;
  inherited Destroy;
end;

function TLdGdiBackend.Name: string;
begin
  Result := 'gdi';
end;

function TLdGdiBackend.Acquire(const Monitor: TKvmMonitor; MaxW, MaxH: Integer;
  var Image: TLdNativeImage): TLdStatus;
begin
  // GDI reports no damage: the common code compares the output pixels.
  if FGdi.CaptureDesktopRgb(MonitorRegion(Monitor, FConfig.Region), MaxW, MaxH, Image.Pixels) then
    Result := lsOk
  else
    Result := lsFailed;
end;

procedure TLdGdiBackend.Reset;
begin
  FGdi.CloseCapture;
end;

constructor TLdDxgiBackend.Create(const Config: TLdBackendConfig);
begin
  inherited Create(Config);
  FDxgi := TKvmDxgiCapture.Create;
end;

destructor TLdDxgiBackend.Destroy;
begin
  FDxgi.Free;
  inherited Destroy;
end;

function TLdDxgiBackend.Name: string;
begin
  Result := 'dxgi';
end;

function TLdDxgiBackend.Open(MayFallBack: Boolean; out Reason: string): Boolean;
begin
  FMayFallBack := MayFallBack;
  Result := FDxgi.CheckDxgi(Reason);
  if not Result then
    Exit;
  FDxgi.SetRegion(FConfig.Region);
  FDxgi.FastScaling := FConfig.FastScaling;
end;

function TLdDxgiBackend.Acquire(const Monitor: TKvmMonitor; MaxW, MaxH: Integer;
  var Image: TLdNativeImage): TLdStatus;
var
  Captured: Boolean;
begin
  Captured := FDxgi.CaptureDxgi(Monitor, MaxW, MaxH, Image.Pixels);
  if FDxgi.ContextGeneration <> FGeneration then
  begin
    Image.Restarted := FGeneration <> 0;
    FGeneration := FDxgi.ContextGeneration;
  end;
  if Captured then
  begin
    Image.TimeNs := FDxgi.NativeTimeNs;
    Image.ProtectedMasked := FDxgi.ProtectedMasked;
    Image.NewPixels := FDxgi.Changed;
    Image.ExactDamage := True;
    Image.Damage := FDxgi.LastDamage;
    Exit(lsOk);
  end;
  case FDxgi.LastStatus of
    DXGI_DENIED: Result := lsDenied;
    DXGI_UNAVAILABLE: Result := lsUnsupported;
    DXGI_FAILED: Result := lsFailed;
  else
    Result := lsAgain;  // no new frame yet, or access lost and being reopened
  end;
end;

procedure TLdDxgiBackend.Reset;
begin
  FDxgi.CloseDxgi;
  FGeneration := 0;
end;

function TLdDxgiBackend.ResetOnResume: Boolean;
begin
  Result := True;
end;

function TLdDxgiBackend.CreateFallback(out Reason: string): TLdNativeBackend;
begin
  // An explicitly requested DXGI backend is never replaced.
  Reason := '';
  Result := nil;
  if not FMayFallBack or not FDxgi.FallbackAllowed then
    Exit;
  Reason := 'DXGI capture failed: ' + FDxgi.LastError;
  Result := TLdGdiBackend.Create(FConfig);
end;

function TLdDxgiBackend.CursorEmbedded: Boolean;
begin
  Result := FDxgi.DxgiCursorEmbedded;
end;

function TLdDxgiBackend.SourceStats: TLdCaptureSourceMetricsArray;
begin
  Result := FDxgi.SourceStats;
end;

function OpenNativeBackend(const Name: string; const Config: TLdBackendConfig;
  out Fallback: string): TLdNativeBackend;
var
  Auto: Boolean;
  Reason: string;
  Dxgi: TLdDxgiBackend;
begin
  Fallback := '';
  Auto := Name = 'auto';
  if not Auto and (Name <> 'gdi') and (Name <> 'dxgi') then
    raise ELazDesk.Create('Unsupported native backend');
  if Config.CursorMode = ncmEmbedded then
    raise ELazDesk.Create('This Windows backend cannot guarantee a natively embedded cursor; ' +
      'use auto or separate');
  // DXGI duplicates physical outputs: a region of the whole desktop needs GDI.
  if (Name = 'dxgi') and (Config.Region.W <> 0) and Config.WholeDesktop then
    raise ELazDesk.Create('DXGI ROI requires one physical monitor');
  if (Name = 'dxgi') or (Auto and Config.NeedCapture and
    ((Config.Region.W = 0) or not Config.WholeDesktop)) then
  begin
    Dxgi := TLdDxgiBackend.Create(Config);
    if Dxgi.Open(Auto, Reason) then
      Exit(Dxgi);
    Dxgi.Free;
    if not Auto then
      raise ELazDesk.Create(Reason);
    Fallback := Reason;
  end;
  Result := TLdGdiBackend.Create(Config);
end;

end.

unit kvm_backend_mac;

{$mode objfpc}
{$H+}
{$B-}

// ScreenCaptureKit adapter of the native desktop context.

interface

uses
  lazdesk.platform.backend;

const
  NativeBackendNames: array[0..0] of string = ('sck');
  /// One interactive context per process.
  ExclusiveInputContext = True;
  /// The console session check cannot be disabled on macOS.
  SessionGuardOptional = False;

/// Open ScreenCaptureKit. Raises ELazDesk. Fallback is always empty on macOS.
function OpenNativeBackend(const Name: string; const Config: TLdBackendConfig;
  out Fallback: string): TLdNativeBackend;

implementation

uses
  lazdesk.core,
  lazdesk.capture,
  lazdesk.input,
  kvm_frame,
  kvm_geometry,
  kvm_monitors,
  kvm_capture_mac,
  kvm_inject_mac;

const
  // TKvmMacCapture.MacCaptureState
  StreamStopped = 0;
  StreamRefused = 2;

type
  TLdMacSessionProbe = class(TLdSessionProbe)
  private
    FMac: TKvmMacCapture;
    FNeedCapture: Boolean;
    FIdentity: string;
  public
    constructor Create(Mac: TKvmMacCapture; NeedCapture: Boolean);
    function Poll(Verified: Boolean; out Diagnostic: string;
      out NativeError: Cardinal): TLdStatus; override;
  end;

  TLdMacInjector = class(TLdNativeInjector)
  public
    procedure Send(const E: TLdInputEvent; const Bounds: TKvmBounds); override;
  end;

  TLdMacBackend = class(TLdNativeBackend)
  private
    FMac: TKvmMacCapture;
  public
    constructor Create(const Config: TLdBackendConfig); override;
    destructor Destroy; override;
    function Name: string; override;
    function CreateSessionProbe(DisableSessionGuard: Boolean): TLdSessionProbe; override;
    function CreateInjector: TLdNativeInjector; override;
    function ControlAvailable(out Reason: string): Boolean; override;
    function PollSource: TLdSourceState; override;
    function Acquire(const Monitor: TKvmMonitor; MaxW, MaxH: Integer;
      var Image: TLdNativeImage): TLdStatus; override;
    procedure Reset; override;
    procedure SetRate(FPS: Integer); override;
    function RateRestartsSource: Boolean; override;
    function HasVirtualDesktop: Boolean; override;
    function FollowsTopology: Boolean; override;
    function PromptsForPermission: Boolean; override;
    function CursorEmbedded: Boolean; override;
  end;

constructor TLdMacSessionProbe.Create(Mac: TKvmMacCapture; NeedCapture: Boolean);
begin
  inherited Create;
  FMac := Mac;
  FNeedCapture := NeedCapture;
end;

function TLdMacSessionProbe.Poll(Verified: Boolean; out Diagnostic: string;
  out NativeError: Cardinal): TLdStatus;
var
  Identity: string;
begin
  // The probe detects console and user transitions but cannot prove that the
  // screen is unlocked: the best possible answer is lsUnsupported.
  NativeError := 0;
  Diagnostic := 'macOS does not expose the lock state; the host must check the ' +
    'local session and confirm it (TLdSharing.VerifyDesktop)';
  Result := lsUnsupported;
  if FMac.MacSessionState(Identity) in [2, 3, 4] then
    Result := lsDenied;
  if (Identity <> '') and (FIdentity <> '') and (Identity <> FIdentity) then
    Result := lsDenied;
  if FIdentity = '' then
    FIdentity := Identity;
  if FNeedCapture and not FMac.PermissionGranted then
    Result := lsDenied;
end;

procedure TLdMacInjector.Send(const E: TLdInputEvent; const Bounds: TKvmBounds);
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

constructor TLdMacBackend.Create(const Config: TLdBackendConfig);
var
  Reason: string;
begin
  inherited Create(Config);
  if Config.FastScaling then
    raise ELazDesk.Create('ScreenCaptureKit controls its native scaling filter');
  if Config.CursorMode = ncmSeparate then
    raise ELazDesk.Create('ScreenCaptureKit does not expose a public separate cursor shape');
  FMac := TKvmMacCapture.Create(Config.Cancel);
  FMac.SetMacCaptureFPS(Config.FPS);
  FMac.ConfigureSource(Config.Region, Config.CursorMode <> ncmHidden);
  if Config.NeedCapture and not FMac.CheckMacCapture(Reason) then
    raise ELazDesk.Create(Reason);
end;

destructor TLdMacBackend.Destroy;
begin
  FMac.Free;
  inherited Destroy;
end;

function TLdMacBackend.Name: string;
begin
  Result := 'sck';
end;

function TLdMacBackend.CreateSessionProbe(DisableSessionGuard: Boolean): TLdSessionProbe;
begin
  Result := TLdMacSessionProbe.Create(FMac, FConfig.NeedCapture);
end;

function TLdMacBackend.CreateInjector: TLdNativeInjector;
begin
  Result := TLdMacInjector.Create;
end;

function TLdMacBackend.ControlAvailable(out Reason: string): Boolean;
begin
  Result := CheckMacControl(Reason);
end;

function TLdMacBackend.PollSource: TLdSourceState;
begin
  Result := inherited PollSource;
  case FMac.MacCaptureState of
    StreamStopped: Result.Status := lsSuspended;
    StreamRefused: Result.Status := lsDenied;
  end;
end;

function TLdMacBackend.Acquire(const Monitor: TKvmMonitor; MaxW, MaxH: Integer;
  var Image: TLdNativeImage): TLdStatus;
begin
  Result := FMac.CaptureSample(Monitor, MaxW, MaxH, Image.Pixels, Image.Sequence,
    Image.TimeNs, Image.NewPixels);
  Image.DamageCount := FMac.LastDamageCount;
end;

procedure TLdMacBackend.Reset;
begin
  FMac.CloseCapture;
end;

procedure TLdMacBackend.SetRate(FPS: Integer);
begin
  FMac.SetMacCaptureFPS(FPS);
end;

function TLdMacBackend.RateRestartsSource: Boolean;
begin
  Result := True;
end;

function TLdMacBackend.HasVirtualDesktop: Boolean;
begin
  Result := False;
end;

function TLdMacBackend.FollowsTopology: Boolean;
begin
  // The bridge may recreate an asynchronous stream: keep the conservative
  // policy until that path is tested.
  Result := False;
end;

function TLdMacBackend.PromptsForPermission: Boolean;
begin
  Result := True;
end;

function TLdMacBackend.CursorEmbedded: Boolean;
begin
  Result := FConfig.CursorMode <> ncmHidden;
end;

function OpenNativeBackend(const Name: string; const Config: TLdBackendConfig;
  out Fallback: string): TLdNativeBackend;
begin
  Fallback := '';
  if (Name <> 'auto') and (Name <> 'sck') then
    raise ELazDesk.Create('Unsupported native backend');
  Result := TLdMacBackend.Create(Config);
end;

end.

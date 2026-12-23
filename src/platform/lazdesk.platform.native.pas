unit lazdesk.platform.native;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  lazdesk.core,
  lazdesk.capture,
  lazdesk.input,
  lazdesk.clipboard,
  lazdesk.desktop,
  lazdesk.cursor,
  lazdesk.desktop.worker;

// Native capture buffers and streams are instance-owned. Physical input is exclusive.
// Capture, input and clipboard must be called/destroyed on their owner thread.

type
  /// Compatibility alias for the portable native desktop context interface.
  ILdNativeDesktop = ILdDesktopContext;

/// Open the requested native desktop context with optional capture capability.
function CreateNativeDesktop(const Options: TLdCaptureOptions; NeedCapture: Boolean =
  True): ILdNativeDesktop;

/// Create a native capture from options or an already authorized desktop context.
function CreateNativeCapture(const Options: TLdCaptureOptions): ILdCapture; overload;
/// Create a native capture from options or an already authorized desktop context.
function CreateNativeCapture(const Desktop: ILdNativeDesktop): ILdCapture; overload;
/// Create native input services associated with the supplied capture/context.
function CreateNativeInput(const Capture: ILdCapture): ILdInputInjector; overload;
/// Create native input services associated with the supplied capture/context.
function CreateNativeInput(const Desktop: ILdNativeDesktop): ILdInputInjector; overload;
/// Create a native text clipboard adapter for the current platform.
function CreateNativeClipboard: ILdClipboard;
/// Create a provider for native display enumeration.
function CreateNativeDisplays: ILdDisplayProvider;
{$IFDEF WINDOWS}
/// Forward wParam/lParam from WM_WTSSESSION_CHANGE after the host has registered
// its window. Does not register, start RPC services or replace the native guard.
procedure ForwardWindowsSessionChange(const Signal: ILdDesktopRevocation;
  EventCode, EventSession: Cardinal);
{$ENDIF}
/// Create a cursor provider associated with the supplied native desktop.
function CreateNativeCursor(const Desktop: ILdDesktopContext): ILdCursorProvider;
/// Native worker for GDI, DXGI, X11 or the Wayland portal. The proxy also exposes guard, cursor,
// input and clipboard interfaces; native handles never leave the worker.
function CreateNativeDesktopWorker(const Options: TLdCaptureOptions;
  NeedClipboard, AllowUnverified: Boolean): ILdCapture;

/// Build the capture and optional services in one authorized native context.
// Worker=True keeps the thread-affine services inside the existing proxy.
function CreateNativeDesktopServices(const Options: TLdCaptureOptions;
  NeedClipboard, Worker, AllowUnverified: Boolean): TLdDesktopServices;

procedure RunNativeCaptureHelper;

implementation

uses
  SysUtils,
  kvm_frame,
  kvm_capture_isolated,
  kvm_monitors,
  kvm_clipboard_base,
  kvm_clipboard_native,
  kvm_clipboard_wire,
  {$IFDEF WINDOWS}
  Windows,
  kvm_capture_win,
  kvm_capture_dxgi,
  kvm_inject_win,
  kvm_wire,
  {$ENDIF}
  {$IFDEF LINUX}
  Dynlibs,
  ctypes,
  kvm_capture_x11,
  kvm_wayland,
  kvm_inject_x11,
  kvm_x11_session,
  kvm_session_linux,
  kvm_x11_api,
  kvm_cursor_x11,
  kvm_wire,
  {$ENDIF}
  {$IFDEF DARWIN}
  kvm_capture_mac,
  kvm_inject_mac,
  {$ENDIF}
  lazdesk.processing;

type
  ILdNativeCursorPolicy = interface
    ['{449FBF74-85A9-45FC-AE82-1B4F1EDF73AB}']
    function CursorHidden: Boolean;
    function CursorUnverifiedAllowed: Boolean;
  end;
  ILdNativeMonitor = interface
    ['{46392810-1467-44A3-A3C1-FAD164401205}']
    function SelectedMonitor(out Monitor: TKvmMonitor):
      Boolean;
  end;
  {$IFDEF LINUX}
  ILdNativePortal = interface
    ['{3BFF1584-D36E-4DEC-9848-0CA73E7D4451}']
    function PortalCapture: TKvmWaylandCapture;
  end;
  TLdSessionPoll = function(Handle: Pointer; Identity: PAnsiChar;
    Capacity: csize_t; Detail: PAnsiChar; DetailCapacity: csize_t): CInt; cdecl;
  TLdSessionClose = procedure(Handle: Pointer); cdecl;
  {$ENDIF}
  TLdNativeCapture = class(TInterfacedObject, ILdCapture, ILdNativeDesktop, ILdDesktopGuard,
    ILdDesktopGuardDiagnostics, ILdDesktopAccessDetails, ILdDesktopRevision, ILdNativeMonitor, ILdCaptureLayout, ILdCaptureDamage, ILdCaptureSample, ILdCaptureActivity, ILdCaptureSize, ILdNativeCursorPolicy
    {$IFDEF LINUX}, ILdNativePortal{$ENDIF})
  private
    FName: string;
    FSeq, FRevision, FDamageRevision: QWord;
    FNativeSequence, FNativeTimeNs, FLastImageMs, FSourceGeneration: QWord;
    FNewNativeImage, FProtectedMasked: Boolean;
    FObserved,FConverted:QWord;
    FDxgiGeneration: QWord;
    FRevocation: ILdDesktopRevocation;
    FMaxW, FMaxH, FRate: Integer;
    FRegion: TLdRect;
    FCursorMode: TLdNativeCursorMode;
    FFastScaling: Boolean;
    FDamage: TLdFrameDamage;
    FPreviousFrame: TLdFrame;
    FDamageChainValid: Boolean;
    FLeased, FClosed, FInput, FStarted, FCanCapture: Boolean;
    FGuardLost, FDisableSessionGuard, FAllowUnverifiedGuard: Boolean;
    FGuardDiagnostic, FFallback: string;
    FGuardChecked, FGuardNativeChecked, FTopologyChecked: QWord;
    FGuardNativeError: Cardinal;
    FGuardStatus: TLdStatus;
    FTopology: TKvmMonitors;
    FSelectedMonitor: TKvmMonitor;
    FSessionIdentity: string;
    FGuardVerified: Boolean;
    {$IFDEF WINDOWS}
    FAutoFallback: Boolean;
    FGdi: TKvmGdiCapture;
    FGdiLast: TRgbFrame;
    FDxgi: TKvmDxgiCapture;
    {$ENDIF}
    {$IFDEF LINUX}
    FX11Guard: TKvmX11SessionGuard;
    FX11: TKvmX11Capture;
    FPortal: TKvmWaylandCapture;
    FX11Leased: Boolean;
    FSessionLib: TLibHandle;
    FSessionHandle: Pointer;
    FSessionX11Generation, FPortalGeometry: QWord;
    FSessionPoll: TLdSessionPoll;
    FSessionClose: TLdSessionClose;
    {$ENDIF}
    {$IFDEF DARWIN}
    FMac: TKvmMacCapture;
    {$ENDIF}
    {$IFDEF LINUX}
    procedure InitLoginGuard;
    function LoginGuard: TLdStatus;
    {$ENDIF}
    function CheckTopology: Boolean;
  public
    constructor Create(const O: TLdCaptureOptions; NeedCapture: Boolean);
    destructor Destroy; override;
    function Backend: string;
    function CursorHidden: Boolean;
    function CursorUnverifiedAllowed: Boolean;
    function Capabilities: TLdCapabilities;
    function Next(out Frame: TLdFrame): TLdStatus;
    function NextSample(out Sample: TLdCaptureSample): TLdStatus;
    function SetActivity(FPS: Integer): TLdStatus;
    function SetCaptureSize(MaxWidth, MaxHeight: Integer): TLdStatus;
    {$IFDEF LINUX}
    function PortalCapture: TKvmWaylandCapture;
    {$ENDIF}
    procedure Close;
    function CheckAccess: TLdStatus;
    function GuardDiagnostic: string;
    function AccessDetails: TLdDesktopAccessInfo;
    function Revision: QWord;
    function SelectedMonitor(out Monitor: TKvmMonitor): Boolean;
    function DescribeDamage(const Info: TLdFrameInfo; out Damage: TLdFrameDamage): TLdStatus;
    function DescribeLayout(const Info: TLdFrameInfo;
      out Layout: TLdDisplayLayout): TLdStatus;
  end;

  TLdNativeInput = class(TInterfacedObject, ILdInputInjector, ILdInputRecovery)
  private
    FDesktop: ILdNativeDesktop;
    FKeys: array[0..255] of Boolean;
    FButtons: array[1..3] of Boolean;
    FReleasePending: Boolean;
    {$IFDEF LINUX}
    FAltGr: TLdAltGrState;
    FPortalContext: ILdNativePortal;
    {$ENDIF}
    FX, FY: Word;
    FLeased: Boolean;
    {$IFDEF WINDOWS}
    FMonitor: ILdNativeMonitor;
    FMouseState: TKvmWinMouseState;
    {$ENDIF}
    procedure NativeEvent(const E: TLdInputEvent);
    procedure NativeText(const E: TLdInputEvent);
    procedure PhysicalKey(Key: Word; Down: Boolean);
  public
    constructor Create(const C: ILdNativeDesktop);
    destructor Destroy; override;
    function Inject(const E: TLdInputEvent): TLdStatus;
    procedure ReleaseAll;
    function RetryRelease: TLdStatus;
  end;

  TLdNativeDisplays = class(TInterfacedObject, ILdDisplayProvider)
  public
    function Displays(out Items: TLdDisplays): TLdStatus;
  end;

  TLdNativeCursor = class(TInterfacedObject, ILdCursorProvider)
  private
    FDesktop: ILdDesktopContext;
    FMonitor: ILdNativeMonitor;
    {$IFDEF WINDOWS}
    FReader: TKvmWinCursorReader;
    {$ENDIF}
  public
    constructor Create(const Desktop: ILdDesktopContext);
    destructor Destroy; override;
    function ReadCursor(out Cursor: TLdCursor): TLdStatus;
  end;

  TLdNativeClip = class(TInterfacedObject, ILdClipboard, ILdClipboardCancel)
  private
    FBackend: TKvmClipboardBackend;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Pump;
    procedure CancelRead;
    function ReadText(out Text: RawByteString): TLdStatus;
    function WriteText(const Text: RawByteString): TLdStatus;
  end;

var
  Guard: TRTLCriticalSection;
  Leased, InputLeased: Boolean;
  {$IFDEF LINUX}X11LeaseCount: Integer;{$ENDIF}
  {$IFDEF WINDOWS}
  // Old Win32 APIs available on Windows 7; distinct Pascal names avoid collisions
  // with declarations that vary between FPC Windows units.

function LdOpenInputDesktop(Flags: DWORD; Inherit: LongBool; Access: DWORD): THandle; stdcall;
  external 'user32.dll' name 'OpenInputDesktop';

function LdCloseDesktop(Desktop: THandle): LongBool; stdcall; external 'user32.dll' name
  'CloseDesktop';

function LdGetObjectInfo(Handle: THandle; Index: LongInt; Info: Pointer; Len: DWORD;
  var Needed: DWORD): LongBool; stdcall; external 'user32.dll' name 'GetUserObjectInformationW';

function LdGetThreadDesktop(ThreadId: DWORD): THandle; stdcall; external 'user32.dll' name
  'GetThreadDesktop';

function LdGetWindowStation: THandle; stdcall; external 'user32.dll' name 'GetProcessWindowStation';

function LdProcessSession(Pid: DWORD; var SessionId: DWORD): LongBool; stdcall;
  external 'kernel32.dll' name 'ProcessIdToSessionId';

// Physical-console identity is available without the Terminal Services RPC.
function LdActiveConsoleSessionId: DWORD; stdcall;
  external 'kernel32.dll' name 'WTSGetActiveConsoleSessionId';

function LdWtsQuery(Server: THandle; SessionId, InfoClass: DWORD; var Buffer: Pointer;
  var Bytes: DWORD): LongBool; stdcall; external 'wtsapi32.dll' name 'WTSQuerySessionInformationW';

procedure LdWtsFree(Buffer: Pointer); stdcall; external 'wtsapi32.dll' name 'WTSFreeMemory';

function LdCompareNames(A, B: PWideChar): LongInt; stdcall; external 'kernel32.dll' name
  'lstrcmpiW';

function DesktopName(H: THandle; const Expected: UnicodeString): Boolean;
var
  Buf: array[0..255] of WideChar;
  Needed: DWORD;
begin
  FillChar(Buf, SizeOf(Buf), 0);
  Needed := 0;
  Result := (H <> 0) and LdGetObjectInfo(H, 2, @Buf[0], SizeOf(Buf),
    Needed) and (Needed <= SizeOf(Buf)) and (LdCompareNames(@Buf[0], PWideChar(Expected)) = 0);
end;

procedure ForwardWindowsSessionChange(const Signal: ILdDesktopRevocation;
  EventCode, EventSession: Cardinal);
var
  SessionID: DWORD;
  Reason: string;
begin
  if Signal = nil then
    Exit;
  // WM_WTSSESSION_CHANGE: disconnect, logoff or lock. Ignore unlock/connect:
  // a previous authorization must never be restored by a notification.
  case EventCode of
    2: Reason := 'Physical console disconnected';
    4: Reason := 'Remote session disconnected';
    6: Reason := 'Windows session logged off';
    7: Reason := 'Windows session locked';
  else
    Exit;
  end;
  if not LdProcessSession(Windows.GetCurrentProcessId, SessionID) then
    Signal.Revoke('Cannot identify the Windows session for a loss notification')
  else if EventSession = SessionID then
    Signal.Revoke(Reason);
end;

function WindowsDesktopAccess(out Diagnostic: string; out ErrorCode: DWORD; out Temporary: Boolean): Boolean; overload;
var
  H: THandle;
  Buf: Pointer;
  N, SessionId: DWORD;
  IsConsole: Boolean;
begin
  Result := False;
  Temporary := False;
  Diagnostic := '';
  ErrorCode := 0;
  Buf := nil;
  N := 0;
  if not LdProcessSession(Windows.GetCurrentProcessId, SessionId) or
    (SessionId = 0) or (SessionId = DWORD($FFFFFFFF)) then
  begin
    Diagnostic := 'Process has no verified interactive session';
    Exit;
  end;
  // The physically attached console can be verified without a WTS RPC.
  // Keep the WTSActive check for all other sessions: OpenInputDesktop alone
  // can succeed in a disconnected remote session.
  IsConsole := LdActiveConsoleSessionId = SessionId;
  if not IsConsole then
  begin
    if not LdWtsQuery(0, SessionId, 8, Buf, N) then
    begin
      ErrorCode := Windows.GetLastError;
      Diagnostic := 'WTSQuerySessionInformationW failed: ' + IntToStr(ErrorCode);
      Exit;
    end;
    try
      if (Buf = nil) or (N < SizeOf(DWORD)) or (PDWORD(Buf)^ <> 0) then
      begin
        Diagnostic := 'WTS session is not verified active';
        Exit;
      end;
    finally
      if Buf <> nil then
        LdWtsFree(Buf);
    end;
  end;
  if not DesktopName(LdGetWindowStation, 'WinSta0') or
    not DesktopName(LdGetThreadDesktop(Windows.GetCurrentThreadId), 'Default') then
  begin
    Diagnostic := 'Process thread is not on the interactive default desktop';
    Exit;
  end;
  H := LdOpenInputDesktop(0, False, $0001);
  if H = 0 then
  begin
    ErrorCode := Windows.GetLastError;
    Temporary := ErrorCode = 5; // access denied on a protected desktop
    Diagnostic := 'OpenInputDesktop failed: ' + IntToStr(ErrorCode);
    Exit;
  end;
  try
    Result := DesktopName(H, 'Default');
    if not Result then
    begin
      Temporary := DesktopName(H, 'Winlogon');
      Diagnostic := 'Input desktop is not Default';
    end;
  finally
    LdCloseDesktop(H);
  end;
  // Do not publish pixels on the strength of a console attachment that
  // changed while the thread/input desktop checks were in progress.
  if Result and IsConsole and (LdActiveConsoleSessionId <> SessionId) then
  begin
    Result := False;
    Diagnostic := 'Physical console session changed during desktop verification';
  end;
end;

function WindowsDesktopAccess: Boolean; overload;
var
  Diagnostic: string;
  Code: DWORD;
  Temporary: Boolean;
begin
  Result := WindowsDesktopAccess(Diagnostic, Code, Temporary);
end;
{$ENDIF}
{$IFDEF LINUX}

{$IFDEF KVM_STATIC_PORTAL}
function SessionAbi: cuint32; cdecl; external name 'lazdesk_session_abi';
function SessionOpen(ABackend, ADisplay, AError: PAnsiChar; Capacity: csize_t): Pointer;
  cdecl; external name 'lazdesk_session_open_for_backend';
function SessionPoll(Handle: Pointer; Identity: PAnsiChar; Capacity: csize_t;
  Detail: PAnsiChar; DetailCapacity: csize_t): CInt; cdecl; external name 'lazdesk_session_poll_ex';
procedure SessionClose(Handle: Pointer); cdecl; external name 'lazdesk_session_close';
{$ENDIF}

procedure TLdNativeCapture.InitLoginGuard;
var
  Abi: function: cuint32; cdecl;
  OpenGuard: function(ABackend, ADisplay, AError: PAnsiChar;
    Capacity: csize_t): Pointer; cdecl;
  B: array[0..511] of AnsiChar;
  LibPath: string;
  DisplayName: RawByteString;
  D: Pointer;
  Name: PAnsiChar;
begin
  // Bind the guard to the actual X11 connection, not a potentially stale
  // DISPLAY environment variable. Wayland uses the existing portal session.
  DisplayName := '';
  if FName = 'x11' then
  begin
    D := LockX11;
    try
      if D <> nil then
      begin
        Name := XDisplayString(D);
        if Name <> nil then
          DisplayName := RawByteString(Name);
        if DisplayName <> '' then
          FSessionX11Generation := X11SessionGeneration;
      end;
    finally
      UnlockX11;
    end;
    if DisplayName = '' then
    begin
      FGuardDiagnostic := 'Cannot identify the captured X11 display';
      Exit;
    end;
  end;

  // Still pin the X11 connection above when logind is explicitly disabled.
  // No native session bridge is required in that case.
  if FDisableSessionGuard then
  begin
    FGuardDiagnostic := 'Logind session guard explicitly disabled; native checks remain active';
    Exit;
  end;

  if FName = 'x11' then
  begin
    FX11Guard := TKvmX11SessionGuard.Create(DisplayName);
    Exit;
  end;

  // The Wayland portal still uses the existing native session bridge.
  if FName <> 'wayland' then
    Exit;
  {$IFDEF KVM_STATIC_PORTAL}
  LibPath := 'built-in logind adapter';
  Abi := @SessionAbi;
  OpenGuard := @SessionOpen;
  FSessionPoll := @SessionPoll;
  FSessionClose := @SessionClose;
  {$ELSE}
  LibPath := ExtractFilePath(ExpandFileName(ParamStr(0))) + 'liblazdesk_session.so';
  FSessionLib := LoadLibrary(LibPath);
  if FSessionLib = NilHandle then
  begin
    FGuardDiagnostic := 'Cannot load ' + LibPath +
      '; build native/session/build.sh';
    Exit;
  end;
  Pointer(Abi) := GetProcedureAddress(FSessionLib, 'lazdesk_session_abi');
  Pointer(OpenGuard) := GetProcedureAddress(FSessionLib, 'lazdesk_session_open_for_backend');
  Pointer(FSessionPoll) := GetProcedureAddress(FSessionLib, 'lazdesk_session_poll_ex');
  Pointer(FSessionClose) := GetProcedureAddress(FSessionLib, 'lazdesk_session_close');
  {$ENDIF}
  FGuardDiagnostic := 'Missing or incompatible session bridge: ' + LibPath +
    '; rebuild native/session/build.sh';
  if not Assigned(Abi) or not Assigned(OpenGuard) or not Assigned(FSessionPoll) or
    not Assigned(FSessionClose) then
    Exit;
  if Abi() <> $00090001 then
    Exit;

  FillChar(B, SizeOf(B), 0);
  FSessionHandle := OpenGuard(PAnsiChar(FName), PAnsiChar(DisplayName),
    @B[0], SizeOf(B));
  if FSessionHandle <> nil then
    FGuardDiagnostic := ''
  else if B[0] <> #0 then
    FGuardDiagnostic := string(PAnsiChar(@B[0]))
  else
    FGuardDiagnostic := 'Could not initialize the logind bridge';
end;

function TLdNativeCapture.LoginGuard: TLdStatus;
var
  B: array[0..255] of AnsiChar;
  Detail: array[0..511] of AnsiChar;
  Id: string;
  State: CInt;
begin
  // Missing native connection identity is not missing logind metadata.
  // Neither override may accept an unbound or replaced X11 connection.
  if FName = 'x11' then
  begin
    if FSessionX11Generation = 0 then
    begin
      FGuardDiagnostic := 'Cannot identify the captured X11 display';
      Exit(lsDenied);
    end;
    if X11SessionGeneration <> FSessionX11Generation then
    begin
      FGuardDiagnostic := 'Captured X11 connection changed';
      Exit(lsDenied);
    end;
  end;
  if FDisableSessionGuard then
    Exit(lsOk);
  if FName = 'x11' then
  begin
    if FX11Guard = nil then
      Exit(lsUnsupported);
    State := Ord(FX11Guard.Poll(Id, FGuardDiagnostic));
    FGuardNativeError := FX11Guard.ErrorCode;
  end
  else
  begin
    if FSessionHandle = nil then
      Exit(lsUnsupported);
    FillChar(B, SizeOf(B), 0);
    FillChar(Detail, SizeOf(Detail), 0);
    State := FSessionPoll(FSessionHandle, @B[0], SizeOf(B),
      @Detail[0], SizeOf(Detail));
    Id := string(PAnsiChar(@B[0]));
    FGuardDiagnostic := string(PAnsiChar(@Detail[0]));
  end;
  if (FSessionIdentity <> '') and (Id <> '') and (Id <> FSessionIdentity) then
  begin
    FGuardDiagnostic := 'Captured logind session identity changed';
    Exit(lsDenied);
  end;
  if (State = 1) and (Id <> '') and (FSessionIdentity = '') then
    FSessionIdentity := Id;
  case State of
    1:
      if Id <> '' then
        Result := lsOk
      else
        Result := lsUnsupported;
    2, 3:
      if FGuardVerified and (FName = 'x11') and (FSessionIdentity <> '') then
        Result := lsSuspended // pinned ID and creation timestamp checked by Poll
      else
        Result := lsDenied;
    4: Result := lsDenied;
  else
    Result := lsUnsupported;
  end;
end;
{$ENDIF}

function SameMonitor(const A, B: TKvmMonitor): Boolean;
begin
  Result := (A.NativeID = B.NativeID) and (A.Bounds.X = B.Bounds.X) and (A.Bounds.Y = B.Bounds.Y)
    and (A.Bounds.W = B.Bounds.W) and (A.Bounds.H = B.Bounds.H) and (A.PixelW = B.PixelW) and
    (A.PixelH = B.PixelH);
end;

function TLdNativeCapture.CheckTopology: Boolean;
var
  A: TKvmMonitors;
  I, J, Found, SelectedIndex: Integer;
  Changed: Boolean;
  Seen: array of Boolean;
  {$IFDEF LINUX}
  Reason: string;
  {$ENDIF}
begin
  if FName = 'wayland' then
    Exit(True);  // portal owns the authorized source topology
  A := EnumerateMonitors;
  if (Length(A) = 0) or (Length(A) <> Length(FTopology)) then
    Exit(False);  // do not silently include new displays or switch targets
  SetLength(Seen, Length(A));
  Changed := False;
  SelectedIndex := -1;
  for I := 0 to High(FTopology) do
  begin
    Found := -1;
    for J := 0 to High(A) do
      if not Seen[J] and (FTopology[I].NativeID = A[J].NativeID) and
         (FTopology[I].Name = A[J].Name) then
      begin
        Found := J;
        Break;
      end;
    if Found < 0 then
      Exit(False);
    Seen[Found] := True;
    if not SameMonitor(FTopology[I], A[Found]) then
      Changed := True;
    if (FTopology[I].NativeID = FSelectedMonitor.NativeID) and
       (FTopology[I].Name = FSelectedMonitor.Name) then
    begin
      if SelectedIndex >= 0 then
        Exit(False);  // ambiguous target identity
      SelectedIndex := Found;
    end;
  end;
  if (SelectedIndex < 0) or (A[SelectedIndex].Bounds.W < 1) or
     (A[SelectedIndex].Bounds.H < 1) or (A[SelectedIndex].PixelW < 1) or
     (A[SelectedIndex].PixelH < 1) then
    Exit(False);
  if (FRegion.W <> 0) and not ValidRect(FRegion,A[SelectedIndex].Bounds.W,A[SelectedIndex].Bounds.H) then
    Exit(False);
  {$IFDEF DARWIN}
  // The ScreenCaptureKit bridge may recreate an asynchronous stream. Keep
  // the existing conservative topology policy until that path is tested.
  Exit(not Changed);
  {$ENDIF}
  {$IFDEF LINUX}
  if FInput and not SameMonitor(CaptureMonitor, A[SelectedIndex]) then
  begin
    if not Changed or not ConfigureMonitor(SelectedIndex, Reason) or
       not SameMonitor(CaptureMonitor, A[SelectedIndex]) then
      Exit(False);
  end;
  {$ENDIF}
  if Changed then
  begin
    // Both guard and capture run on this owner thread. Recreate native
    // buffers without changing the selected monitor or authorizing a new one.
    {$IFDEF WINDOWS}
    if FDxgi <> nil then
      FDxgi.CloseDxgi;
    FDxgiGeneration := 0;
    if FGdi <> nil then
      FGdi.CloseCapture;
    FGdiLast := Default(TRgbFrame);
    {$ENDIF}
    {$IFDEF LINUX}
    if (FName = 'x11') and (FX11 <> nil) then
      FX11.CloseCapture;
    {$ENDIF}
    FTopology := A;
    FSelectedMonitor := A[SelectedIndex];
    Inc(FRevision);
    Inc(FSourceGeneration);
  end;
  Result := True;
end;

function TLdNativeCapture.Revision: QWord;
begin
  Result := FRevision;
end;

function TLdNativeCapture.GuardDiagnostic: string;
begin
  Result := FGuardDiagnostic;
end;

function TLdNativeCapture.AccessDetails: TLdDesktopAccessInfo;
begin
  Result := Default(TLdDesktopAccessInfo);
  Result.Status := FGuardStatus;
  Result.Diagnostic := FGuardDiagnostic;
  Result.BackendFallback := FFallback;
  Result.NativeCheckedAt := FGuardNativeChecked;
  Result.NativeCheckKnown := FGuardNativeChecked <> 0;
  Result.NativeError := FGuardNativeError;
  Result.Revoked := FGuardLost or FClosed;
end;

function TLdNativeCapture.CheckAccess: TLdStatus;
var
  NowMs: QWord;
  Reason: string;
  {$IFDEF WINDOWS}Temporary: Boolean;{$ENDIF}
  {$IFDEF LINUX}Geometry: QWord;{$ENDIF}
  {$IFDEF DARWIN}
  Id: string;
  State: Integer;
  {$ENDIF}
begin
  if FClosed or not FStarted then
    Exit(lsClosed);
  if FGuardLost then
    Exit(lsDenied);
  if (FRevocation <> nil) and FRevocation.Revoked(Reason) then
  begin
    FGuardStatus := lsDenied;
    FGuardDiagnostic := Reason;
    FGuardLost := True;
    Exit(lsDenied);
  end;
  {$IFDEF LINUX}
  if (FX11 <> nil) and FX11.TopologyChanged then
  begin
    FGuardChecked := 0;
    FTopologyChecked := 0;
  end;
  if FName = 'wayland' then
  begin
    if (FPortal = nil) or not FPortal.WaylandAlive then FGuardChecked := 0
    else if FPortal.WaylandGeometry <> FPortalGeometry then FGuardChecked := 0;
  end;
  {$ENDIF}
  {$IFDEF DARWIN}
  if (FMac <> nil) and (FMac.MacCaptureState <> 1) then FGuardChecked := 0;
  {$ENDIF}
  NowMs := GetTickCount64;
  if (FGuardChecked <> 0) and (NowMs - FGuardChecked < 100) then
    Exit(FGuardStatus);
  FGuardChecked := NowMs;
  FGuardNativeChecked := NowMs;
  FGuardNativeError := 0;
  Result := lsUnsupported;
  try
    {$IFDEF WINDOWS}
    if WindowsDesktopAccess(FGuardDiagnostic, FGuardNativeError, Temporary) then
      Result := lsOk
    else if Temporary and FGuardVerified then
      Result := lsSuspended
    else
      Result := lsDenied;
    {$ENDIF}
    {$IFDEF LINUX}
    Result := LoginGuard;
    if FName = 'wayland' then
    begin
      if (FPortal = nil) or not FPortal.WaylandAlive then Result := lsDenied
      else
      begin
        Geometry := FPortal.WaylandGeometry;
        if Geometry = 0 then Result := lsDenied
        else if FPortalGeometry <> Geometry then
        begin
          FPortalGeometry := Geometry;
          Inc(FRevision);
          Inc(FSourceGeneration);
          FDamageChainValid := False;
        end;
      end;
    end;
    {$ENDIF}
    {$IFDEF DARWIN}
    // Upstream probe detects console/user transitions but does not prove that
    // the screen is unlocked. Report that limitation to the remote host.
    FGuardDiagnostic := 'macOS does not expose the lock state; the host must check the ' +
      'local session and confirm it (TLdSharing.VerifyDesktop)';
    State := FMac.MacSessionState(Id);
    if (State in [2, 3, 4]) or ((Id <> '') and (FSessionIdentity <> '') and
      (Id <> FSessionIdentity)) then
      Result := lsDenied;
    if (Id <> '') and (FSessionIdentity = '') then
      FSessionIdentity := Id;
    if (FMac.MacCaptureState = 2) or (FCanCapture and not FMac.PermissionGranted) then Result := lsDenied
    else if (Result <> lsDenied) and (FMac.MacCaptureState = 0) then Result := lsSuspended;
    {$ENDIF}
    if (Result in [lsOk, lsUnsupported]) and (FGuardStatus = lsSuspended) then
    begin
      FTopologyChecked := 0;
      FDamageChainValid := False;
      Inc(FRevision);
      Inc(FSourceGeneration);
      {$IFDEF WINDOWS}
      if FDxgi <> nil then FDxgi.CloseDxgi;
      FDxgiGeneration := 0;
      {$ENDIF}
    end;
    if (Result = lsOk) and not FDisableSessionGuard then
      FGuardVerified := True;
    if (Result = lsUnsupported) and FGuardVerified then
      Result := lsDenied;
    if (Result in [lsOk, lsUnsupported]) and ((FTopologyChecked = 0) or
      (NowMs - FTopologyChecked >= 250)) then
    begin
      FTopologyChecked := NowMs;
      if not CheckTopology then
      begin
        FGuardDiagnostic := 'Display identity/topology changed or is unavailable';
        Result := lsDenied;
      end;
    end;
    {$IFDEF LINUX}
    if (FName = 'x11') and (FSessionX11Generation <> 0) and
      (X11SessionGeneration <> FSessionX11Generation) then
    begin
      FGuardDiagnostic := 'Captured X11 connection changed';
      Result := lsDenied;
    end;
    {$ENDIF}
  except
    on E: Exception do
    begin
      FGuardDiagnostic := E.ClassName + ': ' + E.Message;
      Result := lsFailed;
    end;
  end;
  FGuardStatus := Result;
  if not (Result in [lsOk, lsUnsupported, lsSuspended]) then
    FGuardLost := True;
end;

constructor TLdNativeCapture.Create(const O: TLdCaptureOptions; NeedCapture: Boolean);
var
  Reason: string;
  Ok: Boolean;
  PortalCursorMode: Integer;
begin
  inherited Create;
  if not ValidCaptureOptions(O) then raise ELazDesk.Create('Invalid capture configuration');
  if O.Isolated then raise ELazDesk.Create('Isolated helper must be opened through the worker');
  FName := LowerCase(O.Backend);
  FRevision := 1;
  FSourceGeneration := 1;
  FRevocation := O.Revocation;
  FRate := O.FPS;
  if (O.MaxWidth < 0) or (O.MaxWidth > LDMaxSide) or
     (O.MaxHeight < 0) or (O.MaxHeight > LDMaxSide) then
    raise ELazDesk.Create('Invalid native output size');
  FMaxW := O.MaxWidth;
  FMaxH := O.MaxHeight;
  if FMaxW = 0 then FMaxW := LDMaxSide;
  if FMaxH = 0 then FMaxH := LDMaxSide;
  FRegion := O.Region;
  FCursorMode := O.CursorMode; FFastScaling:=O.FastScaling;
  if (FRevocation <> nil) and FRevocation.Revoked(Reason) then
    raise ELazDesk.Create('Desktop access revoked before startup');
  {$IFDEF WINDOWS}
  FAutoFallback := FName = 'auto';
  {$ENDIF}
  FInput := O.AllowInput;
  FCanCapture := NeedCapture;
  FDisableSessionGuard := O.DisableSessionGuard;
  FAllowUnverifiedGuard := O.AllowUnverifiedGuard;
  {$IFNDEF LINUX}
  if FDisableSessionGuard then
    raise ELazDesk.Create('Disabling the OS session guard is supported only on Linux');
  {$ENDIF}
  if (O.FPS < 1) or (O.FPS > 60) or (O.Monitor < 0) then
    raise ELazDesk.Create('Invalid native options');
  {$IFNDEF WINDOWS}
  // Only global input selection remains exclusive. View-only capture contexts
  // own their buffers and can coexist without changing another source.
  if O.AllowInput then
  begin
    EnterCriticalSection(Guard);
    try
      if Leased then raise ELazDesk.Create('Native interactive desktop already leased');
      Leased := True;
      FLeased := True;
    finally
      LeaveCriticalSection(Guard);
    end;
  end;
  {$ENDIF}
  if (FRegion.X <> 0) or (FRegion.Y <> 0) or (FRegion.W <> 0) or (FRegion.H <> 0) then
  begin
    if (FRegion.X < 0) or (FRegion.Y < 0) or (FRegion.W <= 0) or (FRegion.H <= 0) then
      raise ELazDesk.Create('Invalid native region');
    if O.AllowInput then
      raise ELazDesk.Create('Native region capture is viewing-only');
  end;
  Reason := 'Unsupported native backend';
  Ok := False;
  {$IFDEF WINDOWS}
  // Each capture has its own handles and monitor geometry. Native input is
  // still exclusive because every context shares the physical desktop.
  if (FName = 'auto') and (FRegion.W <> 0) and (O.Monitor=0) then FName := 'gdi';
  if FName = 'auto' then
  begin
    if NeedCapture then
    begin
      FDxgi := TKvmDxgiCapture.Create;
      if FDxgi.CheckDxgi(Reason) then
        FName := 'dxgi'
      else
      begin
        FFallback := Reason;
        FreeAndNil(FDxgi);
      end;
    end;
    if FName = 'auto' then
      FName := 'gdi';
  end;
  if FName = 'gdi' then
  begin
    if NeedCapture then begin FGdi := TKvmGdiCapture.Create; FGdi.FastScaling:=FFastScaling; end;
    Ok := True;
  end
  else if FName = 'dxgi' then
  begin
    if FDxgi = nil then
      FDxgi := TKvmDxgiCapture.Create;
    Ok := FDxgi.CheckDxgi(Reason);
    if Ok then begin FDxgi.SetRegion(FRegion); FDxgi.FastScaling:=FFastScaling; end;
  end;
  {$ENDIF}
  {$IFDEF LINUX}
  if FName = 'auto' then
  begin
    if LowerCase(GetEnvironmentVariable('XDG_SESSION_TYPE')) = 'wayland' then
      FName := 'wayland'
    else
      FName := 'x11';
  end;
  if FName = 'x11' then
  begin
    EnterCriticalSection(Guard);
    try
      Inc(X11LeaseCount);
      FX11Leased := True;
    finally
      LeaveCriticalSection(Guard);
    end;
    FStarted := True;
    FX11 := TKvmX11Capture.Create; FX11.FastScaling:=FFastScaling;
    Ok := CheckX11Display(Reason);
    FX11.SetSeparateCursor((FCursorMode in [ncmHidden,ncmSeparate]) or
      ((FCursorMode=ncmAuto) and O.SeparateCursor));
  end
  else if FName = 'wayland' then
  begin
    if (O.Monitor <> 0) or (O.ExpectedNativeID <> 0) then
      raise ELazDesk.Create('Wayland monitor selection belongs to the portal');
    FStarted := True;
    FPortal := TKvmWaylandCapture.Create;
    PortalCursorMode:=2;
    if FCursorMode=ncmHidden then PortalCursorMode:=1
    else if FCursorMode=ncmSeparate then PortalCursorMode:=4;
    if O.PortalMultiple and (PortalCursorMode=4) then
      raise ELazDesk.Create('Multiple portal streams require hidden or embedded cursor');
    Ok := FPortal.OpenWayland(O.AllowInput, O.FPS, Reason, O.Revocation,
      O.PortalMultiple,PortalCursorMode,FRegion,FFastScaling);
  end;
  if Ok and FInput and (FName = 'x11') then
    FInput := CheckX11Control(Reason);
  {$ENDIF}
  {$IFDEF DARWIN}
  if FName = 'auto' then
    FName := 'sck';
  if FName = 'sck' then
  begin
    if FFastScaling then raise ELazDesk.Create('ScreenCaptureKit controls its native scaling filter');
    FStarted := True;
    FMac := TKvmMacCapture.Create(O.Revocation);
    FMac.SetMacCaptureFPS(O.FPS);
    if FCursorMode=ncmSeparate then raise ELazDesk.Create('ScreenCaptureKit does not expose a public separate cursor shape');
    FMac.ConfigureSource(FRegion,FCursorMode<>ncmHidden);
    if NeedCapture then
      Ok := FMac.CheckMacCapture(Reason)
    else
      Ok := True;
  end;
  if Ok and FInput then
    FInput := CheckMacControl(Reason);
  {$ENDIF}
  if not Ok then
    raise ELazDesk.Create(Reason);
  if O.PortalMultiple and (FName<>'wayland') then
    raise ELazDesk.Create('PortalMultiple is only supported by Wayland');
  if (FCursorMode=ncmEmbedded) and ((FName='gdi') or (FName='dxgi')) then
    raise ELazDesk.Create('This Windows backend cannot guarantee a natively embedded cursor; use auto or separate');
  if (FRegion.W<>0) and (FName='dxgi') and (O.Monitor=0) then
    raise ELazDesk.Create('DXGI ROI requires one physical monitor');
  FStarted := True;
  if FName <> 'wayland' then
  begin
    FTopology := EnumerateMonitors;
    if (O.Monitor >= Length(FTopology)) or (FTopology[O.Monitor].Bounds.W < 1) or
      (FTopology[O.Monitor].Bounds.H < 1) then
      raise ELazDesk.Create('Monitor not found or invalid');
    FSelectedMonitor := FTopology[O.Monitor];
    if (O.ExpectedNativeID <> 0) and (O.ExpectedNativeID <> QWord(FSelectedMonitor.NativeID)) then
      raise ELazDesk.Create('Selected display identity does not match configuration');
    if (FRegion.W <> 0) and not ValidRect(FRegion,FSelectedMonitor.Bounds.W,FSelectedMonitor.Bounds.H) then
      raise ELazDesk.Create('Native region outside authorized source');
    {$IFNDEF WINDOWS}
    if FInput then
    begin
      if not ConfigureMonitor(O.Monitor, Reason) then raise ELazDesk.Create(Reason);
      if not SameMonitor(FSelectedMonitor, CaptureMonitor) then
        raise ELazDesk.Create('Monitor changed during initialization');
    end;
    {$ENDIF}
  end;
  {$IFDEF LINUX}
  InitLoginGuard;
  {$ENDIF}
  if not (CheckAccess in [lsOk, lsUnsupported]) then
    if FGuardDiagnostic <> '' then
      raise ELazDesk.Create('Interactive desktop unavailable: ' + FGuardDiagnostic)
    else
      raise ELazDesk.Create('Interactive desktop unavailable');
end;

destructor TLdNativeCapture.Destroy;
begin
  Close;
  inherited Destroy;
end;

function TLdNativeCapture.CursorHidden: Boolean;
begin
  Result := FCursorMode=ncmHidden;
end;

function TLdNativeCapture.CursorUnverifiedAllowed: Boolean;
begin
  Result:=FAllowUnverifiedGuard;
end;

function TLdNativeCapture.Backend: string;
begin
  Result := FName;
end;

function TLdNativeCapture.SelectedMonitor(out Monitor: TKvmMonitor): Boolean;
begin
  Monitor := FSelectedMonitor;
  if FRegion.W <> 0 then
  begin
    Inc(Monitor.Bounds.X,FRegion.X);
    Inc(Monitor.Bounds.Y,FRegion.Y);
    Monitor.Bounds.W := FRegion.W;
    Monitor.Bounds.H := FRegion.H;
    Monitor.PixelW := FRegion.W;
    Monitor.PixelH := FRegion.H;
  end;
  Result := not FClosed and FStarted and (FName <> 'wayland');
end;

function TLdNativeCapture.DescribeLayout(const Info: TLdFrameInfo;
  out Layout: TLdDisplayLayout): TLdStatus;
var
  I, First, Last, N: Integer;
  M: TKvmMonitor;
  D: TLdDisplay;
  Area: TLdRect;
begin
  Layout := SurfaceLayout(Info.Width, Info.Height);
  if FClosed or not FCanCapture then
    Exit(lsClosed);
  // The portal only authorizes its own surface. Never enumerate or advertise
  // other screens from an unrelated X11 connection under Wayland.
  if FName = 'wayland' then
  begin
    {$IFDEF LINUX}
    Layout := FPortal.Layout;
    Layout.Items := Copy(Layout.Items);
    if not ValidDisplayLayout(Layout) or (Layout.Width<>Info.Width) or
      (Layout.Height<>Info.Height) then Exit(lsAgain);
    {$ENDIF}
    Exit(lsOk);
  end;
  if Length(FTopology) = 0 then
    Exit(lsUnsupported);
  if not SelectedMonitor(M) then Exit(lsDenied);
  Layout.Bounds.X := M.Bounds.X;
  Layout.Bounds.Y := M.Bounds.Y;
  Layout.Bounds.W := M.Bounds.W;
  Layout.Bounds.H := M.Bounds.H;
  if FRegion.W <> 0 then
    Exit(lsOk);  // isolated region, not a physical monitor layout
  if (M.NativeID = 0) and (FName <> 'sck') then
  begin
    // Windows/X11 index zero is the virtual desktop, not a physical screen.
    First := 1;
    Last := High(FTopology);
  end
  else
  begin
    // A single authorized monitor (including ScreenCaptureKit on macOS).
    First := -1;
    Last := -1;
  end;
  for I := First to Last do
  begin
    if I < 0 then
      M := FSelectedMonitor
    else
      M := FTopology[I];
    D := Default(TLdDisplay);
    D.Id := M.NativeID;
    D.Name := M.Name;
    if (D.Name = '') or (Length(D.Name) > LDMaxDisplayName) then
      D.Name := 'Display ' + IntToStr(I + 1);
    D.Bounds.X := M.Bounds.X;
    D.Bounds.Y := M.Bounds.Y;
    D.Bounds.W := M.Bounds.W;
    D.Bounds.H := M.Bounds.H;
    D.PixelWidth := M.PixelW;
    D.PixelHeight := M.PixelH;
    N := Length(Layout.Items);
    if N >= LDMaxDisplays then
      Break;
    SetLength(Layout.Items, N + 1);
    Layout.Items[N] := D;
    if not DisplayArea(Layout, N, Area) then
    begin
      // Cannot establish an exact crop inside the authorized source.
      Layout := SurfaceLayout(Info.Width, Info.Height);
      Exit(lsOk);
    end;
  end;
  if not ValidDisplayLayout(Layout) then
    Layout := SurfaceLayout(Info.Width, Info.Height);
  Result := lsOk;
end;

function TLdNativeCapture.Capabilities: TLdCapabilities;
begin
  Result := [];
  if FClosed or not FStarted or FGuardLost then
    Exit;
  if FCanCapture then
    Result := Result + [capCapture, capMultiInstance];
  if FName <> 'wayland' then
    Include(Result, capMonitorSelection);
  if (FName = 'wayland') or (FName = 'sck') then
    Include(Result, capPermissionPrompt);
  if FInput and ((FGuardStatus = lsOk) or (FAllowUnverifiedGuard and (FGuardStatus = lsUnsupported))) then
    Result := Result + [capMouse, capKeyboard];
  {$IFDEF LINUX}
  if ((FName = 'wayland') and (FCursorMode in [ncmAuto,ncmEmbedded])) or
    ((FX11 <> nil) and FX11.CursorEmbedded and (FCursorMode<>ncmHidden)) then
    Include(Result, capCursorEmbedded);
  {$ENDIF}
  {$IFDEF WINDOWS}
  if FCanCapture then
    Include(Result, capMultiInstance);
  if (FDxgi <> nil) and FDxgi.DxgiCursorEmbedded then
    Include(Result, capCursorEmbedded);
  {$ENDIF}
  {$IFDEF DARWIN}
  if (FName = 'sck') and (FCursorMode<>ncmHidden) then
    Include(Result, capCursorEmbedded);
  {$ENDIF}
end;

function TLdNativeCapture.Next(out Frame: TLdFrame): TLdStatus;
var
  R: TRgbFrame;
  Ok: Boolean;
  CaptureRevision: QWord;
  PreviousValid: Boolean;
  M: TKvmMonitor;
  NativeStatus: TLdStatus;
  {$IFDEF LINUX}NativeSeq, Geometry: QWord;{$ENDIF}
  {$IFDEF DARWIN}NativeSeq: QWord;{$ENDIF}
begin
  Frame := Default(TLdFrame);
  if FClosed then
    Exit(lsClosed);
  if not FCanCapture then
    Exit(lsUnsupported);
  case CheckAccess of
    lsOk: ;
    lsUnsupported: if not FAllowUnverifiedGuard then Exit(lsUnsupported);
    lsSuspended: Exit(lsSuspended);
  else Exit(lsDenied);
  end;
  CaptureRevision := FRevision;
  PreviousValid := FDamageChainValid and (FDamageRevision = FRevision);
  FDamageChainValid := False;  // failure or a discarded acquisition breaks the chain
  FDamage := Default(TLdFrameDamage);
  Ok := False;
  NativeStatus := lsAgain;
  FNewNativeImage := True;
  FProtectedMasked := False;
  FNativeTimeNs := 0;
  M := FSelectedMonitor;
  if (FRegion.W<>0) and (FName<>'wayland') then
  begin
    if not ValidRect(FRegion,M.Bounds.W,M.Bounds.H) then Exit(lsDenied);
    Inc(M.Bounds.X,FRegion.X);
    Inc(M.Bounds.Y,FRegion.Y);
    M.Bounds.W := FRegion.W;
    M.Bounds.H := FRegion.H;
    M.PixelW := FRegion.W;
    M.PixelH := FRegion.H;
  end;
  try
    {$IFDEF WINDOWS}
    if FDxgi <> nil then
    begin
      Ok := FDxgi.CaptureDxgi(FSelectedMonitor, FMaxW, FMaxH, R);
      if FDxgi.ContextGeneration <> FDxgiGeneration then
      begin
        if FDxgiGeneration <> 0 then
        begin
          Inc(FSourceGeneration);
          Inc(FRevision);
          PreviousValid := False;
        end;
        FDxgiGeneration := FDxgi.ContextGeneration;
      end;
      if Ok then
      begin
        FNativeTimeNs := FDxgi.NativeTimeNs;
        FProtectedMasked := FDxgi.ProtectedMasked;
        FNewNativeImage := FDxgi.Changed;
      end;
      if not Ok and FAutoFallback and FDxgi.FallbackAllowed then
      begin
        // The automatic backend may fall back within the SAME authorized
        // desktop. An explicitly requested DXGI backend is never replaced.
        // Access loss during a protected desktop transition is temporary.
        FGuardChecked := 0;
        case CheckAccess of
          lsOk, lsUnsupported: ;
          lsSuspended: Exit(lsSuspended);
        else Exit(lsDenied);
        end;
        FFallback := 'DXGI capture failed: ' + FDxgi.LastError;
        FreeAndNil(FDxgi);
        FGdi := TKvmGdiCapture.Create; FGdi.FastScaling:=FFastScaling;
        FName := 'gdi';
        Inc(FRevision);
        Inc(FSourceGeneration);
        Exit(lsAgain);  // discard failed capture; next request uses GDI
      end;
      if not Ok then
      begin
        case FDxgi.LastStatus of
          -4: NativeStatus := lsDenied;
          -3: NativeStatus := lsUnsupported;
          -1: NativeStatus := lsFailed;
          -2: begin
            NativeStatus := lsAgain;
            FDamageChainValid := False;
          end;
        end;
      end;
    end
    else if FGdi <> nil then
    begin
      Ok := FGdi.CaptureDesktopRgb(M, FMaxW, FMaxH, R);
      if Ok then
      begin
        FNewNativeImage := (FGdiLast.Width <> R.Width) or (FGdiLast.Height <> R.Height) or
          (FGdiLast.RGB <> R.RGB);
        if not FNewNativeImage then R := FGdiLast;
        FGdiLast := R;
      end
      else
      begin
        FGdiLast := Default(TRgbFrame);
        NativeStatus := lsFailed;
      end;
    end;
    {$ENDIF}
    {$IFDEF LINUX}
    if FName = 'wayland' then
    begin
      if (FPortal = nil) or not FPortal.WaylandAlive then
        Exit(lsDenied);
      NativeStatus := FPortal.CaptureWaylandSample(FMaxW,FMaxH,R,NativeSeq,Geometry,
        FNativeTimeNs,FNewNativeImage);
      Ok := NativeStatus = lsOk;
      if Ok and (Geometry <> FPortalGeometry) then
      begin
        FGuardChecked := 0;
        CheckAccess;
        Exit(lsAgain);
      end;
      if NativeStatus = lsSuspended then
      begin
        // Portal stream pause is independent from logind authorization.
        FDamageChainValid := False;
        Exit(lsSuspended);
      end;
    end
    else if FName = 'x11' then
    begin
      Ok := FX11.CaptureRegionRgb(M, FMaxW, FMaxH, R);
      if Ok then FNewNativeImage := FX11.LastChanged
      else NativeStatus := lsFailed;
    end;
    {$ENDIF}
    {$IFDEF DARWIN}
    if FName = 'sck' then
    begin
      NativeStatus := FMac.CaptureSample(FSelectedMonitor,FMaxW,FMaxH,R,NativeSeq,FNativeTimeNs,FNewNativeImage);
      Ok := NativeStatus = lsOk;
    end;
    {$ENDIF}
    {$IFDEF WINDOWS}
    FGuardChecked := 0;
    {$ENDIF}
    {$IFDEF LINUX}
    // The inherited X11 capture can refresh the selected monitor itself.
    // Reconcile it with the guarded topology before publishing any pixels.
    if (FName = 'x11') and FInput and not SameMonitor(CaptureMonitor, FSelectedMonitor) then
    begin
      FGuardChecked := 0;
      FTopologyChecked := 0;
    end;
    {$ENDIF}
    {$IFDEF LINUX}
    if (FName = 'wayland') and (FPortal.WaylandGeometry <> FPortalGeometry) then FGuardChecked := 0;
    {$ENDIF}
    case CheckAccess of
      lsOk: ;
      lsUnsupported: if not FAllowUnverifiedGuard then Exit(lsUnsupported);
      lsSuspended: Exit(lsSuspended);
    else Exit(lsDenied);
    end;
    if CaptureRevision <> FRevision then
      Exit(lsAgain);  // geometry/backend changed while the frame was acquired
    if not Ok then
      Exit(NativeStatus);
    if (FCursorMode in [ncmHidden,ncmSeparate]) and (capCursorEmbedded in Capabilities) then
      Exit(lsUnsupported);
    {$IFDEF WINDOWS}
    if PreviousValid and (FDxgi <> nil) and (FSeq <> 0) then
    begin
      FDamage := FDxgi.LastDamage;
      FNewNativeImage := FDamage.Kind <> dkUnchanged;
      if FDamage.Kind in [dkRegions, dkUnchanged] then
        FDamage.BaseSequence := FSeq;
    end;
    {$ENDIF}
    if PreviousValid and not FNewNativeImage and (FSeq <> 0) then
    begin
      FDamage.Kind := dkUnchanged;
      FDamage.BaseSequence := FSeq;
    end;
    Inc(FSeq);
    Frame.Info.Width := R.Width;
    Frame.Info.Height := R.Height;
    Frame.Info.Stride := R.Width * 3;
    Frame.Info.Format := pfRGB24;
    if R.Order = kpoBGR then
      Frame.Info.Format := pfBGR24;
    Frame.Info.Sequence := FSeq;
    Frame.Pixels:=R.RGB;
    if PreviousValid and (FDamage.Kind=dkUnknown) then
      FDamage:=CompareCaptureDamage(FPreviousFrame,Frame);
    if PreviousValid and (FDamage.Kind=dkUnchanged) then FNewNativeImage:=False;
    if FNewNativeImage or (FNativeSequence = 0) then
    begin
      Inc(FNativeSequence);
      FLastImageMs := GetTickCount64;
    end;
    {$IFDEF LINUX}
    if FName = 'wayland' then FNativeSequence := NativeSeq;
    {$ENDIF}
    {$IFDEF DARWIN}
    if FName = 'sck' then FNativeSequence := NativeSeq;
    {$ENDIF}
    Frame.Info.TimeMs := FLastImageMs;
    Frame.Pixels := R.RGB;
    if not ValidFrame(Frame) then
    begin
      Frame := Default(TLdFrame);
      Exit(lsInvalid);
    end;
    // Native DXGI metadata is exact only on an uninterrupted producer chain.
    // Other CPU paths compare immutable output pixels instead of trusting
    // advisory compositor damage which may omit skipped intermediate frames.
    FPreviousFrame:=Frame;
    FDamageRevision := FRevision;
    FDamageChainValid := True;
    Result := lsOk;
  except
    Frame := Default(TLdFrame);
    Result := lsFailed;
  end;
end;

function TLdNativeCapture.NextSample(out Sample: TLdCaptureSample): TLdStatus;
begin
  Sample := Default(TLdCaptureSample);
  Result := Next(Sample.Frame);
  if Result <> lsOk then Exit;
  Result := DescribeLayout(Sample.Frame.Info, Sample.Layout);
  if Result <> lsOk then
  begin
    Sample := Default(TLdCaptureSample);
    Exit;
  end;
  Sample.DesktopRevision := FRevision;
  Sample.SourceGeneration := FSourceGeneration;
  Sample.NativeSequence := FNativeSequence;
  Sample.NativeTimeNs := FNativeTimeNs;
  Sample.NewNativeImage := FNewNativeImage;
  Sample.ProtectedMasked := FProtectedMasked;
  Inc(FObserved); if FNewNativeImage then Inc(FConverted);
  // A virtual GDI/X11 desktop is one capture surface; do not manufacture
  // per-monitor measurements from the combined image.
  SetLength(Sample.Sources,1);
  Sample.Sources[0].DisplayId:=FSelectedMonitor.NativeID;
  Sample.Sources[0].Width:=Sample.Frame.Info.Width;
  Sample.Sources[0].Height:=Sample.Frame.Info.Height;
  Sample.Sources[0].Observations:=FObserved;
  Sample.Sources[0].Converted:=FConverted;
  Sample.Sources[0].NativeTimeNs:=FNativeTimeNs;
  {$IFDEF WINDOWS}
  if FDxgi<>nil then Sample.Sources:=FDxgi.SourceStats;
  {$ENDIF}
  Sample.PublishedAtMs := GetTickCount64;
  DescribeDamage(Sample.Frame.Info,Sample.Damage);
  {$IFDEF LINUX}
  if FPortal<>nil then
  begin
    Sample.Sources:=FPortal.SourceStats;
    Sample.NativeDamageCount:=FPortal.LastDamageCount;
    Sample.NativeDamageKnown:=Sample.NativeDamageCount>=0;
    if FCursorMode=ncmSeparate then
    begin
      Sample.CursorSampled:=True;
      Sample.Cursor:=FPortal.LastCursor;
    end;
  end;
  {$ENDIF}
  {$IFDEF DARWIN}
  if FMac<>nil then
  begin
    Sample.NativeDamageCount:=FMac.LastDamageCount;
    Sample.NativeDamageKnown:=Sample.NativeDamageCount>=0;
  end;
  {$ENDIF}
end;

function TLdNativeCapture.SetActivity(FPS: Integer): TLdStatus;
begin
  if FClosed then Exit(lsClosed);
  if not (FPS in [0..60]) then Exit(lsInvalid);
  if FPS = FRate then Exit(lsOk);
  FRate := FPS;
  if FPS = 0 then
  begin
    FPreviousFrame:=Default(TLdFrame);
    FDamageChainValid := False;
    Inc(FSourceGeneration);
    {$IFDEF WINDOWS}
    if FDxgi <> nil then FDxgi.CloseDxgi;
      FDxgiGeneration := 0;
    if FGdi <> nil then FGdi.CloseCapture;
    FGdiLast := Default(TRgbFrame);
    {$ENDIF}
    {$IFDEF LINUX}
    if FX11 <> nil then FX11.CloseCapture;
    if FPortal <> nil then FPortal.PauseWayland;
    {$ENDIF}
    {$IFDEF DARWIN}
    if FMac <> nil then FMac.CloseCapture;
    {$ENDIF}
  end
  else
  begin
    {$IFDEF LINUX}
    if FPortal <> nil then FPortal.SetWaylandRate(FPS);
    {$ENDIF}
    {$IFDEF DARWIN}
    if FMac <> nil then
    begin
      FMac.SetMacCaptureFPS(FPS);
      Inc(FSourceGeneration);
      FDamageChainValid := False;
    end;
    {$ENDIF}
  end;
  Result := lsOk;
end;

function TLdNativeCapture.SetCaptureSize(MaxWidth, MaxHeight: Integer): TLdStatus;
begin
  if FClosed then Exit(lsClosed);
  if (MaxWidth < 0) or (MaxWidth > LDMaxSide) or
     (MaxHeight < 0) or (MaxHeight > LDMaxSide) then Exit(lsInvalid);
  if MaxWidth = 0 then MaxWidth := LDMaxSide;
  if MaxHeight = 0 then MaxHeight := LDMaxSide;
  if (MaxWidth = FMaxW) and (MaxHeight = FMaxH) then Exit(lsOk);
  FMaxW := MaxWidth;
  FMaxH := MaxHeight;
  FPreviousFrame:=Default(TLdFrame);
  FDamageChainValid := False;
  {$IFDEF WINDOWS}
  FGdiLast := Default(TRgbFrame);
  {$ENDIF}
  Inc(FRevision);
  Inc(FSourceGeneration);
  Result := lsOk;
end;

function TLdNativeCapture.DescribeDamage(const Info: TLdFrameInfo; out Damage: TLdFrameDamage): TLdStatus;
begin
  Damage := Default(TLdFrameDamage);
  if FClosed or not FDamageChainValid or (Info.Sequence <> FSeq) or
    (FDamageRevision <> FRevision) then
      Exit(lsAgain);
  if ValidDamage(FDamage, Info) then
  begin
    Damage := FDamage;
    Damage.Areas := Copy(Damage.Areas);
  end;
  Result := lsOk;
end;

procedure TLdNativeCapture.Close;
begin
  if FClosed then
    Exit;
  FClosed := True;
  FPreviousFrame:=Default(TLdFrame);
  try
    {$IFDEF WINDOWS}
    FreeAndNil(FDxgi);
    FreeAndNil(FGdi);
    FGdiLast := Default(TRgbFrame);
    {$ENDIF}
    {$IFDEF LINUX}
    FreeAndNil(FPortal);
    FreeAndNil(FX11);
    if FX11Leased then
    begin
      EnterCriticalSection(Guard);
      try
        FX11Leased := False;
        Dec(X11LeaseCount);
        if X11LeaseCount = 0 then CloseX11Session;
      finally
        LeaveCriticalSection(Guard);
      end;
    end;
    {$ENDIF}
    {$IFDEF DARWIN}
    FreeAndNil(FMac);
    {$ENDIF}
  finally
    {$IFDEF LINUX}
    FreeAndNil(FX11Guard);
    if (FSessionHandle <> nil) and Assigned(FSessionClose) then
      FSessionClose(FSessionHandle);
    FSessionHandle := nil;
    if FSessionLib <> NilHandle then
      UnloadLibrary(FSessionLib);
    FSessionLib := NilHandle;
    {$ENDIF}
    if FLeased then
    begin
      EnterCriticalSection(Guard);
      try
        Leased := False;
        FLeased := False;
      finally
        LeaveCriticalSection(Guard);
      end;
    end;
  end;
end;

{$IFDEF LINUX}
function TLdNativeCapture.PortalCapture: TKvmWaylandCapture;
begin
  Result := FPortal;
end;
{$ENDIF}

constructor TLdNativeInput.Create(const C: ILdNativeDesktop);
begin
  inherited Create;
  if (C = nil) or not (capKeyboard in C.Capabilities) then
    raise ELazDesk.Create('Native input denied or unavailable');
  {$IFDEF WINDOWS}
  if not Supports(C, ILdNativeMonitor, FMonitor) then
    raise ELazDesk.Create('Native monitor required');
  {$ENDIF}
  EnterCriticalSection(Guard);
  try
    if InputLeased then
      raise ELazDesk.Create('Native input already leased');
    InputLeased := True;
    FLeased := True;
  finally
    LeaveCriticalSection(Guard);
  end;
  FDesktop := C;
  {$IFDEF LINUX}
  FAltGr := TLdAltGrState.Create;
  if C.Backend = 'wayland' then
    if not Supports(C, ILdNativePortal, FPortalContext) then
      raise ELazDesk.Create('Missing portal context');
  {$ENDIF}
end;

destructor TLdNativeInput.Destroy;
begin
  ReleaseAll;
  {$IFDEF LINUX}
  FAltGr.Free;
  FPortalContext := nil;
  {$ENDIF}
  FDesktop := nil;
  if FLeased then
  begin
    EnterCriticalSection(Guard);
    try
      InputLeased := False;
      FLeased := False;
    finally
      LeaveCriticalSection(Guard);
    end;
  end;
  inherited Destroy;
end;

procedure TLdNativeInput.NativeEvent(const E: TLdInputEvent);
var
  A: Byte;
  G: ILdDesktopGuard;
  {$IFDEF WINDOWS}
  M: TKvmMonitor;
  {$ENDIF}
begin
  if FDesktop = nil then
    raise ELazDesk.Create('No capture context');
  if Supports(FDesktop, ILdDesktopGuard, G) and not DesktopAccessAllowed(G, True) then
    raise ELazDesk.Create('Desktop access revoked');
  {$IFDEF WINDOWS}
  if not WindowsDesktopAccess then
    raise ELazDesk.Create('Desktop access revoked');
  {$ENDIF}
  A := 0;
  if E.Kind = ikButton then
    if E.Down then
      A := 1
    else
      A := 2;
  {$IFDEF LINUX}
  if FDesktop.Backend = 'wayland' then
  begin
    case E.Kind of
      ikMove, ikButton:
        FPortalContext.PortalCapture.WaylandMouse(A, Byte(E.Code), E.X, E.Y);
      ikKey:
        FPortalContext.PortalCapture.WaylandKey(E.Down, Word(E.Code));
      ikText:
        FPortalContext.PortalCapture.WaylandText(E.Code);
      ikWheel:
        FPortalContext.PortalCapture.WaylandWheel(E.Wheel, E.Code = 1);
    end;
    Exit;
  end;
  {$ENDIF}
  {$IF DEFINED(WINDOWS) OR DEFINED(LINUX) OR DEFINED(DARWIN)}
  case E.Kind of
    ikMove, ikButton:
      {$IFDEF WINDOWS}
      begin
        if not FMonitor.SelectedMonitor(M) then
          raise ELazDesk.Create('Monitor unavailable');
        InjectMouseAtBounds(A, Byte(E.Code), E.X, E.Y, M.Bounds, FMouseState);
      end;
      {$ELSE}
      InjectMouse(A, Byte(E.Code), E.X, E.Y);
    {$ENDIF}
    ikKey:
      InjectKey(E.Down, Word(E.Code));
    ikText:
      InjectText(E.Code);
    ikWheel:
      InjectWheel(E.Wheel, E.Code = 1);
  end;
  {$ELSE}
  raise ELazDesk.Create('Unsupported platform');
  {$ENDIF}
end;

// X11 already suspends modifiers using the actual XKB key state. Other
// backends suspend only modifiers that this session itself injected, so
// Unicode text is not interpreted as a Ctrl/Alt shortcut at the destination.
procedure TLdNativeInput.NativeText(const E: TLdInputEvent);
const
  ModifierKeys: array[0..10] of Byte = ($10, $11, $12, $5b, $5c,
    $a0, $a1, $a2, $a3, $a4, $a5);
var
  I: Integer;
  M: TLdInputEvent;
  Released: array[0..High(ModifierKeys)] of Boolean;
begin
  {$IFDEF LINUX}
  if FDesktop.Backend = 'x11' then
  begin
    NativeEvent(E);
    Exit;
  end;
  {$ENDIF}
  FillChar(Released, SizeOf(Released), 0);
  M := Default(TLdInputEvent);
  M.Kind := ikKey;
  try
    for I := Low(ModifierKeys) to High(ModifierKeys) do
      if FKeys[ModifierKeys[I]] then
      begin
        M.Code := ModifierKeys[I];
        NativeEvent(M);
        Released[I] := True;
      end;
    NativeEvent(E);
  finally
    M.Down := True;
    for I := High(ModifierKeys) downto Low(ModifierKeys) do
      if Released[I] then
      begin
        M.Code := ModifierKeys[I];
        NativeEvent(M);
      end;
  end;
end;

procedure TLdNativeInput.PhysicalKey(Key: Word; Down: Boolean);
var
  Event: TLdInputEvent;
begin
  Event := Default(TLdInputEvent);
  Event.Kind := ikKey;
  Event.Code := Key;
  Event.Down := Down;
  // Mark before attempting a down: a failed native call may be partial.
  if Down then
    FKeys[Key] := True;
  NativeEvent(Event);
  FKeys[Key] := Down;
end;

function TLdNativeInput.Inject(const E: TLdInputEvent): TLdStatus;
begin
  if not ValidInput(E) then
    Exit(lsInvalid);
  if (FDesktop = nil) or not (capKeyboard in FDesktop.Capabilities) then
    Exit(lsDenied);
  // Do not start a new input sequence while a previous release is pending.
  if RetryRelease <> lsOk then
    Exit(lsAgain);
  if E.Kind in [ikMove, ikButton] then
  begin
    FX := E.X;
    FY := E.Y;
  end;
  if (E.Kind = ikButton) and E.Down then
    FButtons[E.Code] := True;
  try
    case E.Kind of
      ikText:
        NativeText(E);
      ikKey:
        {$IFDEF LINUX}
        FAltGr.Apply(Word(E.Code), E.Down, @PhysicalKey);
        {$ELSE}
        PhysicalKey(Word(E.Code), E.Down);
        {$ENDIF}
    else
      NativeEvent(E);
    end;
    if E.Kind = ikButton then
      FButtons[E.Code] := E.Down;
    Result := lsOk;
  except
    ReleaseAll;
    Result := lsFailed;
  end;
end;

procedure TLdNativeInput.ReleaseAll;
var
  E: TLdInputEvent;
  I: Integer;
begin
  {$IFDEF LINUX}
  if FAltGr <> nil then
    FAltGr.Reset;
  {$ENDIF}
  if FDesktop = nil then
    Exit;
  FReleasePending := False;
  E := Default(TLdInputEvent);
  E.Kind := ikKey;
  for I := 1 to 255 do
    if FKeys[I] then
    begin
      E.Code := I;
      try
        NativeEvent(E);
        FKeys[I] := False;
      except
        FReleasePending := True;
      end;
    end;
  E.Kind := ikButton;
  E.X := FX;
  E.Y := FY;
  for I := 1 to 3 do
    if FButtons[I] then
    begin
      E.Code := I;
      try
        NativeEvent(E);
        FButtons[I] := False;
      except
        FReleasePending := True;
      end;
    end;
end;

function TLdNativeInput.RetryRelease: TLdStatus;
begin
  if FReleasePending then
    ReleaseAll;
  if FReleasePending then
    Result := lsAgain
  else
    Result := lsOk;
end;

function TLdNativeDisplays.Displays(out Items: TLdDisplays): TLdStatus;
var
  A: TKvmMonitors;
  I: Integer;
begin
  Items := nil;
  A := EnumerateMonitors;
  if Length(A) = 0 then
    Exit(lsUnsupported);
  SetLength(Items, Length(A));
  for I := 0 to High(A) do
  begin
    Items[I].Id := A[I].NativeID;
    Items[I].Name := A[I].Name;
    Items[I].Bounds.X := A[I].Bounds.X;
    Items[I].Bounds.Y := A[I].Bounds.Y;
    Items[I].Bounds.W := A[I].Bounds.W;
    Items[I].Bounds.H := A[I].Bounds.H;
    Items[I].PixelWidth := A[I].PixelW;
    Items[I].PixelHeight := A[I].PixelH;
  end;
  Result := lsOk;
end;

function ClipStatus(S: TKvmClipResult): TLdStatus;
begin
  case S of
    crOk:
      Result := lsOk;
    crSkip, crBusy, crUnchanged, crNoText:
      Result := lsAgain;
    crDenied:
      Result := lsDenied;
    crUnsupported:
      Result := lsUnsupported;
    crTooLarge, crInvalid:
      Result := lsInvalid;
  else
    Result := lsFailed;
  end;
end;

constructor TLdNativeClip.Create;
begin
  inherited Create;
  FBackend := CreateClipboardBackend;
  if (FBackend = nil) or not FBackend.Ready then
    raise ELazDesk.Create('Native clipboard unavailable');
end;

destructor TLdNativeClip.Destroy;
begin
  FBackend.Free;
  inherited Destroy;
end;

procedure TLdNativeClip.Pump;
begin
  FBackend.Pump;
end;

procedure TLdNativeClip.CancelRead;
begin
  FBackend.CancelRead;
end;

function TLdNativeClip.ReadText(out Text: RawByteString): TLdStatus;
begin
  Result := ClipStatus(FBackend.ReadText(Text));
  if (Result = lsOk) and not ValidText(Text) then
    Result := lsInvalid;
  if Result <> lsOk then
    Text := '';
end;

function TLdNativeClip.WriteText(const Text: RawByteString): TLdStatus;
begin
  if not ValidText(Text) then
    Exit(lsInvalid);
  Result := ClipStatus(FBackend.WriteText(Text));
end;

constructor TLdNativeCursor.Create(const Desktop: ILdDesktopContext);
begin
  inherited Create;
  if Desktop = nil then
    raise ELazDesk.Create('Missing desktop');
  FDesktop := Desktop;
  Supports(Desktop, ILdNativeMonitor, FMonitor);
  {$IFDEF WINDOWS}
  FReader := TKvmWinCursorReader.Create;
  {$ENDIF}
end;

destructor TLdNativeCursor.Destroy;
begin
  {$IFDEF WINDOWS}
  FReader.Free;
  {$ENDIF}
  inherited Destroy;
end;

function TLdNativeCursor.ReadCursor(out Cursor: TLdCursor): TLdStatus;
var
  G: ILdDesktopGuard;
  Policy: ILdNativeCursorPolicy;
  {$IF DEFINED(WINDOWS) OR DEFINED(LINUX)}
  M: TKvmMonitor;
  Shape: TKvmCursorShape;
  {$ENDIF}
  {$IFDEF LINUX}
  D: Pointer;
  Portal: ILdNativePortal;
  {$ENDIF}
begin
  Cursor := Default(TLdCursor);
  Supports(FDesktop,ILdNativeCursorPolicy,Policy);
  if Supports(FDesktop, ILdDesktopGuard, G) and
    not DesktopAccessAllowed(G,(Policy<>nil) and Policy.CursorUnverifiedAllowed) then
    Exit(lsDenied);
  if FDesktop.Capabilities = [] then
    Exit(lsClosed);
  if Supports(FDesktop,ILdNativeCursorPolicy,Policy) and Policy.CursorHidden then
  begin
    Cursor.VisibilityKnown := True;
    Exit(lsOk);
  end;
  if capCursorEmbedded in FDesktop.Capabilities then
  begin
    Cursor.VisibilityKnown := True;
    Exit(lsOk);
  end;
  if FDesktop.Backend = 'wayland' then
  begin
    {$IFDEF LINUX}
    if Supports(FDesktop,ILdNativePortal,Portal) and Portal.PortalCapture.WaylandAlive then
    begin Cursor:=Portal.PortalCapture.LastCursor; Exit(lsOk); end;
    {$ENDIF}
    Exit(lsUnsupported);
  end;
  {$IF DEFINED(WINDOWS) OR DEFINED(LINUX)}
  if (FMonitor = nil) or not FMonitor.SelectedMonitor(M) then
    Exit(lsUnsupported);
  {$IFDEF WINDOWS}
  Cursor.Visible := FReader.Read(M.Bounds, Cursor.X, Cursor.Y, Shape);
  {$ENDIF}
  {$IFDEF LINUX}
  D := LockX11;
  try
    if (D = nil) or not ReadX11Cursor(D, M, Cursor.X, Cursor.Y, Cursor.Visible, Shape) then
      Exit(lsUnsupported);
  finally
    UnlockX11;
  end;
  {$ENDIF}
  Cursor.VisibilityKnown := True;
  Cursor.PositionKnown := Cursor.Visible;
  if Cursor.Visible then
  begin
    Cursor.Width := Shape.Width;
    Cursor.Height := Shape.Height;
    Cursor.HotX := Shape.HotX;
    Cursor.HotY := Shape.HotY;
    Cursor.ShapeRevision := Shape.Revision;
    Cursor.PremultipliedBGRA := Shape.Pixels;
  end;
  {$ENDIF}
  Result := lsOk;
end;

function CreateNativeCursor(const Desktop: ILdDesktopContext): ILdCursorProvider;
begin
  Result := TLdNativeCursor.Create(Desktop);
end;

function CreateNativeDesktop(const Options: TLdCaptureOptions; NeedCapture: Boolean):
  ILdNativeDesktop;
begin
  Result := TLdNativeCapture.Create(Options, NeedCapture);
end;

function CreateNativeCapture(const Options: TLdCaptureOptions): ILdCapture;
begin
  if Options.Isolated then
    Result:=CreateNativeDesktopWorker(Options,False,Options.AllowUnverifiedGuard)
  else
    Result := TLdNativeCapture.Create(Options, True);
end;

function CreateNativeCapture(const Desktop: ILdNativeDesktop): ILdCapture;
begin
  if (Desktop = nil) or not (capCapture in Desktop.Capabilities) or not Supports(Desktop,
    ILdCapture, Result) then
    raise ELazDesk.Create('Context cannot capture');
end;

function CreateNativeInput(const Desktop: ILdNativeDesktop): ILdInputInjector;
begin
  Result := TLdNativeInput.Create(Desktop);
end;

function CreateNativeInput(const Capture: ILdCapture): ILdInputInjector;
var
  D: ILdNativeDesktop;
begin
  if not Supports(Capture, ILdNativeDesktop, D) then
    raise ELazDesk.Create('Expected native desktop context');
  Result := CreateNativeInput(D);
end;

function CreateNativeDisplays: ILdDisplayProvider;
begin
  Result := TLdNativeDisplays.Create;
end;

function CreateNativeClipboard: ILdClipboard;
begin
  Result := TLdNativeClip.Create;
end;

procedure NativeWorkerFactory(const Options: TLdCaptureOptions;
  NeedClipboard: Boolean; out Services: TLdDesktopServices);
var
  Desktop: ILdNativeDesktop;
begin
  Services := Default(TLdDesktopServices);
  if Options.Isolated then
  begin
    if NeedClipboard or Options.AllowInput then raise ELazDesk.Create('Isolated capture is view-only');
    Services.Capture:=CreateIsolatedCapture(Options);
    Supports(Services.Capture,ILdCursorProvider,Services.Cursor);
    Exit;
  end;
  Desktop := CreateNativeDesktop(Options);
  Services.Capture := CreateNativeCapture(Desktop);
  Services.Cursor := CreateNativeCursor(Desktop);
  if Options.AllowInput then
    Services.Input := CreateNativeInput(Desktop);
  if NeedClipboard then
    Services.Clipboard := CreateNativeClipboard;
end;

procedure RunNativeCaptureHelper;
begin
  RunIsolatedHelper(@NativeWorkerFactory);
end;

function CreateNativeDesktopWorker(const Options: TLdCaptureOptions;
  NeedClipboard, AllowUnverified: Boolean): ILdCapture;
var
  Name: string;
  O: TLdCaptureOptions;
begin
  Name := LowerCase(Options.Backend);
  {$IFDEF WINDOWS}
  if (Name <> 'auto') and (Name <> 'gdi') and (Name <> 'dxgi') then
    raise ELazDesk.Create('Native desktop worker requires GDI or DXGI');
  {$ELSE}
    {$IFDEF LINUX}
    if (Name <> 'auto') and (Name <> 'x11') and (Name <> 'wayland') then
      raise ELazDesk.Create('Native desktop worker requires X11 or Wayland');
    {$ELSE}
    {$IFDEF DARWIN}
    if (Name <> 'auto') and (Name <> 'sck') then
      raise ELazDesk.Create('Native desktop worker requires ScreenCaptureKit');
    {$ELSE}
    raise ELazDesk.Create('Native desktop worker is not available on this platform');
    {$ENDIF}
    {$ENDIF}
  {$ENDIF}
  O := Options;
  O.AllowUnverifiedGuard := AllowUnverified;
  Result := CreateDesktopWorker(O, @NativeWorkerFactory,
    NeedClipboard, AllowUnverified, True);
end;

function CreateNativeDesktopServices(const Options: TLdCaptureOptions;
  NeedClipboard, Worker, AllowUnverified: Boolean): TLdDesktopServices;
begin
  Result := Default(TLdDesktopServices);
  try
    if Worker then
    begin
      Result.Capture := CreateNativeDesktopWorker(Options, NeedClipboard, AllowUnverified);
      if Options.AllowInput and not Supports(Result.Capture, ILdInputInjector, Result.Input) then
        raise ELazDesk.Create('Native worker input unavailable');
      if NeedClipboard and not Supports(Result.Capture, ILdClipboard, Result.Clipboard) then
        raise ELazDesk.Create('Native worker clipboard unavailable');
      if Options.SeparateCursor and not Supports(Result.Capture, ILdCursorProvider, Result.Cursor) then
        raise ELazDesk.Create('Native worker cursor unavailable');
    end
    else
    begin
      NativeWorkerFactory(Options, NeedClipboard, Result);
      if not Options.SeparateCursor then
        Result.Cursor := nil;
    end;
  except
    Result.Input := nil;
    Result.Cursor := nil;
    Result.Clipboard := nil;
    if Result.Capture <> nil then
      Result.Capture.Close;
    Result.Capture := nil;
    raise;
  end;
end;

procedure OpenDefaultDesktop(const Options: TLdCaptureOptions;
  NeedClipboard: Boolean; out Services: TLdDesktopServices);
var
  Worker: Boolean;
begin
  Worker := False;
  {$IFDEF WINDOWS}
  Worker := True;
  {$ENDIF}
  {$IFDEF LINUX}
  // The portal creates its own GLib context. Keep all calls, including
  // shutdown and logind checks, on the same thread.
  Worker := True;
  {$ENDIF}
  {$IFDEF DARWIN}
  Worker := True;
  {$ENDIF}
  Services := CreateNativeDesktopServices(Options, NeedClipboard, Worker, Options.AllowUnverifiedGuard);
end;

function NativeFactory(const O: TLdCaptureOptions): ILdCapture;
begin
  Result := CreateNativeCapture(O);
end;

initialization
  InitCriticalSection(Guard);
  RegisterDesktopFactory(@OpenDefaultDesktop);
  RegisterCapture('auto', @NativeFactory);
  {$IFDEF WINDOWS}
  RegisterCapture('gdi', @NativeFactory);
  RegisterCapture('dxgi', @NativeFactory);
  {$ENDIF}
  {$IFDEF LINUX}
  RegisterCapture('x11', @NativeFactory);
  RegisterCapture('wayland', @NativeFactory);
  {$ENDIF}
  {$IFDEF DARWIN}
  RegisterCapture('sck', @NativeFactory);
  {$ENDIF}

finalization
  DoneCriticalSection(Guard);
end.

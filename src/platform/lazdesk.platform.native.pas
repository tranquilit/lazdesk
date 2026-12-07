unit lazdesk.platform.native;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  lazdesk.core,
  lazdesk.capture,
  lazdesk.capture.displays,
  lazdesk.input,
  lazdesk.clipboard,
  lazdesk.desktop,
  lazdesk.cursor,
  lazdesk.desktop.worker;

// Windows capture handles are instance-owned. Linux/macOS native adapters
// still use a process-exclusive lease; physical input is exclusive.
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
/// Windows GDI/DXGI: open a physical display by its current enumerated identity.
// Independent read-only sources can coexist; no full-desktop capture is opened.
// Other platforms remain unsupported until their native lifetime is isolated.
function OpenNativeDisplayCapture(const Options: TLdCaptureOptions; DisplayID: QWord;
  out Source: ILdCapture; out Diagnostic: string): TLdStatus;
/// Open a set of independent read-only Windows display sources. Configure
// its active IDs through ILdDisplayCaptureSet. No virtual desktop fallback.
function CreateNativeDisplayCaptureSet(const Options: TLdCaptureOptions;
  const IDs: TLdDisplayIDs): ILdCapture;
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
/// Opt-in: Windows GDI/DXGI and X11. The proxy also exposes guard, cursor,
// input and clipboard interfaces; native handles never leave the worker.
function CreateNativeDesktopWorker(const Options: TLdCaptureOptions;
  NeedClipboard, AllowUnverified: Boolean): ILdCapture;

/// Build the capture and optional services in one authorized native context.
// Worker=True keeps the thread-affine services inside the existing proxy.
function CreateNativeDesktopServices(const Options: TLdCaptureOptions;
  NeedClipboard, Worker, AllowUnverified: Boolean): TLdDesktopServices;

implementation

uses
  SysUtils,
  kvm_frame,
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
  TLdNativeDisplayFactory = class(TInterfacedObject, ILdDisplayCaptureFactory)
  private
    FOptions: TLdCaptureOptions;
  public
    constructor Create(const Options: TLdCaptureOptions);
    function OpenDisplay(ID: QWord; out Source: ILdCapture): TLdStatus;
  end;
  ILdNativeMonitor = interface
    ['{46392810-1467-44A3-A3C1-FAD164401205}']
    function SelectedMonitor(out Monitor: TKvmMonitor):
      Boolean;
  end;
  {$IFDEF LINUX}
  TLdSessionPoll = function(Handle: Pointer; Identity: PAnsiChar;
    Capacity: csize_t; Detail: PAnsiChar; DetailCapacity: csize_t): CInt; cdecl;
  TLdSessionClose = procedure(Handle: Pointer); cdecl;
  {$ENDIF}
  TLdNativeCapture = class(TInterfacedObject, ILdCapture, ILdNativeDesktop, ILdDesktopGuard,
    ILdDesktopGuardDiagnostics, ILdDesktopAccessDetails, ILdDesktopRevision, ILdNativeMonitor, ILdCaptureLayout, ILdCaptureDamage)
  private
    FName: string;
    FSeq, FRevision, FDamageRevision: QWord;
    FDamage: TLdFrameDamage;
    FDamageChainValid: Boolean;
    FLeased, FClosed, FInput, FStarted, FCanCapture: Boolean;
    FGuardLost, FDisableSessionGuard: Boolean;
    FGuardDiagnostic: string;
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
    FDxgi: TKvmDxgiCapture;
    {$ENDIF}
    {$IFDEF LINUX}
    FSessionLib: TLibHandle;
    FSessionHandle: Pointer;
    FSessionX11Generation: QWord;
    FSessionPoll: TLdSessionPoll;
    FSessionClose: TLdSessionClose;
    procedure InitLoginGuard;
    function LoginGuard: TLdStatus;
    {$ENDIF}
    function CheckTopology: Boolean;
  public
    constructor Create(const O: TLdCaptureOptions; NeedCapture: Boolean);
    destructor Destroy; override;
    function Backend: string;
    function Capabilities: TLdCapabilities;
    function Next(out Frame: TLdFrame): TLdStatus;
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

function WindowsDesktopAccess(out Diagnostic: string; out ErrorCode: DWORD): Boolean; overload;
var
  H: THandle;
  Buf: Pointer;
  N, SessionId: DWORD;
  IsConsole: Boolean;
begin
  Result := False;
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
    Diagnostic := 'OpenInputDesktop failed: ' + IntToStr(ErrorCode);
    Exit;
  end;
  try
    Result := DesktopName(H, 'Default');
    if not Result then
      Diagnostic := 'Input desktop is not Default';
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
begin
  Result := WindowsDesktopAccess(Diagnostic, Code);
end;
{$ENDIF}
{$IFDEF LINUX}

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
  if FSessionHandle = nil then
    Exit(lsUnsupported);

  FillChar(B, SizeOf(B), 0);
  FillChar(Detail, SizeOf(Detail), 0);
  State := FSessionPoll(FSessionHandle, @B[0], SizeOf(B),
    @Detail[0], SizeOf(Detail));
  Id := string(PAnsiChar(@B[0]));
  FGuardDiagnostic := string(PAnsiChar(@Detail[0]));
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
    2, 3, 4:
      Result := lsDenied;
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
  {$IFDEF DARWIN}
  // The ScreenCaptureKit bridge may recreate an asynchronous stream. Keep
  // the existing conservative topology policy until that path is tested.
  Exit(not Changed);
  {$ENDIF}
  {$IFDEF LINUX}
  if not SameMonitor(CaptureMonitor, A[SelectedIndex]) then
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
    if FGdi <> nil then
      FGdi.CloseCapture;
    {$ENDIF}
    {$IFDEF LINUX}
    if FName = 'x11' then
      kvm_capture_x11.CloseCapture;
    {$ENDIF}
    FTopology := A;
    FSelectedMonitor := A[SelectedIndex];
    Inc(FRevision);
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
  Result.NativeCheckedAt := FGuardNativeChecked;
  Result.NativeCheckKnown := FGuardNativeChecked <> 0;
  Result.NativeError := FGuardNativeError;
  Result.Revoked := FGuardLost or FClosed;
end;

function TLdNativeCapture.CheckAccess: TLdStatus;
var
  NowMs: QWord;
  {$IFDEF DARWIN}
  Id: string;
  State: Integer;
  {$ENDIF}
begin
  if FClosed or not FStarted then
    Exit(lsClosed);
  if FGuardLost then
    Exit(lsDenied);
  NowMs := GetTickCount64;
  if (FGuardChecked <> 0) and (NowMs - FGuardChecked < 100) then
    Exit(FGuardStatus);
  FGuardChecked := NowMs;
  FGuardNativeChecked := NowMs;
  FGuardNativeError := 0;
  Result := lsUnsupported;
  try
    {$IFDEF WINDOWS}
    if WindowsDesktopAccess(FGuardDiagnostic, FGuardNativeError) then
      Result := lsOk
    else
      Result := lsDenied;
    {$ENDIF}
    {$IFDEF LINUX}
    Result := LoginGuard;
    if (FName = 'wayland') and not WaylandAlive then
      Result := lsDenied;
    {$ENDIF}
    {$IFDEF DARWIN}
    // Upstream probe detects console/user transitions but does not prove that
    // the screen is unlocked. Report that limitation to the remote host.
    State := MacSessionState(Id);
    if (State in [2, 3, 4]) or ((Id <> '') and (FSessionIdentity <> '') and
      (Id <> FSessionIdentity)) then
      Result := lsDenied;
    if (Id <> '') and (FSessionIdentity = '') then
      FSessionIdentity := Id;
    {$ENDIF}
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
  if not (Result in [lsOk, lsUnsupported]) then
    FGuardLost := True;
end;

constructor TLdNativeCapture.Create(const O: TLdCaptureOptions; NeedCapture: Boolean);
var
  Reason: string;
  Ok: Boolean;
begin
  inherited Create;
  FName := LowerCase(O.Backend);
  FRevision := 1;
  {$IFDEF WINDOWS}
  FAutoFallback := FName = 'auto';
  {$ENDIF}
  FInput := O.AllowInput;
  FCanCapture := NeedCapture;
  FDisableSessionGuard := O.DisableSessionGuard;
  {$IFNDEF LINUX}
  if FDisableSessionGuard then
    raise ELazDesk.Create('Disabling the OS session guard is supported only on Linux');
  {$ENDIF}
  if (O.FPS < 1) or (O.FPS > 60) or (O.Monitor < 0) then
    raise ELazDesk.Create('Invalid native options');
  {$IFNDEF WINDOWS}
  EnterCriticalSection(Guard);
  try
    if Leased then
      raise ELazDesk.Create('Legacy native capture already leased');
    Leased := True;
    FLeased := True;
  finally
    LeaveCriticalSection(Guard);
  end;
  {$ENDIF}
  Reason := 'Unsupported native backend';
  Ok := False;
  {$IFDEF WINDOWS}
  // Each capture has its own handles and monitor geometry. Native input is
  // still exclusive because every context shares the physical desktop.
  if FName = 'auto' then
  begin
    if NeedCapture then
    begin
      FDxgi := TKvmDxgiCapture.Create;
      if FDxgi.CheckDxgi(Reason) then
        FName := 'dxgi'
      else
        FreeAndNil(FDxgi);
    end;
    if FName = 'auto' then
      FName := 'gdi';
  end;
  if FName = 'gdi' then
  begin
    if NeedCapture then
      FGdi := TKvmGdiCapture.Create;
    Ok := True;
  end
  else if FName = 'dxgi' then
  begin
    if FDxgi = nil then
      FDxgi := TKvmDxgiCapture.Create;
    Ok := FDxgi.CheckDxgi(Reason);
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
    FStarted := True;
    Ok := CheckX11Display(Reason);
    SetSeparateCursor(O.SeparateCursor);
  end
  else if FName = 'wayland' then
  begin
    if O.Monitor <> 0 then
      raise ELazDesk.Create('Wayland monitor selection belongs to the portal');
    FStarted := True;
    Ok := OpenWayland(O.AllowInput, O.FPS, Reason);
  end;
  if Ok and FInput and (FName = 'x11') then
    FInput := CheckX11Control(Reason);
  {$ENDIF}
  {$IFDEF DARWIN}
  if FName = 'auto' then
    FName := 'sck';
  if FName = 'sck' then
  begin
    FStarted := True;
    SetMacCaptureFPS(O.FPS);
    if NeedCapture then
      Ok := CheckMacCapture(Reason)
    else
      Ok := True;
  end;
  if Ok and FInput then
    FInput := CheckMacControl(Reason);
  {$ENDIF}
  if not Ok then
    raise ELazDesk.Create(Reason);
  FStarted := True;
  if FName <> 'wayland' then
  begin
    FTopology := EnumerateMonitors;
    if (O.Monitor >= Length(FTopology)) or (FTopology[O.Monitor].Bounds.W < 1) or
      (FTopology[O.Monitor].Bounds.H < 1) then
      raise ELazDesk.Create('Monitor not found or invalid');
    FSelectedMonitor := FTopology[O.Monitor];
    {$IFNDEF WINDOWS}
    if not ConfigureMonitor(O.Monitor, Reason) then
      raise ELazDesk.Create(Reason);
    if not SameMonitor(FSelectedMonitor, CaptureMonitor) then
      raise ELazDesk.Create('Monitor changed during initialization');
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

function TLdNativeCapture.Backend: string;
begin
  Result := FName;
end;

function TLdNativeCapture.SelectedMonitor(out Monitor: TKvmMonitor): Boolean;
begin
  Monitor := FSelectedMonitor;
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
    Exit(lsOk);
  if Length(FTopology) = 0 then
    Exit(lsUnsupported);
  M := FSelectedMonitor;
  Layout.Bounds.X := M.Bounds.X;
  Layout.Bounds.Y := M.Bounds.Y;
  Layout.Bounds.W := M.Bounds.W;
  Layout.Bounds.H := M.Bounds.H;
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
    Include(Result, capCapture);
  if FName <> 'wayland' then
    Include(Result, capMonitorSelection);
  if (FName = 'wayland') or (FName = 'sck') then
    Include(Result, capPermissionPrompt);
  if FInput then
    Result := Result + [capMouse, capKeyboard];
  {$IFDEF LINUX}
  if (FName = 'wayland') or ((FName = 'x11') and CursorEmbedded) then
    Include(Result, capCursorEmbedded);
  {$ENDIF}
  {$IFDEF WINDOWS}
  if FCanCapture then
    Include(Result, capMultiInstance);
  if (FDxgi <> nil) and FDxgi.DxgiCursorEmbedded then
    Include(Result, capCursorEmbedded);
  {$ENDIF}
  {$IFDEF DARWIN}
  if FName = 'sck' then
    Include(Result, capCursorEmbedded);
  {$ENDIF}
end;

function TLdNativeCapture.Next(out Frame: TLdFrame): TLdStatus;
var
  R: TRgbFrame;
  Ok: Boolean;
  CaptureRevision: QWord;
  PreviousValid: Boolean;
begin
  Frame := Default(TLdFrame);
  if FClosed then
    Exit(lsClosed);
  if not FCanCapture then
    Exit(lsUnsupported);
  if not (CheckAccess in [lsOk, lsUnsupported]) then
    Exit(lsDenied);
  CaptureRevision := FRevision;
  PreviousValid := FDamageChainValid and (FDamageRevision = FRevision);
  FDamageChainValid := False;  // failure or a discarded acquisition breaks the chain
  FDamage := Default(TLdFrameDamage);
  Ok := False;
  try
    {$IFDEF WINDOWS}
    if FDxgi <> nil then
    begin
      Ok := FDxgi.CaptureDxgi(FSelectedMonitor, LDMaxSide, LDMaxSide, R);
      if not Ok and FAutoFallback and FDxgi.LastCaptureFailed then
      begin
        // The automatic backend may fall back within the SAME authorized
        // desktop. An explicitly requested DXGI backend is never replaced.
        FreeAndNil(FDxgi);
        FGdi := TKvmGdiCapture.Create;
        FName := 'gdi';
        Inc(FRevision);
        FGuardChecked := 0;
        if not (CheckAccess in [lsOk, lsUnsupported]) then
          Exit(lsDenied);
        Exit(lsAgain);  // discard failed capture; next request uses GDI
      end;
    end
    else if FGdi <> nil then
      Ok := FGdi.CaptureDesktopRgb(FSelectedMonitor, LDMaxSide, LDMaxSide, R);
    {$ENDIF}
    {$IFDEF LINUX}
    if FName = 'wayland' then
    begin
      if not WaylandAlive then
        Exit(lsDenied);
      Ok := CaptureWayland(LDMaxSide, LDMaxSide, R);
    end
    else if FName = 'x11' then
      Ok := kvm_capture_x11.CaptureDesktopRgb(LDMaxSide, LDMaxSide, R);
    {$ENDIF}
    {$IFDEF DARWIN}
    if FName = 'sck' then
      Ok := kvm_capture_mac.CaptureDesktopRgb(LDMaxSide, LDMaxSide, R);
    {$ENDIF}
    {$IFDEF WINDOWS}
    FGuardChecked := 0;
    {$ENDIF}
    {$IFDEF LINUX}
    // The inherited X11 capture can refresh the selected monitor itself.
    // Reconcile it with the guarded topology before publishing any pixels.
    if (FName = 'x11') and not SameMonitor(CaptureMonitor, FSelectedMonitor) then
    begin
      FGuardChecked := 0;
      FTopologyChecked := 0;
    end;
    {$ENDIF}
    if not (CheckAccess in [lsOk, lsUnsupported]) then
      Exit(lsDenied);
    if CaptureRevision <> FRevision then
      Exit(lsAgain);  // geometry/backend changed while the frame was acquired
    if not Ok then
      Exit(lsAgain);
    {$IFDEF WINDOWS}
    if PreviousValid and (FDxgi <> nil) and (FSeq <> 0) then
    begin
      FDamage := FDxgi.LastDamage;
      if FDamage.Kind in [dkRegions, dkUnchanged] then
        FDamage.BaseSequence := FSeq;
    end;
    {$ENDIF}
    Inc(FSeq);
    Frame.Info.Width := R.Width;
    Frame.Info.Height := R.Height;
    Frame.Info.Stride := R.Width * 3;
    Frame.Info.Format := pfRGB24;
    if R.Order = kpoBGR then
      Frame.Info.Format := pfBGR24;
    Frame.Info.Sequence := FSeq;
    Frame.Info.TimeMs := GetTickCount64;
    Frame.Pixels := R.RGB;
    if not ValidFrame(Frame) then
    begin
      Frame := Default(TLdFrame);
      Exit(lsInvalid);
    end;
    FDamageRevision := FRevision;
    FDamageChainValid := True;
    Result := lsOk;
  except
    Frame := Default(TLdFrame);
    Result := lsFailed;
  end;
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
  try
    {$IFDEF WINDOWS}
    FreeAndNil(FDxgi);
    FreeAndNil(FGdi);
    {$ENDIF}
    if FStarted and FLeased then
    begin
      {$IFDEF LINUX}
      if FName = 'wayland' then
        CloseWayland
      else if FName = 'x11' then
      begin
        kvm_capture_x11.CloseCapture;
        CloseX11Session;
      end;
      {$ENDIF}
      {$IFDEF DARWIN}
      if FName = 'sck' then
        kvm_capture_mac.CloseCapture;
      {$ENDIF}
    end;
  finally
    {$IFDEF LINUX}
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
  {$ENDIF}
end;

destructor TLdNativeInput.Destroy;
begin
  ReleaseAll;
  {$IFDEF LINUX}
  FAltGr.Free;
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
        WaylandMouse(A, Byte(E.Code), E.X, E.Y);
      ikKey:
        WaylandKey(E.Down, Word(E.Code));
      ikText:
        WaylandText(E.Code);
      ikWheel:
        WaylandWheel(E.Wheel);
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
      InjectWheel(E.Wheel);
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
  {$IF DEFINED(WINDOWS) OR DEFINED(LINUX)}
  M: TKvmMonitor;
  Shape: TKvmCursorShape;
  {$ENDIF}
  {$IFDEF LINUX}
  D: Pointer;
  {$ENDIF}
begin
  Cursor := Default(TLdCursor);
  if Supports(FDesktop, ILdDesktopGuard, G) and not DesktopAccessAllowed(G, True) then
    Exit(lsDenied);
  if FDesktop.Capabilities = [] then
    Exit(lsClosed);
  if capCursorEmbedded in FDesktop.Capabilities then
  begin
    Cursor.VisibilityKnown := True;
    Exit(lsOk);
  end;
  if FDesktop.Backend = 'wayland' then
    Exit(lsUnsupported);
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
  Result := TLdNativeCapture.Create(Options, True);
end;

function CreateNativeCapture(const Desktop: ILdNativeDesktop): ILdCapture;
begin
  if (Desktop = nil) or not (capCapture in Desktop.Capabilities) or not Supports(Desktop,
    ILdCapture, Result) then
    raise ELazDesk.Create('Context cannot capture');
end;

function OpenNativeDisplayCapture(const Options: TLdCaptureOptions; DisplayID: QWord;
  out Source: ILdCapture; out Diagnostic: string): TLdStatus;
{$IFDEF WINDOWS}
var
  Monitors: TKvmMonitors;
  Selected: TKvmMonitor;
  I: Integer;
  O: TLdCaptureOptions;
  Candidate: ILdCapture;
  Identity: ILdNativeMonitor;
{$ENDIF}
begin
  Source := nil;
  Diagnostic := '';
  if (DisplayID = 0) or Options.AllowInput then
    Exit(lsInvalid);
  {$IFDEF WINDOWS}
  if not (SameText(Options.Backend, 'auto') or SameText(Options.Backend, 'gdi') or
    SameText(Options.Backend, 'dxgi')) then Exit(lsUnsupported);
  try
    Monitors := EnumerateMonitors;
    I := 1;  // index zero is the virtual desktop on Windows
    while (I < Length(Monitors)) and (Monitors[I].NativeID <> DisplayID) do
      Inc(I);
    if I >= Length(Monitors) then
      Exit(lsAgain);
    O := Options;
    O.Monitor := I;
    Candidate := CreateNativeCapture(O);
    // Re-enumeration during construction could reorder or replace the target.
    if not Supports(Candidate, ILdNativeMonitor, Identity) or not Identity.SelectedMonitor(Selected) or
      (Selected.Name <> Monitors[I].Name) or not SameMonitor(Selected, Monitors[I]) then
    begin
      Candidate.Close;
      Diagnostic := 'Display identity changed during open';
      Exit(lsAgain);
    end;
    Source := Candidate;
    Result := lsOk;
  except
    on E: Exception do
    begin
      try
        if Candidate <> nil then
          Candidate.Close;
      except
      end;
      Diagnostic := E.ClassName + ': ' + E.Message;
      Result := lsFailed;
    end;
  end;
  {$ELSE}
  Diagnostic := 'Independent native display sources currently require Windows';
  Result := lsUnsupported;
  {$ENDIF}
end;

constructor TLdNativeDisplayFactory.Create(const Options: TLdCaptureOptions);
begin
  inherited Create;
  FOptions := Options;
end;

function TLdNativeDisplayFactory.OpenDisplay(ID: QWord; out Source: ILdCapture): TLdStatus;
var
  Diagnostic: string;
begin
  Result := OpenNativeDisplayCapture(FOptions, ID, Source, Diagnostic);
end;

function CreateNativeDisplayCaptureSet(const Options: TLdCaptureOptions;
  const IDs: TLdDisplayIDs): ILdCapture;
var
  Factory: ILdDisplayCaptureFactory;
begin
  if Options.AllowInput then
    raise ELazDesk.Create('Display sets are read-only');
  Factory := TLdNativeDisplayFactory.Create(Options);
  Result := CreateDisplayCaptureSet(Factory, IDs);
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
  Desktop := CreateNativeDesktop(Options);
  Services.Capture := CreateNativeCapture(Desktop);
  Services.Cursor := CreateNativeCursor(Desktop);
  if Options.AllowInput then
    Services.Input := CreateNativeInput(Desktop);
  if NeedClipboard then
    Services.Clipboard := CreateNativeClipboard;
end;

function CreateNativeDesktopWorker(const Options: TLdCaptureOptions;
  NeedClipboard, AllowUnverified: Boolean): ILdCapture;
var
  Name: string;
begin
  Name := LowerCase(Options.Backend);
  {$IFDEF WINDOWS}
  if (Name <> 'auto') and (Name <> 'gdi') and (Name <> 'dxgi') then
    raise ELazDesk.Create('Native desktop worker requires GDI or DXGI');
  {$ELSE}
    {$IFDEF LINUX}
    if (Name = 'auto') and (LowerCase(GetEnvironmentVariable('XDG_SESSION_TYPE')) = 'wayland') then
      raise ELazDesk.Create('Wayland portal capture must use the synchronous native context');
    if (Name <> 'auto') and (Name <> 'x11') then
      raise ELazDesk.Create('Native desktop worker requires X11');
    {$ELSE}
    raise ELazDesk.Create('Native desktop worker is not available on this platform');
    {$ENDIF}
  {$ENDIF}
  Result := CreateDesktopWorker(Options, @NativeWorkerFactory,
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

function NativeFactory(const O: TLdCaptureOptions): ILdCapture;
begin
  Result := CreateNativeCapture(O);
end;

initialization
  InitCriticalSection(Guard);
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

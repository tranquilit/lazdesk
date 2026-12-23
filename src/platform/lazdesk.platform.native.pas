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

// Entry points of the native platform. Capture buffers and streams are
// instance-owned; physical input is exclusive. Call and destroy each service on
// the thread that created it.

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

/// Main loop of the isolated capture helper executable.
procedure RunNativeCaptureHelper;

implementation

uses
  SysUtils,
  kvm_capture_isolated,
  {$IFDEF WINDOWS}
  kvm_backend_windows,
  kvm_desktop_windows,
  {$ENDIF}
  {$IFDEF LINUX}
  kvm_backend_linux,
  {$ENDIF}
  {$IFDEF DARWIN}
  kvm_backend_mac,
  {$ENDIF}
  lazdesk.platform.capture,
  lazdesk.platform.input,
  lazdesk.platform.services;

{$IFDEF WINDOWS}
procedure ForwardWindowsSessionChange(const Signal: ILdDesktopRevocation;
  EventCode, EventSession: Cardinal);
begin
  kvm_desktop_windows.ForwardWindowsSessionChange(Signal, EventCode, EventSession);
end;
{$ENDIF}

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
    Result := CreateNativeDesktopWorker(Options, False, Options.AllowUnverifiedGuard)
  else
    Result := TLdNativeCapture.Create(Options, True);
end;

function CreateNativeCapture(const Desktop: ILdNativeDesktop): ILdCapture;
begin
  if (Desktop = nil) or not (capCapture in Desktop.Capabilities) or
    not Supports(Desktop, ILdCapture, Result) then
    raise ELazDesk.Create('Context cannot capture');
end;

function CreateNativeInput(const Desktop: ILdNativeDesktop): ILdInputInjector;
begin
  Result := TLdNativeInput.Create(Desktop);
end;

function CreateNativeInput(const Capture: ILdCapture): ILdInputInjector;
var
  Desktop: ILdNativeDesktop;
begin
  if not Supports(Capture, ILdNativeDesktop, Desktop) then
    raise ELazDesk.Create('Expected native desktop context');
  Result := CreateNativeInput(Desktop);
end;

function CreateNativeDisplays: ILdDisplayProvider;
begin
  Result := TLdNativeDisplays.Create;
end;

function CreateNativeClipboard: ILdClipboard;
begin
  Result := TLdNativeClipboard.Create;
end;

procedure OpenServices(const Desktop: ILdNativeDesktop; NeedInput, NeedClipboard,
  Parallel: Boolean; out Services: TLdDesktopServices);
begin
  Services := Default(TLdDesktopServices);
  Services.Capture := CreateNativeCapture(Desktop);
  Services.Cursor := CreateNativeCursor(Desktop);
  if Parallel then
  begin
    Services.Interaction := TLdNativeInteraction.Create(Desktop, NeedInput);
    Exit;
  end;
  if NeedInput then
    Services.Input := CreateNativeInput(Desktop);
  if NeedClipboard then
    Services.Clipboard := CreateNativeClipboard;
end;

procedure NativeWorkerFactory(const Options: TLdCaptureOptions;
  NeedClipboard: Boolean; out Services: TLdDesktopServices);
begin
  Services := Default(TLdDesktopServices);
  if Options.Isolated then
  begin
    if NeedClipboard or Options.AllowInput then
      raise ELazDesk.Create('Isolated capture is view-only');
    Services.Capture := CreateIsolatedCapture(Options);
    Supports(Services.Capture, ILdCursorProvider, Services.Cursor);
    Exit;
  end;
  OpenServices(CreateNativeDesktop(Options), Options.AllowInput, NeedClipboard, False, Services);
end;

// The worker runs input and clipboard beside the capture when the system allows
// it. Portal and ScreenCaptureKit frames already arrive asynchronously, and the
// portal binds its input to the capture thread.
procedure ParallelWorkerFactory(const Options: TLdCaptureOptions;
  NeedClipboard: Boolean; out Services: TLdDesktopServices);
var
  Desktop: ILdNativeDesktop;
begin
  if Options.Isolated or not (Options.AllowInput or NeedClipboard) then
  begin
    NativeWorkerFactory(Options, NeedClipboard, Services);
    Exit;
  end;
  Desktop := CreateNativeDesktop(Options);
  OpenServices(Desktop, Options.AllowInput, NeedClipboard,
    SupportsInteraction(Desktop), Services);
end;

procedure RunNativeCaptureHelper;
begin
  RunIsolatedHelper(@NativeWorkerFactory);
end;

function CreateNativeDesktopWorker(const Options: TLdCaptureOptions;
  NeedClipboard, AllowUnverified: Boolean): ILdCapture;
var
  Name, Known: string;
  Found: Boolean;
  O: TLdCaptureOptions;
begin
  // Refuse an unknown name here rather than from the new thread.
  Name := LowerCase(Options.Backend);
  Found := Name = 'auto';
  for Known in NativeBackendNames do
    Found := Found or (Name = Known);
  if not Found then
    raise ELazDesk.Create('Native desktop worker does not support backend ' + Name);
  O := Options;
  O.AllowUnverifiedGuard := AllowUnverified;
  Result := CreateDesktopWorker(O, @ParallelWorkerFactory, NeedClipboard, AllowUnverified, True);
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

// Native services always run on their own thread: the portal in particular binds
// its GLib context, shutdown and session checks to one thread.
procedure OpenDefaultDesktop(const Options: TLdCaptureOptions;
  NeedClipboard: Boolean; out Services: TLdDesktopServices);
begin
  Services := CreateNativeDesktopServices(Options, NeedClipboard, True,
    Options.AllowUnverifiedGuard);
end;

function NativeFactory(const Options: TLdCaptureOptions): ILdCapture;
begin
  Result := CreateNativeCapture(Options);
end;

procedure RegisterNativePlatform;
var
  Name: string;
begin
  RegisterDesktopFactory(@OpenDefaultDesktop);
  RegisterCapture('auto', @NativeFactory);
  for Name in NativeBackendNames do
    RegisterCapture(Name, @NativeFactory);
end;

initialization
  RegisterNativePlatform;

end.

program test_x11;

{$mode objfpc}
{$H+}

uses
  cthreads,
  SysUtils,
  Dynlibs,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.desktop,
  lazdesk.platform.native,
  kvm_monitors,
  kvm_x11_session,
  kvm_cursor_x11,
  kvm_wire;

// Run against an isolated Xvfb display, not the user's desktop.
// No OS-session metadata or logind bridge is needed for this explicit test.
procedure TestDisabledSessionGuard;
var
  O: TLdCaptureOptions;
  Capture: ILdCapture;
  Guard: ILdDesktopGuard;
  Info: ILdDesktopGuardDiagnostics;
  Frame: TLdFrame;
  D: Pointer;
begin
  O := DefaultCaptureOptions;
  if O.DisableSessionGuard then
    raise Exception.Create('Session verification must be enabled by default');
  O.Backend := 'x11';
  O.DisableSessionGuard := True;
  Capture := CreateCapture(O);
  try
    if not Supports(Capture, ILdDesktopGuard, Guard) then
      raise Exception.Create('Native resource guard must remain assigned');
    if not Supports(Capture, ILdDesktopGuardDiagnostics, Info) then
      raise Exception.Create('Missing guard diagnostics');
    Require(Guard.CheckAccess, 'Explicit logind override');
    if Pos('explicitly disabled', Info.GuardDiagnostic) = 0 then
      raise Exception.Create('Missing override diagnostic');
    Require(Capture.Next(Frame), 'Capture with logind disabled');
    if not ValidFrame(Frame) then
      raise Exception.Create('Invalid capture frame');
  finally
    Capture.Close;
  end;
  if Guard.CheckAccess <> lsClosed then
    raise Exception.Create('Closed native capture must remain inaccessible');
  Info := nil;
  Guard := nil;
  Capture := nil;

  // Reopen the underlying display before any image buffers are allocated.
  // The override must not allow silently switching to another X11 connection.
  Capture := CreateCapture(O);
  try
    if not Supports(Capture, ILdDesktopGuard, Guard) then
      raise Exception.Create('Missing native guard');
    CloseX11Session;
    D := LockX11;
    try
      if D = nil then
        raise Exception.Create('Cannot reopen the isolated X11 display');
    finally
      UnlockX11;
    end;
    Sleep(300);  // guard status is cached for up to 100 ms
    if Guard.CheckAccess <> lsDenied then
      raise Exception.Create('Changed X11 connection must revoke the share');
    if Guard.CheckAccess <> lsDenied then
      raise Exception.Create('Native revocation must remain sticky');
  finally
    Capture.Close;
  end;
  WriteLn('PASS: explicit logind override retains X11 lifetime checks');
end;

// Exercise both dynamic extensions and repeated XCloseDisplay.
var
  Monitors: TKvmMonitors;
  Shape: TKvmCursorShape;
  D: Pointer;
  Randr, Fixes: TLibHandle;
  X, Y: Word;
  Visible: Boolean;
  PreviousGeneration: QWord;
  I: Integer;
begin
  PreviousGeneration := 0;
  for I := 1 to 3 do
  begin
    Monitors := EnumerateMonitors;
    if Length(Monitors) = 0 then
      raise Exception.Create('No X11 display available');
    D := LockX11;
    try
      if D = nil then
        raise Exception.Create('Cannot open X11 display');
      if X11SessionGeneration <= PreviousGeneration then
        raise Exception.Create('Display generation did not advance');
      PreviousGeneration := X11SessionGeneration;
      Randr := X11ExtensionLibrary('libXrandr.so.2');
      Fixes := X11ExtensionLibrary('libXfixes.so.3');
      if (Randr = NilHandle) or (Fixes = NilHandle) then
        raise Exception.Create('RandR and XFixes are required for this test');
      if X11ExtensionLibrary('libXrandr.so.2') <> Randr then
        raise Exception.Create('Extension library was not cached');
      if not ReadX11Cursor(D, Monitors[0], X, Y, Visible, Shape) then
        raise Exception.Create('XFixes cursor query failed');
    finally
      UnlockX11;
    end;
    CloseX11Session;
    CloseX11Session;  // idempotent close
  end;
  WriteLn('PASS: XRandR/XFixes survive XCloseDisplay and reopen');
  TestDisabledSessionGuard;
end.

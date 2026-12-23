unit kvm_desktop_windows;

{$mode objfpc}
{$H+}
{$B-}

// Verification of the interactive Windows session and input desktop.

interface

uses
  lazdesk.core,
  lazdesk.desktop,
  lazdesk.platform.backend;

type
  /// Accepts only the active session showing its unlocked default desktop.
  TLdWindowsSessionProbe = class(TLdSessionProbe)
  public
    function Poll(Verified: Boolean; out Diagnostic: string;
      out NativeError: Cardinal): TLdStatus; override;
  end;

/// Forward wParam/lParam from WM_WTSSESSION_CHANGE after the host has registered
// its window. Does not register, start RPC services or replace the native guard.
procedure ForwardWindowsSessionChange(const Signal: ILdDesktopRevocation;
  EventCode, EventSession: Cardinal);

implementation

uses
  SysUtils,
  Windows;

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

function WindowsDesktopAccess(out Diagnostic: string; out ErrorCode: DWORD;
  out Temporary: Boolean): Boolean;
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

function TLdWindowsSessionProbe.Poll(Verified: Boolean; out Diagnostic: string;
  out NativeError: Cardinal): TLdStatus;
var
  Temporary: Boolean;
begin
  if WindowsDesktopAccess(Diagnostic, NativeError, Temporary) then
    Result := lsOk
  else if Temporary and Verified then
    Result := lsSuspended
  else
    Result := lsDenied;
end;

end.

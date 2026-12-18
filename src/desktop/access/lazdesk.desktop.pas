unit lazdesk.desktop;

{$mode objfpc}
{$H+}

interface

uses
  SysUtils,
  lazdesk.core;

type
  /// A context describes resources/authorization, not a capture or injector.
  // Optional independent guard. lsDenied/lsClosed are terminal for a remote share;
  // lsUnsupported means that the host must explicitly accept incomplete verification.
  ILdDesktopGuard = interface
    ['{92F40177-6248-4107-A464-E7CEDB5FCA6F}']
    /// Return the current authorization status of the underlying desktop context.
    function CheckAccess: TLdStatus;
  end;

  /// Optional diagnostics for an unavailable guard. No credentials are exposed.
  ILdDesktopGuardDiagnostics = interface
    ['{D820E4C3-6CB1-4446-A50F-34752345C560}']
    /// Return the guard's last diagnostic without acquiring another frame.
    function GuardDiagnostic: string;
  end;

  /// Classification of the desktop access check result.
  TLdDesktopAccessReason = (darNone, darDenied, darClosed, darUnavailable,
    darNativeError);

  /// Authorization status and diagnostic, with query and native-check timestamps when known.
  TLdDesktopAccessInfo = record
    Status: TLdStatus;
    Reason: TLdDesktopAccessReason;
    Diagnostic, BackendFallback: string;
    CheckedAt: QWord;  // time of the public query
    NativeCheckedAt: QWord;  // time of last actual native verification
    NativeError: Cardinal;
    NativeCheckKnown, Revoked: Boolean;
  end;

  /// Poll once per owner Step. IsCurrent never requests work.
  ILdDesktopPoll = interface
    ['{0E65A40C-880A-4E5C-9C3D-3023419B86DB}']
    function PollAccess: TLdStatus;
    function IsCurrent: Boolean;
  end;

  /// Nonblocking metadata from the last check; never starts another check.
  ILdDesktopAccessDetails = interface
    ['{7BC1612E-3EDB-4F47-B00B-85C38C225BC8}']
    /// Read the available native access-check metadata.
    function AccessDetails: TLdDesktopAccessInfo;
  end;

  /// Optional monotone geometry revision of the SAME authorized desktop.
  // Read only on the context owner thread, after CheckAccess. A changed
  // identity, permission revocation or unverifiable previously verified
  // session is still a terminal guard error, never a new revision.
  ILdDesktopRevision = interface
    ['{7BC1612E-3EDB-4F47-B00B-85C38C225BC7}']
    /// Return the current desktop authorization/geometry revision.
    function Revision: QWord;
  end;

  /// Thread-safe, monotone notification latch. Any host/system callback may
  // signal loss; no native I/O, no reset, no callbacks into the owner thread.
  // It augments (never replaces) the native guard. Retain the interface while
  // a notification callback may still execute.
  ILdDesktopRevocation = interface
    ['{4E8B12F6-35C4-42AF-B679-29C24D7438E3}']
    /// Irreversibly signal that this authorized context may no longer be used.
    procedure Revoke(const Reason: string);
    /// Report whether revocation was signaled and return its reason.
    function Revoked(out Reason: string): Boolean;
  end;

  /// Lifetime and capability contract of a native desktop context.
  ILdDesktopContext = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A26}']
    /// Return the backend identifier of this desktop context.
    function Backend: string;
    /// Return the services and features exposed by this context.
    function Capabilities: TLdCapabilities;
    /// Close the desktop context and release its native resources.
    procedure Close;
  end;

/// Create a shared, thread-safe, one-way desktop revocation signal.
function CreateDesktopRevocation: ILdDesktopRevocation;
/// Read guard status and available diagnostic details; nil is host-trusted in this API.
function QueryDesktopAccess(const Guard: ILdDesktopGuard): TLdDesktopAccessInfo;
/// Evaluate guard status and the explicit unsupported-guard policy; nil is accepted.
function DesktopAccessAllowed(const Guard: ILdDesktopGuard; AllowUnverified: Boolean): Boolean;

implementation

type
  TLdDesktopRevocation = class(TInterfacedObject, ILdDesktopRevocation)
  private
    FLock: TRTLCriticalSection;
    FRevoked: Boolean;
    FReason: string;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Revoke(const Reason: string);
    function Revoked(out Reason: string): Boolean;
  end;

constructor TLdDesktopRevocation.Create;
begin
  inherited Create;
  InitCriticalSection(FLock);
end;

destructor TLdDesktopRevocation.Destroy;
begin
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TLdDesktopRevocation.Revoke(const Reason: string);
begin
  EnterCriticalSection(FLock);
  try
    if FRevoked then
      Exit;
    FRevoked := True;
    FReason := Reason;
    if FReason = '' then
      FReason := 'Desktop access revoked by host';
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TLdDesktopRevocation.Revoked(out Reason: string): Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result := FRevoked;
    Reason := FReason;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function CreateDesktopRevocation: ILdDesktopRevocation;
begin
  Result := TLdDesktopRevocation.Create;
end;

function QueryDesktopAccess(const Guard: ILdDesktopGuard): TLdDesktopAccessInfo;
var
  D: ILdDesktopGuardDiagnostics;
  A: ILdDesktopAccessDetails;
  Info: TLdDesktopAccessInfo;
begin
  Result := Default(TLdDesktopAccessInfo);
  Result.CheckedAt := GetTickCount64;
  if Guard = nil then
    Result.Status := lsOk
  else
    try
      Result.Status := Guard.CheckAccess;
      if Supports(Guard, ILdDesktopAccessDetails, A) then
      begin
        Info := A.AccessDetails;
        Result.NativeCheckedAt := Info.NativeCheckedAt;
        Result.NativeError := Info.NativeError;
        Result.BackendFallback := Info.BackendFallback;
        Result.NativeCheckKnown := Info.NativeCheckKnown;
        Result.Revoked := Info.Revoked;
      end;
      if Supports(Guard, ILdDesktopGuardDiagnostics, D) then
        Result.Diagnostic := D.GuardDiagnostic;
    except
      on E: Exception do
      begin
        Result.Status := lsFailed;
        Result.Diagnostic := E.ClassName + ': ' + E.Message;
      end;
    end;
  case Result.Status of
    lsOk: Result.Reason := darNone;
    lsDenied: Result.Reason := darDenied;
    lsClosed: Result.Reason := darClosed;
    lsUnsupported, lsAgain, lsSuspended: Result.Reason := darUnavailable;
  else
    Result.Reason := darNativeError;
  end;
end;

function DesktopAccessAllowed(const Guard: ILdDesktopGuard; AllowUnverified: Boolean): Boolean;
var
  S: TLdStatus;
begin
  if Guard = nil then
    Exit(True);  // host-owned or synthetic source
  try
    S := Guard.CheckAccess;
    Result := (S = lsOk) or (AllowUnverified and (S = lsUnsupported));
  except
    Result := False;
  end;
end;

end.

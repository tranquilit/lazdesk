# Desktop context, guard and revision

`lazdesk.desktop`

A context identifies authorized native resources; it is separate from a capture or injector.

| API | Contract |
|---|---|
| `ILdDesktopContext.Backend/Capabilities/Close` | Describe and release native context on owner thread |
| `ILdDesktopGuard.CheckAccess` | `lsOk` authorized, `lsUnsupported` unavailable, denied/closed terminal for remote share |
| `ILdDesktopGuardDiagnostics.GuardDiagnostic` | Human-readable diagnostic, no credentials |
| `ILdDesktopRevision.Revision` | Monotonic geometry revision of same authorized context; query after guard |
| `DesktopAccessAllowed(Guard,AllowUnverified)` | True for nil guard (host/synthetic responsibility), lsOk, or explicitly accepted lsUnsupported; otherwise False |

```pascal
if Supports(Source, ILdDesktopGuard, Guard) then
begin
  if not DesktopAccessAllowed(Guard, False) then
    raise ELazDesk.Create('Desktop not authorized');
  Server.SetDesktopGuard(Guard, False);
end;
```

**Security:** missing verification is not authorization. Revocation or loss of previously verified identity is terminal. A resolution change is a revision, not a way to resume after identity change. No automatic secure-desktop/UAC recovery. `SetDesktopGuard` must be configured before peers.



## Shared-capture development update

`QueryDesktopAccess` returns a status, coarse reason, timestamp and diagnostic (including native exception details). It does not relax authorization. Windows WTS failures retain the API error in the diagnostic; logging a caught first-chance exception alone does not establish a failed guard.

## Diagnostics and access policy

`QueryDesktopAccess(Guard)` returns `TLdDesktopAccessInfo` with operation status, reason (`darNone`, `darDenied`, `darClosed`, `darUnavailable`, `darNativeError`), diagnostic string and `CheckedAt` (local monotonic ms, not UTC). It captures raised exceptions from the guard as `lsFailed`. A nil guard yields `lsOk` for host-managed/synthetic contexts; it must not be used to circumvent a native capture guard. `DesktopAccessAllowed(Guard, AllowUnverified)` is the Boolean decision helper; optional verification tolerates `lsUnsupported` only. `lsAgain` does not automatically authorize access.

```pascal
if Supports(Source, ILdDesktopGuard, Guard) then
begin
  Info := QueryDesktopAccess(Guard);
  WriteLn(StatusText(Info.Status), ': ', Info.Diagnostic);
end;
```

On Windows the process session ID must be valid and nonzero. If it matches `WTSGetActiveConsoleSessionId`, the guard verifies physical-console attachment without a WTS RPC. Otherwise `WTSQuerySessionInformationW` must report `WTSActive`. Both paths require WinSta0, the thread's Default desktop and the current input desktop named Default. The console path rechecks attachment after these desktop checks. Neither path bypasses the existing guard timing or post-acquisition checks. Physical-console attachment is not a standalone proof of an unlocked desktop, and the checks are not atomic against every possible OS transition.

For non-console sessions RPC error 1722 can still appear in first-chance exception logs even if a native API handles it. Check the actual status and diagnostic. Do not disable the session guard or restart capture repeatedly to suppress this log. Native identity changes or lost authorization require a new explicit consent; revisions describe geometry changes only within the still-authorized context. See [troubleshooting](../technical/troubleshooting.md).

## Host-driven revocation

`CreateDesktopRevocation` creates a thread-safe monotonic signal implementing `ILdDesktopRevocation`. `Revoke(Reason)` preserves the first reason; `Revoked(out Reason)` queries it. There is deliberately no reset. Use a new authorized context after lock, logoff or disconnect. A host notification does not by itself prove authorization, so all native guard checks remain in place. The feed checks the signal before and after guard validation, invalidates retained images, and refuses further delivery. An in-progress native operation or bytes already accepted by a transport cannot be recalled. No automatic Windows notification registration is performed.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.desktop.pas) · interface ends before line 91.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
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
    Diagnostic: string;
    CheckedAt: QWord;  // time of the public query
    NativeCheckedAt: QWord;  // time of last actual native verification
    NativeError: Cardinal;
    NativeCheckKnown, Revoked: Boolean;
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
```

<!-- END GENERATED API -->

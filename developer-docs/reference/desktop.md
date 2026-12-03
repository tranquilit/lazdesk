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

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.desktop.pas) · interface ends before line 43.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core;

type
  // A context describes resources/authorization, not a capture or injector.
  // Optional independent guard. lsDenied/lsClosed are terminal for a remote share;
  // lsUnsupported means that the host must explicitly accept incomplete verification.
  ILdDesktopGuard = interface
    ['{92F40177-6248-4107-A464-E7CEDB5FCA6F}']
    function CheckAccess: TLdStatus;
  end;
  // Optional diagnostics for an unavailable guard. No credentials are exposed.
  ILdDesktopGuardDiagnostics = interface
    ['{D820E4C3-6CB1-4446-A50F-34752345C560}']
    function GuardDiagnostic: string;
  end;

  // Optional monotone geometry revision of the SAME authorized desktop.
  // Read only on the context owner thread, after CheckAccess. A changed
  // identity, permission revocation or unverifiable previously verified
  // session is still a terminal guard error, never a new revision.
  ILdDesktopRevision = interface
    ['{7BC1612E-3EDB-4F47-B00B-85C38C225BC7}']
    function Revision: QWord;
  end;

  ILdDesktopContext = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A26}']
    function Backend: string;
    function Capabilities: TLdCapabilities;
    procedure Close;
  end;

function DesktopAccessAllowed(const Guard: ILdDesktopGuard; AllowUnverified: Boolean): Boolean;
```

<!-- END GENERATED API -->

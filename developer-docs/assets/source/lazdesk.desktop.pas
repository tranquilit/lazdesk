unit lazdesk.desktop;

{$mode objfpc}
{$H+}

interface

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

implementation

function DesktopAccessAllowed(const Guard: ILdDesktopGuard; AllowUnverified: Boolean): Boolean;
var
  S: TLdStatus;
begin
  if Guard = nil then
    Exit(True); // host-owned or synthetic source
  try
    S := Guard.CheckAccess;
    Result := (S = lsOk) or (AllowUnverified and (S = lsUnsupported));
  except
    Result := False;
  end;
end;

end.

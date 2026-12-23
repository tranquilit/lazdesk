unit kvm_desktop_linux;

{$mode objfpc}
{$H+}
{$B-}
{$I ../shared/kvm_build.inc}

// Verification of the login session owning the captured Linux desktop.

interface

uses
  ctypes,
  Dynlibs,
  lazdesk.core,
  lazdesk.platform.backend,
  kvm_session_linux;

type
  /// Common logind policy: pins the first verified session identity.
  TLdLinuxSessionProbe = class(TLdSessionProbe)
  private
    FDisabled: Boolean;
    FIdentity: string;
  protected
    /// Reason why no session check exists; empty when one does.
    FUnavailable: string;
    /// Raw logind state and session identity; ssUnknown when unavailable.
    function Query(out Identity, Diagnostic: string;
      out NativeError: Cardinal): TKvmSessionState; virtual; abstract;
    /// Whether a locked or inactive session may become usable again.
    function Resumable: Boolean; virtual;
  public
    constructor Create(Disabled: Boolean);
    function Poll(Verified: Boolean; out Diagnostic: string;
      out NativeError: Cardinal): TLdStatus; override;
    function ProvesAccess: Boolean; override;
  end;

  /// Bound to the actual X11 connection, not to the DISPLAY variable.
  TLdX11SessionProbe = class(TLdLinuxSessionProbe)
  private
    FGeneration: QWord;
    FGuard: TKvmX11SessionGuard;
  protected
    function Query(out Identity, Diagnostic: string;
      out NativeError: Cardinal): TKvmSessionState; override;
    function Resumable: Boolean; override;
  public
    constructor Create(Disabled: Boolean);
    destructor Destroy; override;
    function Poll(Verified: Boolean; out Diagnostic: string;
      out NativeError: Cardinal): TLdStatus; override;
    function StillBound(out Diagnostic: string): Boolean; override;
  end;

  /// Uses the native session bridge shipped with the Wayland portal.
  TLdPortalSessionProbe = class(TLdLinuxSessionProbe)
  private
    FLib: TLibHandle;
    FHandle: Pointer;
    FPoll: function(Handle: Pointer; Identity: PAnsiChar; Capacity: csize_t;
      Detail: PAnsiChar; DetailCapacity: csize_t): CInt; cdecl;
    FClose: procedure(Handle: Pointer); cdecl;
    procedure Open;
  protected
    function Query(out Identity, Diagnostic: string;
      out NativeError: Cardinal): TKvmSessionState; override;
  public
    constructor Create(Disabled: Boolean);
    destructor Destroy; override;
  end;

implementation

uses
  SysUtils,
  kvm_x11_api,
  kvm_x11_session;

const
  SessionBridgeAbi = $00090001;

{$IFDEF KVM_STATIC_PORTAL}
function SessionAbi: cuint32; cdecl; external name 'lazdesk_session_abi';
function SessionOpen(ABackend, ADisplay, AError: PAnsiChar; Capacity: csize_t): Pointer;
  cdecl; external name 'lazdesk_session_open_for_backend';
function SessionPoll(Handle: Pointer; Identity: PAnsiChar; Capacity: csize_t;
  Detail: PAnsiChar; DetailCapacity: csize_t): CInt; cdecl; external name 'lazdesk_session_poll_ex';
procedure SessionClose(Handle: Pointer); cdecl; external name 'lazdesk_session_close';
{$ENDIF}

constructor TLdLinuxSessionProbe.Create(Disabled: Boolean);
begin
  inherited Create;
  FDisabled := Disabled;
  if Disabled then
    FUnavailable := 'Logind session guard explicitly disabled; native checks remain active';
end;

function TLdLinuxSessionProbe.ProvesAccess: Boolean;
begin
  Result := not FDisabled;
end;

function TLdLinuxSessionProbe.Resumable: Boolean;
begin
  Result := False;
end;

function TLdLinuxSessionProbe.Poll(Verified: Boolean; out Diagnostic: string;
  out NativeError: Cardinal): TLdStatus;
var
  State: TKvmSessionState;
  Identity: string;
begin
  NativeError := 0;
  if FUnavailable <> '' then
  begin
    Diagnostic := FUnavailable;
    if FDisabled then
      Exit(lsOk);
    Exit(lsUnsupported);
  end;
  State := Query(Identity, Diagnostic, NativeError);
  if (FIdentity <> '') and (Identity <> '') and (Identity <> FIdentity) then
  begin
    Diagnostic := 'Captured logind session identity changed';
    Exit(lsDenied);
  end;
  case State of
    ssActive:
      begin
        if Identity = '' then
          Exit(lsUnsupported);
        FIdentity := Identity;
        Result := lsOk;
      end;
    ssLocked, ssInactive:
      // Query revalidates the pinned session ID and creation timestamp.
      if Verified and Resumable and (FIdentity <> '') then
        Result := lsSuspended
      else
        Result := lsDenied;
    ssDifferent:
      Result := lsDenied;
  else
    Result := lsUnsupported;
  end;
end;

constructor TLdX11SessionProbe.Create(Disabled: Boolean);
var
  D: Pointer;
  Name: PAnsiChar;
  DisplayName: RawByteString;
begin
  inherited Create(Disabled);
  DisplayName := '';
  D := LockX11;
  try
    if D <> nil then
    begin
      Name := XDisplayString(D);
      if Name <> nil then
        DisplayName := RawByteString(Name);
      if DisplayName <> '' then
        FGeneration := X11SessionGeneration;
    end;
  finally
    UnlockX11;
  end;
  // The connection stays pinned even when logind is explicitly disabled.
  if not Disabled and (DisplayName <> '') then
    FGuard := TKvmX11SessionGuard.Create(DisplayName);
end;

destructor TLdX11SessionProbe.Destroy;
begin
  FGuard.Free;
  inherited Destroy;
end;

function TLdX11SessionProbe.StillBound(out Diagnostic: string): Boolean;
begin
  Diagnostic := 'Captured X11 connection changed';
  if FGeneration = 0 then
    Diagnostic := 'Cannot identify the captured X11 display';
  Result := (FGeneration <> 0) and (X11SessionGeneration = FGeneration);
end;

function TLdX11SessionProbe.Resumable: Boolean;
begin
  Result := True;
end;

function TLdX11SessionProbe.Poll(Verified: Boolean; out Diagnostic: string;
  out NativeError: Cardinal): TLdStatus;
begin
  // No host option may accept an unidentified or replaced X11 connection.
  NativeError := 0;
  if not StillBound(Diagnostic) then
    Exit(lsDenied);
  Result := inherited Poll(Verified, Diagnostic, NativeError);
end;

function TLdX11SessionProbe.Query(out Identity, Diagnostic: string;
  out NativeError: Cardinal): TKvmSessionState;
begin
  Result := FGuard.Poll(Identity, Diagnostic);
  NativeError := FGuard.ErrorCode;
end;

constructor TLdPortalSessionProbe.Create(Disabled: Boolean);
begin
  inherited Create(Disabled);
  FLib := NilHandle;
  if not Disabled then
    Open;
end;

destructor TLdPortalSessionProbe.Destroy;
begin
  if FHandle <> nil then
    FClose(FHandle);
  if FLib <> NilHandle then
    UnloadLibrary(FLib);
  inherited Destroy;
end;

procedure TLdPortalSessionProbe.Open;
var
  Abi: function: cuint32; cdecl;
  OpenBridge: function(ABackend, ADisplay, AError: PAnsiChar; Capacity: csize_t): Pointer; cdecl;
  Error: array[0..511] of AnsiChar;
  LibPath: string;
begin
  {$IFDEF KVM_STATIC_PORTAL}
  LibPath := 'built-in logind adapter';
  Abi := @SessionAbi;
  OpenBridge := @SessionOpen;
  FPoll := @SessionPoll;
  FClose := @SessionClose;
  {$ELSE}
  LibPath := ExtractFilePath(ExpandFileName(ParamStr(0))) + 'liblazdesk_session.so';
  FLib := LoadLibrary(LibPath);
  if FLib = NilHandle then
  begin
    FUnavailable := 'Cannot load ' + LibPath + '; build native/session/build.sh';
    Exit;
  end;
  Pointer(Abi) := GetProcedureAddress(FLib, 'lazdesk_session_abi');
  Pointer(OpenBridge) := GetProcedureAddress(FLib, 'lazdesk_session_open_for_backend');
  Pointer(FPoll) := GetProcedureAddress(FLib, 'lazdesk_session_poll_ex');
  Pointer(FClose) := GetProcedureAddress(FLib, 'lazdesk_session_close');
  {$ENDIF}
  FUnavailable := 'Missing or incompatible session bridge: ' + LibPath +
    '; rebuild native/session/build.sh';
  if not Assigned(Abi) or not Assigned(OpenBridge) or not Assigned(FPoll) or
    not Assigned(FClose) then
    Exit;
  if Abi() <> SessionBridgeAbi then
    Exit;
  FillChar(Error, SizeOf(Error), 0);
  FHandle := OpenBridge('wayland', '', @Error[0], SizeOf(Error));
  if FHandle <> nil then
    FUnavailable := ''
  else if Error[0] <> #0 then
    FUnavailable := string(PAnsiChar(@Error[0]))
  else
    FUnavailable := 'Could not initialize the logind bridge';
end;

function TLdPortalSessionProbe.Query(out Identity, Diagnostic: string;
  out NativeError: Cardinal): TKvmSessionState;
var
  Id: array[0..255] of AnsiChar;
  Detail: array[0..511] of AnsiChar;
  State: CInt;
begin
  NativeError := 0;
  FillChar(Id, SizeOf(Id), 0);
  FillChar(Detail, SizeOf(Detail), 0);
  State := FPoll(FHandle, @Id[0], SizeOf(Id), @Detail[0], SizeOf(Detail));
  Identity := string(PAnsiChar(@Id[0]));
  Diagnostic := string(PAnsiChar(@Detail[0]));
  // The bridge uses the same numbering as TKvmSessionState.
  if (State < Ord(Low(TKvmSessionState))) or (State > Ord(High(TKvmSessionState))) then
    Exit(ssUnknown);
  Result := TKvmSessionState(State);
end;

end.

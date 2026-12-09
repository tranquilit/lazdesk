unit kvm_session_linux;

{$mode objfpc}{$H+}{$B-}{$PACKRECORDS C}

interface

{$IFDEF LINUX}
uses
  ctypes,
  Dynlibs;

type
  /// Result of a logind check, with the same meanings as the native bridge.
  TKvmSessionState = (ssUnknown, ssActive, ssLocked, ssInactive, ssDifferent);

  /// Internal match against the captured X11 desktop; smGone requests a retry.
  TKvmSessionMatch = (smUnknown, smNo, smYes, smGone);

  /// Linux logind returns a NULL-terminated, C-allocated string vector.
  PKvmSessionStrings = ^PAnsiChar;

  /// C ABI used by sd_session_get_class/type/display/state.
  TKvmSessionString = function(ID: PAnsiChar; out Value: PAnsiChar): CInt; cdecl;

  /// C ABI of sd_bus_error: two pointers followed by a C int.
  // The error owns its strings until sd_bus_error_free is called.
  TKvmBusError = record
    Name, MessageText: PAnsiChar;
    NeedFree: CInt;
  end;
  PKvmBusError = ^TKvmBusError;

  /// Owner-thread X11 desktop guard; uses only the system libsystemd and libc.
  // Resolves the session owning the actual local display, not an arbitrary
  // active login. Pins the first verified session ID and creation timestamp.
  // LockedHint is advisory; unknown metadata is never reported as active.
  TKvmX11SessionGuard = class
  private
    fLib: TLibHandle;
    fBus: Pointer;
    fUid, fDisplay: CUInt;
    fSession, fPath: RawByteString;
    fTimestamp: QWord;
    fInitError: string;
    fErrorCode: CUInt;
    fPidSession: function(Pid: CInt; out ID: PAnsiChar): CInt; cdecl;
    fUidSessions: function(Uid: CUInt; RequireActive: CInt;
      out Sessions: PKvmSessionStrings): CInt; cdecl;
    fSessionUid: function(ID: PAnsiChar; out Uid: CUInt): CInt; cdecl;
    fSessionClass, fSessionType, fSessionDisplay, fSessionState: TKvmSessionString;
    fOpenSystem: function(out Bus: Pointer): CInt; cdecl;
    fBusUnref: function(Bus: Pointer): Pointer; cdecl;
    fTimeout: function(Bus: Pointer; TimeoutUS: QWord): CInt; cdecl;
    fNewCall: function(Bus: Pointer; out Msg: Pointer;
      Destination, Path, Intf, Member: PAnsiChar): CInt; cdecl;
    fAppendBasic: function(Msg: Pointer; Kind: AnsiChar; Value: Pointer): CInt; cdecl;
    fCall: function(Bus, Msg: Pointer; TimeoutUS: QWord; Error: PKvmBusError;
      out Reply: Pointer): CInt; cdecl;
    fReadBasic: function(Msg: Pointer; Kind: AnsiChar; Value: Pointer): CInt; cdecl;
    fMessageUnref: function(Msg: Pointer): Pointer; cdecl;
    fErrorFree: procedure(Error: PKvmBusError); cdecl;
    fProperty: function(Bus: Pointer; Destination, Path, Intf, Name: PAnsiChar;
      Error: Pointer; Kind: AnsiChar; Value: Pointer): CInt; cdecl;
    function Bind(const Name: PAnsiChar): Pointer;
    function MatchSession(const ID: RawByteString; out Detail: string;
      out ErrorStatus: CInt): TKvmSessionMatch;
    function ResolveSession(out ID, Source: RawByteString;
      out Detail: string): TKvmSessionState;
    function EnsureBus(out Detail: string): Boolean;
    function QueryPath(const ID: RawByteString; out ObjectPath: RawByteString;
      out Missing: Boolean; out Detail: string): Boolean;
    function ReadPath(const ID: RawByteString; out Detail: string): Boolean;
    function ReadProperty(const ID: RawByteString; const Name: PAnsiChar;
      Kind: AnsiChar; Value: Pointer; out Detail: string): Boolean;
    procedure DropBus;
  public
    /// DisplayName must be copied from XDisplayString of the capture connection.
    // Missing library/symbols and invalid display names are reported by Poll.
    constructor Create(const DisplayName: RawByteString);
    /// Release bus objects before unloading the system library.
    destructor Destroy; override;
    /// Revalidate the bound session. Identity is nonempty only on ssActive.
    // Synchronous D-Bus calls have a 150 ms per-call timeout, not a total deadline.
    function Poll(out Identity, Detail: string): TKvmSessionState;
    /// Positive errno (EIO for malformed replies); zero for policy decisions.
    property ErrorCode: CUInt read fErrorCode;
  end;
{$ENDIF LINUX}

implementation

{$IFDEF LINUX}
uses
  SysUtils,
  BaseUnix;

const
  /// Runtime soname provided by systemd-based Linux distributions.
  LogindLibrary = 'libsystemd.so.0';
  /// D-Bus service and object interfaces provided by logind.
  LoginService = 'org.freedesktop.login1';
  LoginManager = 'org.freedesktop.login1.Manager';
  LoginSession = 'org.freedesktop.login1.Session';
  LoginPath = '/org/freedesktop/login1';
  LoginNoSuchSession = 'org.freedesktop.login1.NoSuchSession';
  /// Per-method D-Bus timeout, in microseconds.
  LoginTimeoutUS = 150000;
  /// Retry once; verify persistent missing entries against the live manager.
  LoginResolveAttempts = 2;

procedure CFree(P: Pointer); cdecl; external 'c' name 'free';

/// Accept local X11 display names only; ignore the optional screen suffix.
function LocalDisplayNumber(const Name: RawByteString; out Number: CUInt): Boolean;
var
  I: Integer;
  Value, Digit: CUInt;
begin
  Number := 0;
  Result := False;
  I := 1;
  if Copy(Name, 1, 5) = 'unix/' then
    I := 6
  else if Copy(Name, 1, 5) = 'unix:' then
    I := 5;
  if (I > Length(Name)) or (Name[I] <> ':') then
    Exit;
  Inc(I);
  if (I > Length(Name)) or not (Name[I] in ['0'..'9']) then
    Exit;
  Value := 0;
  while (I <= Length(Name)) and (Name[I] in ['0'..'9']) do
  begin
    Digit := Ord(Name[I]) - Ord('0');
    if Value > (High(CUInt) - Digit) div 10 then
      Exit;
    Value := Value * 10 + Digit;
    Inc(I);
  end;
  if (I <= Length(Name)) and (Name[I] = '.') then
  begin
    Inc(I);
    if (I > Length(Name)) or not (Name[I] in ['0'..'9']) then
      Exit;
    while (I <= Length(Name)) and (Name[I] in ['0'..'9']) do
      Inc(I);
  end;
  Result := I > Length(Name);
  if Result then
    Number := Value;
end;

/// Retain the errno-style status even if no value was returned.
function ReadSessionString(GetValue: TKvmSessionString; const ID: RawByteString;
  out Value: RawByteString): CInt;
var
  P: PAnsiChar;
begin
  P := nil;
  Value := '';
  try
    Result := GetValue(PAnsiChar(ID), P);
    if Result >= 0 then
      if P = nil then
        Result := -ESysEIO
      else
        Value := RawByteString(P);
  finally
    CFree(P);
  end;
end;

/// Include the original negative status; do not use the unrelated libc errno.
function LogindError(const Operation: string; Status: CInt): string;
var
  Reason: string;
begin
  case Status of
    -ESysENODATA:
      Reason := 'ENODATA: field not specified';
    -ESysENXIO:
      Reason := 'ENXIO: no such device/address or session';
    -ESysEIO:
      Reason := 'EIO: I/O error';
    -ESysEACCES:
      Reason := 'EACCES: permission denied';
    -ESysEPERM:
      Reason := 'EPERM: operation not permitted';
    -ESysETIMEDOUT:
      Reason := 'ETIMEDOUT: timed out';
  else
    Reason := SysErrorMessage(-Status);
  end;
  Result := Operation + ' (status ' + IntToStr(Status) + ', ' + Reason + ')';
end;

/// A failed metadata query, distinct from a definite nonmatching session.
function SessionError(const ID: RawByteString; const Field, Api: string;
  Status: CInt): string;
begin
  Result := LogindError('Cannot query logind ' + Field + ' for session ' +
    string(ID) + ' via ' + Api, Status);
end;

/// A disappearing session requires a fresh list rather than being ignored.
function MatchError(Status: CInt): TKvmSessionMatch;
begin
  if Status = -ESysENXIO then
    Result := smGone
  else
    Result := smUnknown;
end;

/// Release every C-allocated entry, then the vector itself.
procedure FreeSessions(Sessions: PKvmSessionStrings);
var
  P: PKvmSessionStrings;
begin
  P := Sessions;
  while (P <> nil) and (P^ <> nil) do
  begin
    CFree(P^);
    Inc(P);
  end;
  CFree(Sessions);
end;

constructor TKvmX11SessionGuard.Create(const DisplayName: RawByteString);
begin
  inherited Create;
  fUid := fpGetUid;
  if not LocalDisplayNumber(DisplayName, fDisplay) then
  begin
    fInitError := 'Cannot verify a non-local or missing X11 DISPLAY (' +
      string(DisplayName) + ')';
    Exit;
  end;
  fLib := LoadLibrary(LogindLibrary);
  if fLib = NilHandle then
  begin
    fInitError := 'Cannot load ' + LogindLibrary;
    Exit;
  end;
  Pointer(fPidSession) := Bind('sd_pid_get_session');
  Pointer(fUidSessions) := Bind('sd_uid_get_sessions');
  Pointer(fSessionUid) := Bind('sd_session_get_uid');
  Pointer(fSessionClass) := Bind('sd_session_get_class');
  Pointer(fSessionType) := Bind('sd_session_get_type');
  Pointer(fSessionDisplay) := Bind('sd_session_get_display');
  Pointer(fSessionState) := Bind('sd_session_get_state');
  Pointer(fOpenSystem) := Bind('sd_bus_open_system');
  Pointer(fBusUnref) := Bind('sd_bus_unref');
  Pointer(fTimeout) := Bind('sd_bus_set_method_call_timeout');
  Pointer(fNewCall) := Bind('sd_bus_message_new_method_call');
  Pointer(fAppendBasic) := Bind('sd_bus_message_append_basic');
  Pointer(fCall) := Bind('sd_bus_call');
  Pointer(fReadBasic) := Bind('sd_bus_message_read_basic');
  Pointer(fMessageUnref) := Bind('sd_bus_message_unref');
  Pointer(fErrorFree) := Bind('sd_bus_error_free');
  Pointer(fProperty) := Bind('sd_bus_get_property_trivial');
  if fInitError <> '' then
  begin
    UnloadLibrary(fLib);
    fLib := NilHandle;
  end;
end;

function TKvmX11SessionGuard.Bind(const Name: PAnsiChar): Pointer;
begin
  Result := GetProcedureAddress(fLib, Name);
  if (Result = nil) and (fInitError = '') then
    fInitError := LogindLibrary + ': missing symbol ' + string(Name);
end;

destructor TKvmX11SessionGuard.Destroy;
begin
  DropBus;
  if fLib <> NilHandle then
    UnloadLibrary(fLib);
  inherited Destroy;
end;

procedure TKvmX11SessionGuard.DropBus;
begin
  if fBus <> nil then
    fBus := fBusUnref(fBus);
  fPath := '';
end;

function TKvmX11SessionGuard.MatchSession(const ID: RawByteString;
  out Detail: string; out ErrorStatus: CInt): TKvmSessionMatch;
var
  Uid, DisplayNumber: CUInt;
  Value: RawByteString;
  R: CInt;
begin
  Detail := '';
  ErrorStatus := 0;
  if ID = '' then
  begin
    Detail := 'Logind returned an empty session ID';
    ErrorStatus := -ESysEIO;
    Exit(smUnknown);
  end;
  R := fSessionUid(PAnsiChar(ID), Uid);
  if R < 0 then
  begin
    Detail := SessionError(ID, 'UID', 'sd_session_get_uid', R);
    ErrorStatus := R;
    Exit(MatchError(R));
  end;
  if Uid <> fUid then
  begin
    Detail := 'Logind session ' + string(ID) + ' belongs to UID ' + UIntToStr(Uid);
    Exit(smNo);
  end;
  R := ReadSessionString(fSessionDisplay, ID, Value);
  if (R = -ESysENODATA) or ((R >= 0) and (Value = '')) then
  begin
    // No declared X11 display is not a competing display. Never accept this
    // session as the captured desktop, including when it is PID-bound.
    Detail := 'Logind session ' + string(ID) + ' has no declared X11 Display';
    if R < 0 then
      Detail := LogindError(Detail + ' (sd_session_get_display)', R);
    Exit(smNo);
  end;
  if R < 0 then
  begin
    Detail := SessionError(ID, 'Display', 'sd_session_get_display', R);
    ErrorStatus := R;
    Exit(MatchError(R));
  end;
  if not LocalDisplayNumber(Value, DisplayNumber) or (DisplayNumber <> fDisplay) then
  begin
    Detail := 'Logind session ' + string(ID) + ' has Display=' + string(Value);
    Exit(smNo);
  end;
  R := ReadSessionString(fSessionClass, ID, Value);
  if (R >= 0) and (Value = '') then
    R := -ESysENODATA;
  if R < 0 then
  begin
    Detail := SessionError(ID, 'Class', 'sd_session_get_class', R);
    ErrorStatus := R;
    Exit(MatchError(R));
  end;
  if (Value <> 'user') and (Value <> 'user-early') and
     (Value <> 'user-light') and (Value <> 'user-early-light') then
  begin
    Detail := 'Logind session ' + string(ID) + ' has Class=' + string(Value);
    Exit(smNo);
  end;
  R := ReadSessionString(fSessionType, ID, Value);
  if (R >= 0) and (Value = '') then
    R := -ESysENODATA;
  if R < 0 then
  begin
    Detail := SessionError(ID, 'Type', 'sd_session_get_type', R);
    ErrorStatus := R;
    Exit(MatchError(R));
  end;
  if Value <> 'x11' then
  begin
    Detail := 'Logind session ' + string(ID) + ' has Type=' + string(Value);
    Exit(smNo);
  end;
  Result := smYes;
end;

function TKvmX11SessionGuard.ResolveSession(out ID, Source: RawByteString;
  out Detail: string): TKvmSessionState;
var
  PIDID: PAnsiChar;
  Sessions, P: PKvmSessionStrings;
  Hint, Match, Candidate, SecondMatch, ProbePath, FirstStale: RawByteString;
  MatchDetail, FirstUnknown, FirstGone, NoDetails, Scope, ProbeDetail: string;
  R, Count, Attempt, UnknownCount, NoCount, StaleCount: CInt;
  MatchStatus, UnknownStatus, GoneStatus: CInt;
  HintMatches, Missing: Boolean;
  Status: TKvmSessionMatch;
begin
  ID := '';
  Source := '';
  Detail := '';
  Result := ssUnknown;
  Scope := 'UID ' + UIntToStr(fUid) + ', DISPLAY=:' + UIntToStr(fDisplay);
  PIDID := nil;
  try
    R := fPidSession(0, PIDID);
    if R >= 0 then
    begin
      if (PIDID = nil) or (PIDID^ = #0) then
      begin
        Detail := 'sd_pid_get_session returned an empty session ID (' + Scope + ')';
        fErrorCode := ESysEIO;
        Exit;
      end;
      ID := RawByteString(PIDID);
      Status := MatchSession(ID, MatchDetail, MatchStatus);
      if Status = smYes then
      begin
        Source := 'PID';
        Exit(ssActive);
      end;
      Detail := 'PID session ' + string(ID) + ' does not match the captured desktop ' +
        'or its metadata is unavailable (' + Scope + '): ' + MatchDetail;
      if Status = smNo then
        Result := ssDifferent
      else if MatchStatus < 0 then
        fErrorCode := CUInt(-MatchStatus);
      Exit;
    end;
  finally
    CFree(PIDID);
  end;
  // Only an absent PID binding permits the fallback, not an inconsistent one.
  if R <> -ESysENODATA then
  begin
    Detail := LogindError('Cannot resolve process logind session via sd_pid_get_session (' +
      Scope + ')', R);
    fErrorCode := CUInt(-R);
    Exit;
  end;
  Hint := GetEnvironmentVariable('XDG_SESSION_ID');
  for Attempt := 1 to LoginResolveAttempts do
  begin
    HintMatches := (Hint <> '') and (MatchSession(Hint, MatchDetail, MatchStatus) = smYes);
    Sessions := nil;
    try
      R := fUidSessions(fUid, -1, Sessions);
      if R < 0 then
      begin
        Detail := LogindError('Cannot enumerate logind sessions via sd_uid_get_sessions (' +
          Scope + ')', R);
        fErrorCode := CUInt(-R);
        Exit;
      end;
      if (R > 0) and (Sessions = nil) then
      begin
        Detail := 'sd_uid_get_sessions returned an empty list (' + Scope + ')';
        fErrorCode := ESysEIO;
        Exit;
      end;
      Count := 0;
      UnknownCount := 0;
      NoCount := 0;
      StaleCount := 0;
      FirstStale := '';
      UnknownStatus := 0;
      GoneStatus := 0;
      FirstUnknown := '';
      FirstGone := '';
      NoDetails := '';
      Match := '';
      SecondMatch := '';
      P := Sessions;
      while (P <> nil) and (P^ <> nil) do
      begin
        Candidate := RawByteString(P^);
        Status := MatchSession(Candidate, MatchDetail, MatchStatus);
        if (Status = smGone) and (Attempt = LoginResolveAttempts) then
        begin
          // A stale /run/systemd/users entry can survive multiple enumerations.
          // A missing session file alone is insufficient to exclude it:
          // ask the live logind manager. Never exclude the pinned session.
          if (fSession <> '') and (Candidate = fSession) then
          begin
            Detail := 'Previously verified logind session ' + string(fSession) +
              ' is no longer readable (' + Scope + '): ' + MatchDetail;
            fErrorCode := CUInt(-MatchStatus);
            Exit(ssDifferent);
          end;
          if not EnsureBus(ProbeDetail) then
          begin
            Detail := MatchDetail + '; cannot confirm session disappearance: ' + ProbeDetail;
            Exit;
          end;
          if QueryPath(Candidate, ProbePath, Missing, ProbeDetail) then
            MatchDetail := MatchDetail + '; session is still registered in logind'
          else if Missing then
          begin
            Inc(StaleCount);
            if FirstStale = '' then
              FirstStale := Candidate;
            MatchDetail := 'Logind session ' + string(Candidate) +
              ' is no longer registered (NoSuchSession)';
            // No failure belongs to the selected session in this case.
            fErrorCode := 0;
            MatchStatus := 0;
            Status := smNo;
          end
          else
          begin
            Detail := MatchDetail + '; cannot confirm session disappearance: ' + ProbeDetail;
            Exit;
          end;
        end;
        case Status of
          smYes:
            begin
              Inc(Count);
              if Count = 1 then
                Match := Candidate
              else if Count = 2 then
                SecondMatch := Candidate;
            end;
          smUnknown:
            begin
              Inc(UnknownCount);
              if FirstUnknown = '' then
              begin
                FirstUnknown := MatchDetail;
                UnknownStatus := MatchStatus;
              end;
            end;
          smGone:
            if FirstGone = '' then
            begin
              FirstGone := MatchDetail;
              GoneStatus := MatchStatus;
            end;
          smNo:
            begin
              Inc(NoCount);
              if NoCount <= 3 then
              begin
                if NoDetails <> '' then
                  NoDetails := NoDetails + '; ';
                NoDetails := NoDetails + MatchDetail;
              end;
            end;
        end;
        Inc(P);
      end;
      if FirstGone <> '' then
      begin
        Detail := 'Logind session list changed during enumeration (' + Scope + '): ' +
          FirstGone;
        if Attempt < LoginResolveAttempts then
          Continue;
        Detail := Detail + '; retry exhausted';
        fErrorCode := CUInt(-GoneStatus);
        Exit;
      end;
      // Inactive/locked sessions participate in uniqueness; do not filter them.
      if Count > 1 then
        Detail := 'Ambiguous logind sessions for ' + Scope + ': ' + string(Match) +
          ', ' + string(SecondMatch) + ' (' + IntToStr(Count) + ' matches)'
      else if UnknownCount > 0 then
      begin
        Detail := 'Incomplete logind session metadata for ' + Scope + ': ' +
          FirstUnknown + ' (' + IntToStr(UnknownCount) + ' unresolved sessions)';
        fErrorCode := CUInt(-UnknownStatus);
      end
      else if Count = 0 then
      begin
        Detail := 'No logind X11 user session matches ' + Scope;
        if NoDetails <> '' then
          Detail := Detail + ': ' + NoDetails;
        if NoCount > 3 then
          Detail := Detail + '; ' + IntToStr(NoCount - 3) + ' more nonmatching sessions';
      end
      else if HintMatches and (Hint <> Match) then
        Detail := 'Logind session list changed during XDG_SESSION_ID verification (' +
          Scope + '): hint=' + string(Hint) + ', match=' + string(Match)
      else
      begin
        ID := Match;
        if HintMatches then
          Source := 'XDG_SESSION_ID + DISPLAY'
        else
          Source := 'UID + DISPLAY';
        if StaleCount > 0 then
          Detail := '; ignored ' + IntToStr(StaleCount) +
            ' stale logind session reference(s), first=' + string(FirstStale);
        Result := ssActive;
      end;
      Exit;
    finally
      FreeSessions(Sessions);
    end;
  end;
end;

function TKvmX11SessionGuard.EnsureBus(out Detail: string): Boolean;
var
  R: CInt;
begin
  Detail := '';
  Result := False;
  if fBus = nil then
  begin
    R := fOpenSystem(fBus);
    if (R < 0) or (fBus = nil) then
    begin
      if R >= 0 then
        R := -ESysEIO;
      fErrorCode := CUInt(-R);
      Detail := LogindError('Cannot connect to system logind D-Bus via sd_bus_open_system', R);
      DropBus;
      Exit;
    end;
    R := fTimeout(fBus, LoginTimeoutUS);
    if R < 0 then
    begin
      fErrorCode := CUInt(-R);
      Detail := LogindError('Cannot set logind D-Bus timeout via sd_bus_set_method_call_timeout', R);
      DropBus;
      Exit;
    end;
  end;
  Result := True;
end;

// Query the live manager without changing the cached selected-session path.
function TKvmX11SessionGuard.QueryPath(const ID: RawByteString;
  out ObjectPath: RawByteString; out Missing: Boolean; out Detail: string): Boolean;
var
  Request, Reply: Pointer;
  Path: PAnsiChar;
  Error: TKvmBusError;
  R: CInt;
begin
  Result := False;
  Missing := False;
  ObjectPath := '';
  Detail := '';
  FillChar(Error, SizeOf(Error), 0);
  Request := nil;
  Reply := nil;
  Path := nil;
  try
    R := fNewCall(fBus, Request, LoginService, LoginPath, LoginManager, 'GetSession');
    if (R < 0) or (Request = nil) then
    begin
      if R >= 0 then
        R := -ESysEIO;
      fErrorCode := CUInt(-R);
      Detail := SessionError(ID, 'object path', 'sd_bus_message_new_method_call', R);
      Exit;
    end;
    R := fAppendBasic(Request, 's', PAnsiChar(ID));
    if R < 0 then
    begin
      fErrorCode := CUInt(-R);
      Detail := SessionError(ID, 'object path', 'sd_bus_message_append_basic', R);
      Exit;
    end;
    R := fCall(fBus, Request, LoginTimeoutUS, @Error, Reply);
    if (R < 0) or (Reply = nil) then
    begin
      Missing := (R < 0) and (Reply = nil) and (Error.Name <> nil) and
        (RawByteString(Error.Name) = LoginNoSuchSession);
      if R >= 0 then
        R := -ESysEIO;
      fErrorCode := CUInt(-R);
      Detail := SessionError(ID, 'object path', 'sd_bus_call(GetSession)', R);
      if Error.Name <> nil then
        Detail := Detail + ' [' + string(Error.Name) + ']';
      Exit;
    end;
    R := fReadBasic(Reply, 'o', @Path);
    if R < 0 then
    begin
      fErrorCode := CUInt(-R);
      Detail := SessionError(ID, 'object path', 'sd_bus_message_read_basic', R);
      Exit;
    end;
    if (R = 0) or (Path = nil) or (Path^ = #0) then
    begin
      fErrorCode := ESysEIO;
      Detail := 'Logind GetSession returned no object path for session ' + string(ID);
      Exit;
    end;
    ObjectPath := RawByteString(Path);
    Result := True;
  finally
    fErrorFree(@Error);
    if Reply <> nil then
      fMessageUnref(Reply);
    if Request <> nil then
      fMessageUnref(Request);
  end;
end;

function TKvmX11SessionGuard.ReadPath(const ID: RawByteString;
  out Detail: string): Boolean;
var
  ObjectPath: RawByteString;
  Missing: Boolean;
begin
  Result := QueryPath(ID, ObjectPath, Missing, Detail);
  if Result then
    fPath := ObjectPath;
end;

function TKvmX11SessionGuard.ReadProperty(const ID: RawByteString;
  const Name: PAnsiChar; Kind: AnsiChar; Value: Pointer; out Detail: string): Boolean;
var
  R: CInt;
begin
  R := fProperty(fBus, LoginService, PAnsiChar(fPath), LoginSession,
    Name, nil, Kind, Value);
  Result := R >= 0;
  if Result then
    Detail := ''
  else
  begin
    fErrorCode := CUInt(-R);
    Detail := SessionError(ID, string(Name), 'sd_bus_get_property_trivial', R);
  end;
end;

function TKvmX11SessionGuard.Poll(out Identity, Detail: string): TKvmSessionState;
var
  ID, Source, State: RawByteString;
  ResolutionNote: string;
  Timestamp: QWord;
  Active, Locked, R: CInt;
begin
  Identity := '';
  fErrorCode := 0;
  Detail := fInitError;
  if fInitError <> '' then
    Exit(ssUnknown);
  Result := ResolveSession(ID, Source, Detail);
  if Result <> ssActive then
  begin
    DropBus;
    Exit;
  end;
  ResolutionNote := Detail;
  if (fSession <> '') and (fSession <> ID) then
  begin
    Detail := 'Captured desktop changed logind session (' + string(fSession) +
      ' to ' + string(ID) + ')';
    DropBus;
    Exit(ssDifferent);
  end;
  Result := ssUnknown;
  try
    if not EnsureBus(Detail) then
      Exit;
    if (fPath = '') and not ReadPath(ID, Detail) then
    begin
      DropBus;
      Exit;
    end;
    Timestamp := 0;
    Active := 0;
    Locked := 0;
    if not ReadProperty(ID, 'TimestampMonotonic', 't', @Timestamp, Detail) then
    begin
      DropBus;
      Exit;
    end;
    if Timestamp = 0 then
    begin
      fErrorCode := ESysEIO;
      Detail := 'Logind TimestampMonotonic is zero for session ' + string(ID);
      DropBus;
      Exit;
    end;
    if not ReadProperty(ID, 'Active', 'b', @Active, Detail) or
       not ReadProperty(ID, 'LockedHint', 'b', @Locked, Detail) then
    begin
      DropBus;
      Exit;
    end;
    if (fSession <> '') and (fTimestamp <> Timestamp) then
    begin
      Detail := 'Logind session ' + string(ID) + ' was replaced';
      Exit(ssDifferent);
    end;
    if Locked <> 0 then
    begin
      Detail := 'Logind session ' + string(ID) + ' is locked';
      Exit(ssLocked);
    end;
    if Active = 0 then
    begin
      Detail := 'Logind session ' + string(ID) + ' is inactive';
      Exit(ssInactive);
    end;
    R := ReadSessionString(fSessionState, ID, State);
    if (R >= 0) and (State = '') then
      R := -ESysENODATA;
    if R < 0 then
    begin
      fErrorCode := CUInt(-R);
      Detail := SessionError(ID, 'State', 'sd_session_get_state', R);
      DropBus;
      Exit;
    end;
    if State <> 'active' then
    begin
      Detail := 'Logind session ' + string(ID) + ' is not active (State=' +
        string(State) + ')';
      Exit(ssInactive);
    end;
    if fSession = '' then
    begin
      fSession := ID;
      fTimestamp := Timestamp;
    end;
    Identity := UIntToStr(fUid) + ':' + string(ID);
    Detail := 'Verified logind session ' + string(ID) + ' (UID ' + UIntToStr(fUid) +
      ', DISPLAY=:' + UIntToStr(fDisplay) + ', via ' + string(Source) + ')' + ResolutionNote;
    Result := ssActive;
  finally
    // An unverified poll must not cache an object path for another session.
    if fSession = '' then
      fPath := '';
  end;
end;
{$ENDIF LINUX}

end.

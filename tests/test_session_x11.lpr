program test_session_x11;

{$mode objfpc}{$H+}{$B-}

uses
  SysUtils,
  Dynlibs,
  ctypes,
  BaseUnix,
  kvm_session_linux;

var
  MockLib: TLibHandle;
  SetCase: procedure(Value: CInt); cdecl;
  ListCalls, LiveHandles, LiveMessages: function: CInt; cdecl;
  ErrorSize: function: SizeUInt; cdecl;
  Guard: TKvmX11SessionGuard;
  Checks: Integer;

procedure Check(Condition: Boolean; const MessageText: string);
begin
  if not Condition then
    raise Exception.Create(MessageText);
  Inc(Checks);
end;

procedure Expect(G: TKvmX11SessionGuard; Expected: TKvmSessionState;
  const DetailPart, SessionID: string; ExpectedError: CInt = -1);
var
  Identity, Detail: string;
  State: TKvmSessionState;
begin
  State := G.Poll(Identity, Detail);
  Check(State = Expected, 'Unexpected state ' + IntToStr(Ord(State)) + ': ' + Detail);
  Check(Pos(DetailPart, Detail) > 0, 'Unexpected diagnostic: ' + Detail);
  if Expected = ssActive then
  begin
    Check(Copy(Identity, Pos(':', Identity) + 1, MaxInt) = SessionID,
      'Unexpected identity: ' + Identity);
    Check(G.ErrorCode = 0, 'Successful poll retained an error code');
  end
  else
    Check(Identity = '', 'Unverified session reported an identity');
  if ExpectedError >= 0 then
    Check(G.ErrorCode = CUInt(ExpectedError), 'Unexpected native error code: ' +
      UIntToStr(G.ErrorCode) + ': ' + Detail);
  Check(LiveMessages() = 0, 'Leaked D-Bus messages');
end;

procedure Fresh(CaseNumber: CInt; Expected: TKvmSessionState;
  const DetailPart: string; const SessionID: string = ''; ExpectedError: CInt = -1);
var
  G: TKvmX11SessionGuard;
begin
  SetCase(CaseNumber);
  G := TKvmX11SessionGuard.Create(':10.0');
  try
    Expect(G, Expected, DetailPart, SessionID, ExpectedError);
  finally
    G.Free;
  end;
  Check(LiveHandles() = 0, 'Leaked D-Bus handles');
end;

procedure DisplayName(const Name: RawByteString; Expected: TKvmSessionState);
var
  G: TKvmX11SessionGuard;
begin
  SetCase(0);
  G := TKvmX11SessionGuard.Create(Name);
  try
    if Expected = ssActive then
      Expect(G, Expected, 'Verified logind session', 'rdp')
    else
      Expect(G, Expected, 'non-local or missing X11 DISPLAY', '');
  finally
    G.Free;
  end;
  Check(LiveHandles() = 0, 'Leaked D-Bus handles');
end;

begin
  // Refuse to run against the real system library.
  MockLib := LoadLibrary('libsystemd.so.0');
  if MockLib = NilHandle then
    raise Exception.Create('Missing test libsystemd.so.0');
  try
    Pointer(SetCase) := GetProcedureAddress(MockLib, 'ld_mock_case');
    Pointer(ListCalls) := GetProcedureAddress(MockLib, 'ld_mock_list_calls');
    Pointer(LiveHandles) := GetProcedureAddress(MockLib, 'ld_mock_live_handles');
    Pointer(LiveMessages) := GetProcedureAddress(MockLib, 'ld_mock_live_messages');
    Pointer(ErrorSize) := GetProcedureAddress(MockLib, 'ld_mock_error_size');
    if not Assigned(SetCase) or not Assigned(ListCalls) or
       not Assigned(LiveHandles) or not Assigned(LiveMessages) or
       not Assigned(ErrorSize) then
      raise Exception.Create('Test requires the isolated mock library');
    Check(ErrorSize() = SizeOf(TKvmBusError), 'sd_bus_error ABI size mismatch');

    if ParamStr(1) = 'missing-symbol' then
    begin
      Fresh(0, ssUnknown, 'missing symbol sd_bus_get_property_trivial');
      WriteLn('PASS: missing logind symbol is fail-closed');
      ExitCode := 0;
    end
    else
    begin
      DisplayName(':10', ssActive);
      DisplayName(':10.0', ssActive);
      DisplayName('unix:10.1', ssActive);
      DisplayName('unix/:10.2', ssActive);
      DisplayName('', ssUnknown);
      DisplayName('localhost:10.0', ssUnknown);
      DisplayName('remote:10', ssUnknown);
      DisplayName(':10.', ssUnknown);
      DisplayName(':10.bad', ssUnknown);
      DisplayName(':42949672960', ssUnknown);
      DisplayName(':', ssUnknown);

      Fresh(1, ssActive, 'via PID', 'rdp');
      Check(ListCalls() = 0, 'PID binding must not enumerate sessions');
      Fresh(2, ssDifferent, 'PID session local does not match');
      Check(ListCalls() = 0, 'Conflicting PID binding must not fall back');
      Fresh(3, ssLocked, 'is locked');
      Fresh(4, ssInactive, 'is inactive');
      Fresh(7, ssUnknown, 'local, rdp (2 matches)', '', 0);
      Fresh(8, ssUnknown, 'No logind X11 user session matches');
      Fresh(9, ssUnknown, 'No logind X11 user session matches');
      Fresh(10, ssUnknown, 'rdp has no declared X11 Display', '', 0);
      Fresh(11, ssUnknown, 'No logind X11 user session matches');
      Fresh(12, ssInactive, 'State=closing');
      Fresh(13, ssUnknown, 'No logind X11 user session matches');
      Fresh(14, ssUnknown, 'sd_pid_get_session (UID', '', ESysEIO);
      Check(ListCalls() = 0, 'PID error must not fall back');
      Fresh(15, ssUnknown, 'sd_uid_get_sessions (UID', '', ESysEIO);
      Fresh(16, ssUnknown, 'sd_bus_open_system (status -5, EIO', '', ESysEIO);
      Fresh(17, ssUnknown, 'sd_bus_set_method_call_timeout', '', ESysEIO);
      Fresh(18, ssUnknown, 'sd_bus_call(GetSession)', '', ESysEIO);
      Fresh(19, ssUnknown, 'returned no object path', '', ESysEIO);
      Fresh(20, ssUnknown, 'TimestampMonotonic for session rdp', '', ESysEIO);
      Fresh(21, ssUnknown, 'TimestampMonotonic is zero', '', ESysEIO);
      Fresh(22, ssUnknown, 'No logind X11 user session matches');
      Fresh(23, ssActive, 'Verified logind session', 'rdp');
      Fresh(24, ssActive, 'Verified logind session', 'rdp');

      // Two active user X11 sessions: only one actually declares :10.
      Fresh(25, ssActive, 'Verified logind session', 'rdp');
      Fresh(26, ssActive, 'Verified logind session', 'rdp');
      Fresh(27, ssUnknown, 'Display for session local via sd_session_get_display (status -5, EIO',
        '', ESysEIO);
      Fresh(28, ssActive, 'Verified logind session', 'rdp');
      Check(ListCalls() = 2, 'Disappearing session must trigger one fresh list');
      Fresh(29, ssUnknown, 'session is still registered in logind; retry exhausted', '', ESysENXIO);
      Check(ListCalls() = 2, 'Repeated disappearance must not retry forever');
      Fresh(30, ssUnknown, 'Class for session local via sd_session_get_class', '', ESysENODATA);
      Fresh(31, ssUnknown, 'Type for session local via sd_session_get_type', '', ESysENODATA);
      Fresh(32, ssDifferent, 'local has no declared X11 Display', '', 0);
      Check(ListCalls() = 0, 'PID without Display must not fall back');
      Fresh(33, ssLocked, 'rdp is locked', '', 0);
      Fresh(34, ssInactive, 'rdp is inactive', '', 0);
      Fresh(35, ssUnknown, 'Active for session rdp via sd_bus_get_property_trivial', '', ESysEACCES);
      Fresh(36, ssUnknown, 'LockedHint for session rdp via sd_bus_get_property_trivial', '', ESysETIMEDOUT);
      Fresh(37, ssUnknown, 'State for session rdp via sd_session_get_state', '', ESysEACCES);
      Fresh(38, ssUnknown, 'sd_bus_message_read_basic', '', ESysEIO);
      Fresh(39, ssUnknown, 'sd_bus_call(GetSession)', '', ESysETIMEDOUT);
      Fresh(40, ssUnknown, 'No logind X11 user session matches', '', 0);
      Fresh(41, ssActive, 'Verified logind session', 'rdp');
      Fresh(43, ssActive, 'Verified logind session', 'rdp');
      Check(ListCalls() = 2, 'Session lost while reading Display must re-enumerate');
      Fresh(44, ssUnknown, 'Display for session local', '', ESysEIO);
      Fresh(46, ssUnknown, 'UID for session local via sd_session_get_uid', '', ESysEACCES);

      // Persistent stale UID-list entries: only an explicit manager reply
      // can exclude a session whose file has disappeared.
      Fresh(47, ssActive, 'ignored 1 stale logind session reference(s), first=local', 'rdp', 0);
      Check(ListCalls() = 2, 'Persistent stale entry must be checked after one retry');
      Fresh(48, ssLocked, 'rdp is locked', '', 0);
      Fresh(49, ssUnknown, 'org.freedesktop.DBus.Error.NoReply', '', ESysETIMEDOUT);
      Fresh(50, ssUnknown, 'cannot confirm session disappearance', '', ESysENXIO);
      Fresh(51, ssActive, 'ignored 2 stale logind session reference(s), first=local', 'rdp', 0);
      Fresh(52, ssUnknown, 'No logind X11 user session matches', '', 0);
      Fresh(53, ssUnknown, 'rdp, tty (2 matches)', '', 0);
      Fresh(55, ssUnknown, 'org.freedesktop.DBus.Error.AccessDenied', '', ESysEACCES);
      Fresh(56, ssUnknown, 'cannot confirm session disappearance', '', ESysEIO);
      Fresh(57, ssUnknown, 'cannot confirm session disappearance', '', ESysEIO);
      Fresh(58, ssUnknown, 'PID session rdp does not match', '', ESysENXIO);
      Check(ListCalls() = 0, 'Missing PID-bound session must not fall back');

      // An absent unrelated session can be ignored without changing the
      // cached path of an already authorized session. Never cache absence.
      SetCase(0);
      Guard := TKvmX11SessionGuard.Create(':10');
      try
        Expect(Guard, ssActive, 'Verified logind session', 'rdp', 0);
        SetCase(47);
        Expect(Guard, ssActive, 'ignored 1 stale logind session reference', 'rdp', 0);
        SetCase(29);
        Expect(Guard, ssUnknown, 'session is still registered in logind', '', ESysENXIO);
        SetCase(54);
        Expect(Guard, ssDifferent, 'Previously verified logind session rdp', '', ESysENXIO);
      finally
        Guard.Free;
      end;
      Check(LiveHandles() = 0, 'Leaked stale-session probe handles');

      // Exercise the same bound context across a login transition.
      SetCase(0);
      Guard := TKvmX11SessionGuard.Create(':10');
      try
        if ParamStr(1) = 'hint' then
          Expect(Guard, ssActive, 'via XDG_SESSION_ID + DISPLAY', 'rdp')
        else
          Expect(Guard, ssActive, 'via UID + DISPLAY', 'rdp');
        Check(ListCalls() = 1, 'Fallback must require a unique matching display');
        SetCase(42);
        Expect(Guard, ssDifferent, 'changed logind session', '', 0);
        SetCase(45);
        Expect(Guard, ssUnknown, 'No logind X11 user session matches', '', 0);
        SetCase(5);
        Expect(Guard, ssDifferent, 'changed logind session', '');
        SetCase(6);
        Expect(Guard, ssDifferent, 'was replaced', '');
        SetCase(3);
        Expect(Guard, ssLocked, 'is locked', '');
        SetCase(4);
        Expect(Guard, ssInactive, 'is inactive', '');
        SetCase(20);
        Expect(Guard, ssUnknown, 'TimestampMonotonic for session rdp', '', ESysEIO);
        Check(LiveHandles() = 0, 'Bus retained after property failure');
        SetCase(6);
        Expect(Guard, ssDifferent, 'was replaced', '', 0);
      finally
        Guard.Free;
      end;
      Check(LiveHandles() = 0, 'Leaked bound guard handles');

      // Never reuse a path from an unsuccessful initial verification.
      SetCase(3);
      Guard := TKvmX11SessionGuard.Create(':10');
      try
        Expect(Guard, ssLocked, 'is locked', '');
        SetCase(5);
        Expect(Guard, ssActive, 'Verified logind session', 'replacement');
      finally
        Guard.Free;
      end;
      Check(LiveHandles() = 0, 'Leaked retry guard handles');
      WriteLn('PASS: ', Checks, ' Pascal X11 logind guard assertions');
    end;
  finally
    UnloadLibrary(MockLib);
  end;
end.

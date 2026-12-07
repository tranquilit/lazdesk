program test_ws;

{$mode objfpc}
{$H+}
{$B-}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.codec,
  lazdesk.desktop,
  lazdesk.input,
  lazdesk.clipboard,
  lazdesk.transport,
  lazdesk.transport.websocket,
  lazdesk.security,
  lazdesk.protocol,
  lazdesk.pipeline,
  lazdesk.session;

const
  Token = '01234567890123456789012345678901';  // synthetic test fixture only

type
  TMockGuard = class(TInterfacedObject, ILdDesktopGuard)
  public
    Access: TLdStatus;
    function CheckAccess: TLdStatus;
  end;

  TMockInput = class(TInterfacedObject, ILdInputInjector)
  public
    Count: Integer;
    TextCodes: array of Cardinal;
    function Inject(const Event: TLdInputEvent): TLdStatus;
    procedure ReleaseAll;
  end;

function TMockGuard.CheckAccess: TLdStatus;
begin
  Result := Access;
end;

function TMockInput.Inject(const Event: TLdInputEvent): TLdStatus;
begin
  Inc(Count);
  if Event.Kind = ikText then
  begin
    SetLength(TextCodes, Length(TextCodes) + 1);
    TextCodes[High(TextCodes)] := Event.Code;
  end;
  Result := lsOk;
end;

procedure TMockInput.ReleaseAll;
begin
end;

procedure Check(Condition: Boolean; const MessageText: string);
begin
  if not Condition then
    raise ELazDesk.Create(MessageText);
end;

procedure TestSession(UseTLS: Boolean;
  const Bind, Host, CertFile, KeyFile, CAFile: string;
  AllowUnverified: Boolean = False);
var
  Server: TLdRemoteServer;
  Client: TLdRemoteClient;
  Listener: ILdListener;
  T: ILdTransport;
  Latest: TLdLatestFrame;
  Sink: ILdFrameSink;
  Guard: ILdDesktopGuard;
  GuardObj: TMockGuard;
  Input: ILdInputInjector;
  InputObj: TMockInput;
  Clip: ILdClipboard;
  Permissions: TLdPermissions;
  Event: TLdInputEvent;
  Events: TLdInputEvents;
  F: TLdFrame;
  I, J, ExpectedCount: Integer;
  Port: string;
  Reply, ClipValue: RawByteString;
  Status: TLdStatus;
  Received: Boolean;
  Budget: ILdQueueBudget;
  BudgetStats: TLdQueueBudgetStats;
begin
  if UseTLS then
    Port := '18444'
  else if AllowUnverified then
    Port := '18445'
  else
    Port := '18443';
  GuardObj := TMockGuard.Create;
  Guard := GuardObj;
  GuardObj.Access := lsOk;
  Permissions := [lpView];
  InputObj := nil;
  if AllowUnverified then
  begin
    GuardObj.Access := lsUnsupported;
    Permissions := Permissions + [lpMouse, lpKeyboard, lpClipboardRead, lpClipboardWrite];
    InputObj := TMockInput.Create;
    Input := InputObj;
    Clip := CreateMemoryClipboard;
  end;

  Server := nil;
  Client := nil;
  Latest := TLdLatestFrame.Create;
  Sink := Latest;
  Budget := CreateQueueBudget(8 * 1024 * 1024);
  Listener := ListenWebSocket(Bind, Port, CertFile, KeyFile, '', 1, UseTLS, Budget);
  try
    Server := TLdRemoteServer.Create(CreateSyntheticCapture(128, 64), CreateEncoder(lcRaw),
      CreateTokenAuthenticator(Token, Permissions), CreateFixedAuthorization(Permissions),
      30, Input, Clip, not UseTLS);
    Server.SetDesktopGuard(Guard, AllowUnverified);
    Server.SetListener(Listener);
    T := ConnectWebSocket(Host, Port, CAFile, UseTLS, Budget);
    if UseTLS then
      Check((T.Security = csTLS) and SecureChannel(T), 'Incorrect TLS channel security')
    else
      Check((T.Security = csUnprotected) and not SecureChannel(T) and
        not ChannelAllowed(T, False) and ChannelAllowed(T, True),
        'Incorrect cleartext channel security');

    Client := TLdRemoteClient.Create(T, CreateProtocol, Sink, Token, lcRaw,
      Permissions, not UseTLS);
    for I := 1 to 500 do
    begin
      Server.Step;
      Client.Poll;
      if Latest.Snapshot(F) then
        Break;
      Sleep(10);
    end;
    Check((Client.State = ssActive) and Latest.Snapshot(F) and ValidFrame(F),
      'No WebSocket frame: ' + Client.LastError);
    Check(Client.Permissions = Permissions, 'Incorrect explicitly granted permissions');

    if AllowUnverified then
    begin
      // Both resources are mocks: no real input or system clipboard is touched.
      Event := Default(TLdInputEvent);
      Event.Kind := ikMove;
      Event.X := 1234;
      Event.Y := 4321;
      Require(Client.SendInput(Event), 'Send mock input');
      Require(Client.RequestClipboardWrite('WebSocket test'), 'Write mock clipboard');
      Received := False;
      for I := 1 to 500 do
      begin
        Server.Step;
        Require(Client.Poll, 'Poll clipboard write');
        if not Received and Client.ClipboardReply(Status, Reply) then
        begin
          Require(Status, 'Clipboard write result');
          Received := True;
        end;
        if Received and (InputObj.Count > 0) then
          Break;
        Sleep(10);
      end;
      Check(Received and (InputObj.Count = 1), 'Input or clipboard did not reach mock backend');
      Require(Clip.ReadText(ClipValue), 'Read mock clipboard');
      Check(ClipValue = 'WebSocket test', 'Clipboard payload mismatch');
      Require(Client.RequestClipboardRead, 'Request mock clipboard');
      Received := False;
      for I := 1 to 500 do
      begin
        Server.Step;
        Require(Client.Poll, 'Poll clipboard read');
        if Client.ClipboardReply(Status, Reply) then
        begin
          Require(Status, 'Clipboard read result');
          Received := True;
          Break;
        end;
        Sleep(10);
      end;
      Check(Received and (Reply = ClipValue), 'Clipboard read payload mismatch');

      // Deliberately pause the server owner while the WS callbacks receive
      // more than the old 16-message limit. Check every Unicode scalar and
      // its ordering, without injecting into a real desktop.
      Check(DecodeInputText('.,/@|' + #$c3#$a9#$e2#$82#$ac, Events), 'UTF-8 fixture');
      ExpectedCount := 10 * Length(Events);
      for I := 1 to 10 do
        for J := 0 to High(Events) do
          Require(Client.SendInput(Events[J]), 'Burst text input');
      Sleep(250);
      for I := 1 to 200 do
      begin
        Server.Step;
        Require(Client.Poll, 'Poll after burst');
        if Length(InputObj.TextCodes) = ExpectedCount then
          Break;
        Sleep(5);
      end;
      Check((Client.State = ssActive) and (Length(InputObj.TextCodes) = ExpectedCount),
        'WebSocket must survive an input burst without losing Unicode events');
      for I := 0 to High(InputObj.TextCodes) do
        Check(InputObj.TextCodes[I] = Events[I mod Length(Events)].Code, 'Unicode event ordering');

      GuardObj.Access := lsDenied;
      Check((Server.Step = lsDenied) and Server.Stopped,
        'An explicit guard denial must still revoke sharing');
    end;
    if UseTLS then
      WriteLn('PASS: verified TLS WebSocket with authentication')
    else
      WriteLn('PASS: explicit cleartext WebSocket ', Bind, ' -> ', Host,
        ' with authentication');
    if AllowUnverified then
      WriteLn('PASS: optional verification, explicitly granted input/clipboard and revocation');
  finally
    Client.Free;
    Server.Free;
    if T <> nil then
      T.Close;
    T := nil;
    Listener.Close;
    Listener := nil;
  end;
  BudgetStats := Budget.Stats;
  Check((BudgetStats.Used = 0) and (BudgetStats.Peak > 0) and
    (BudgetStats.Peak <= BudgetStats.Limit), 'WebSocket shared budget accounting');
end;

var
  TestHost: string;
begin
  TestSession(False, '127.0.0.1', '127.0.0.1', '', '', '');
  // Always exercise wildcard binding. Set the test host to a real local LAN
  // address to exercise the non-loopback client path as well.
  TestHost := GetEnvironmentVariable('LAZDESK_WS_TEST_HOST');
  if TestHost = '' then
    TestHost := '127.0.0.1';
  TestSession(False, '0.0.0.0', TestHost, '', '', '', True);
  if ParamCount <> 0 then
  begin
    if ParamCount <> 4 then
      raise ELazDesk.Create('Usage: test_ws [host cert.pem key.pem ca.pem]');
    TestSession(True, '127.0.0.1', ParamStr(1), ParamStr(2), ParamStr(3), ParamStr(4));
  end;
end.

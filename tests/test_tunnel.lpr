program test_tunnel;

{$mode objfpc}
{$H+}
{$B-}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  SysUtils,
  mormot.core.base,
  mormot.net.tunnel,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.desktop,
  lazdesk.codec,
  lazdesk.input,
  lazdesk.pipeline,
  lazdesk.protocol,
  lazdesk.security,
  lazdesk.security.mormot,
  lazdesk.transport,
  lazdesk.tunnel.websocket,
  lazdesk.tunnel.relay,
  lazdesk.session;

type
  TAgentOpen = class(TThread)
  private
    FLink: TLdWebSocketTunnel;
    FSecret: RawUtf8;
  protected
    procedure Execute; override;
  public
    ErrorText: string;
    constructor Create(Link: TLdWebSocketTunnel; const Secret: RawUtf8);
  end;

  TMockInput = class(TInterfacedObject, ILdInputInjector)
  public
    Count, Released: Integer;
    Last: TLdInputEvent;
    function Inject(const E: TLdInputEvent): TLdStatus;
    procedure ReleaseAll;
  end;

  TMockGuard = class(TInterfacedObject, ILdDesktopGuard)
  public
    Access: TLdStatus;
    function CheckAccess: TLdStatus;
  end;

procedure Check(Condition: Boolean; const Msg: string);
begin
  if not Condition then
    raise ELazDesk.Create(Msg);
end;

constructor TAgentOpen.Create(Link: TLdWebSocketTunnel; const Secret: RawUtf8);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FLink := Link;
  FSecret := Secret;
end;

procedure TAgentOpen.Execute;
begin
  try
    Check(FLink.WaitForPeer(LD_TUNNEL_HANDSHAKE_MS), 'Agent handshake timeout');
    FLink.OpenAgent(FSecret);
  except
    on E: Exception do
      ErrorText := E.Message;
  end;
end;

function TMockInput.Inject(const E: TLdInputEvent): TLdStatus;
begin
  Last := E;
  Inc(Count);
  Result := lsOk;
end;

procedure TMockInput.ReleaseAll;
begin
  Inc(Released);
end;

function TMockGuard.CheckAccess: TLdStatus;
begin
  Result := Access;
end;

procedure TestTunnel(const Port, RelaySecret: RawUtf8; WrongSecret: Boolean;
  AllowUnverified: Boolean = False);
var
  Agent, Console: TLdWebSocketTunnel;
  Worker: TAgentOpen;
  SessionID: TTunnelSession;
  Secret, ConsoleSecret: RawUtf8;
  Token: RawByteString;
  Server: TLdRemoteServer;
  Client: TLdRemoteClient;
  Sink: ILdFrameSink;
  Latest: TLdLatestFrame;
  Input: ILdInputInjector;
  Mock: TMockInput;
  GuardObj: TMockGuard;
  Guard: ILdDesktopGuard;
  P: TLdPermissions;
  Frame: TLdFrame;
  Event: TLdInputEvent;
  Deadline: QWord;
  ConsoleError: string;
begin
  Agent := nil;
  Console := nil;
  Worker := nil;
  Server := nil;
  Client := nil;
  ConsoleError := '';
  try
    Secret := RawUtf8(RandomToken);
    ConsoleSecret := Secret;
    if WrongSecret then
      ConsoleSecret := RawUtf8(RandomToken);
    Token := RandomToken;
    Agent := TLdWebSocketTunnel.Create('127.0.0.1', Port, RelaySecret, True);
    Console := TLdWebSocketTunnel.Create('127.0.0.1', Port, RelaySecret, False);
    SessionID := Agent.PrepareAgent;
    Check(SessionID <> 0, 'Missing session ID');
    Check(not Agent.WaitForPeer(0), 'Handshake before console acceptance');
    Worker := TAgentOpen.Create(Agent, Secret);
    Worker.Start;
    try
      Console.OpenConsole(SessionID, ConsoleSecret);
    except
      on E: Exception do
        ConsoleError := E.Message;
    end;
    Worker.WaitFor;
    if WrongSecret then
    begin
      Check((ConsoleError <> '') and (Worker.ErrorText <> ''),
        'Wrong end-to-end secret was not rejected by both peers');
      Check(not Agent.IsDirect and not Console.IsDirect,
        'A wrong secret exposed a direct media channel');
      WriteLn('PASS: independent end-to-end secret rejected');
      Exit;
    end;
    Check(ConsoleError = '', 'Console OpenDirect: ' + ConsoleError);
    Check(Worker.ErrorText = '', 'Agent OpenDirect: ' + Worker.ErrorText);
    Check(Agent.IsDirect and Console.IsDirect, 'A local TCP forwarder was created');
    Check(SecureChannel(Agent.Transport) and SecureChannel(Console.Transport),
      'Tunnel not marked as authenticated and encrypted');

    P := [lpView, lpKeyboard, lpMouse];
    Mock := TMockInput.Create;
    Input := Mock;
    Latest := TLdLatestFrame.Create;
    Sink := Latest;
    Server := TLdRemoteServer.Create(CreateSyntheticCapture(128, 64),
      CreateEncoder(lcRaw), CreateTokenAuthenticator(Token, P),
      CreateFixedAuthorization(P), 15, Input);
    GuardObj := TMockGuard.Create;
    Guard := GuardObj;
    if AllowUnverified then
      GuardObj.Access := lsUnsupported
    else
      GuardObj.Access := lsOk;
    Server.SetDesktopGuard(Guard, AllowUnverified);
    Server.EnableDamage(True);
    Server.AddPeer(Agent.Transport);
    Client := TLdRemoteClient.Create(Console.Transport, CreateProtocol,
      Sink, Token, lcRaw, P);
    Deadline := GetTickCount64 + 10000;
    repeat
      Server.Step;
      Require(Client.Poll, 'Client poll');
      if Latest.Snapshot(Frame) then
        Break;
      Sleep(5);
    until GetTickCount64 >= Deadline;
    Check((Client.State = ssActive) and Latest.Snapshot(Frame) and ValidFrame(Frame),
      'No synthetic desktop received through WebSocket OpenDirect');

    // The input follows the frame ACK in the same ordered channel.
    Event := Default(TLdInputEvent);
    Event.Kind := ikMove;
    Event.X := 1234;
    Event.Y := 4321;
    Require(Client.SendInput(Event), 'Send input');
    Deadline := GetTickCount64 + 5000;
    repeat
      Server.Step;
      Require(Client.Poll, 'Client poll');
      if Mock.Count <> 0 then
        Break;
      Sleep(5);
    until GetTickCount64 >= Deadline;
    Check((Mock.Count = 1) and (Mock.Last.X = Event.X) and
      (Mock.Last.Y = Event.Y), 'Input did not reach mock injector');

    // Explicit denial must revoke even when verification was optional.
    if AllowUnverified then
    begin
      GuardObj.Access := lsDenied;
      Check((Server.Step = lsDenied) and Server.Stopped,
        'Unverified encrypted share was not revoked');
    end;
    // Closing the viewer must revoke the server session and release input.
    FreeAndNil(Client);
    Console.Close;
    Deadline := GetTickCount64 + 5000;
    repeat
      Server.Step;
      if Server.ClientCount = 0 then
        Break;
      Sleep(5);
    until GetTickCount64 >= Deadline;
    Check((Server.ClientCount = 0) and (Mock.Released > 0),
      'Closed tunnel did not release server session/input');
    Check(not Agent.Alive, 'Agent tunnel still alive after closure');
    WriteLn('PASS: synthetic video, ACK, input, closure; both local ports = 0');
    if AllowUnverified then
      WriteLn('PASS: optional session verification over OpenDirect and explicit revocation');
  finally
    // Wait for owner hand-off before destroying the callback and REST client.
    Worker.Free;
    Client.Free;
    Server.Free;
    Console.Free;
    Agent.Free;
  end;
end;

procedure TestPendingCancel(const Port, RelaySecret: RawUtf8);
var
  Agent, Console: TLdWebSocketTunnel;
  ID: TTunnelSession;
  Rejected: Boolean;
begin
  Agent := nil;
  Console := nil;
  try
    Agent := TLdWebSocketTunnel.Create('127.0.0.1', Port, RelaySecret, True);
    ID := Agent.PrepareAgent;
    Check(not Agent.WaitForPeer(25), 'Unexpected handshake');
    Agent.Close;
    Console := TLdWebSocketTunnel.Create('127.0.0.1', Port, RelaySecret, False);
    Rejected := False;
    try
      Console.OpenConsole(ID, RawUtf8(RandomToken));
    except
      on E: Exception do
        Rejected := True;
    end;
    Check(Rejected, 'Cancelled session accepted');
    WriteLn('PASS: pending agent registration cancelled');
  finally
    Console.Free;
    Agent.Free;
  end;
end;

procedure Run;
var
  Relay: TLdTunnelRelay;
  RelaySecret, Port: RawUtf8;
begin
  RelaySecret := RawUtf8(RandomToken);
  Port := '18444';
  if ParamCount > 0 then
    Port := RawUtf8(ParamStr(1));
  Relay := TLdTunnelRelay.Create('127.0.0.1:' + Port, RelaySecret);
  try
    TestPendingCancel(Port, RelaySecret);
    TestTunnel(Port, RelaySecret, False);
    TestTunnel(Port, RelaySecret, True);
    TestTunnel(Port, RelaySecret, False, True);
  finally
    Relay.Free;
  end;
end;

begin
  Run;
end.

program test_ws_cleartext;

{$mode objfpc}{$H+}{$B-}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.options,
  lazdesk.render,
  lazdesk.sharing,
  lazdesk.viewer,
  lazdesk.transport,
  lazdesk.transport.websocket;

const
  /// Synthetic loopback test only, never a deployment credential.
  Token = 'test-only-credential-0123456789-abcdefgh';
  WrongToken = 'test-only-wrong-token-0123456789-abcdefgh';

procedure Check(Value: Boolean; const Reason: string);
begin
  if not Value then
    raise Exception.Create(Reason);
end;

procedure OpenPair(const Listener: ILdListener; const Port: string; out Host, Client: ILdTransport);
var
  S: TLdStatus;
  Deadline: QWord;
begin
  Host := nil;
  Client := ConnectWebSocket('127.0.0.1', Port, '', False);
  Deadline := GetTickCount64 + 5000;
  repeat
    S := Listener.Accept(Host);
    if S = lsOk then
      Break;
    if S <> lsAgain then
      Require(S, 'Accept loopback client');
    Sleep(5);
  until GetTickCount64 >= Deadline;
  Check(Host <> nil, 'No accepted WebSocket');
  Check((Host.Security = csUnprotected) and (Client.Security = csUnprotected),
    'Cleartext channels must not report TLS');
end;

procedure ClosePair(var Host, Client: ILdTransport);
begin
  if Client <> nil then
    Client.Close;
  if Host <> nil then
    Host.Close;
  Client := nil;
  Host := nil;
end;

procedure Run;
var
  Listener: ILdListener;
  Host, Client: ILdTransport;
  Options: TLdOptions;
  Sharing: TLdSharing;
  Viewer: TLdViewer;
  Latest: TLdLatestFrame;
  Sink: ILdFrameSink;
  F: TLdFrame;
  Rejected: Boolean;
  Deadline: QWord;
  S: TLdStatus;
  Port: string;
  P: Integer;
begin
  Check((ParamCount = 2) and TryStrToInt(ParamStr(1), P) and
    (P >= 1) and (P <= 65535), 'Usage: test_ws_cleartext PORT PRIVATE_AUDIT_DIR');
  Port := IntToStr(P);
  Sharing := nil;
  Viewer := nil;
  Options := DefaultOptions;
  Check(not Options.AllowUnprotected, 'Unsafe sharing default');
  Listener := ListenWebSocket('127.0.0.1', Port, '', '', '', 4, False);
  try
    Latest := TLdLatestFrame.Create;
    Sink := Latest;
    Viewer := TLdViewer.Create(Sink);
    Check(not Viewer.AllowUnprotected, 'Unsafe viewer default');
    Sharing := TLdSharing.Create(CreateSyntheticCapture(320,180), Options);
    Sharing.AuditDirectory := ParamStr(2);
    Sharing.Start;
    OpenPair(Listener, Port, Host, Client);
    Rejected := False;
    try
      Sharing.AddPeer(Host, Token, 'test helper');
    except
      on E: ELazDesk do
        Rejected := E.Message = 'Protected transport required';
    end;
    Check(Rejected and (Sharing.ClientCount = 0), 'Default server accepted cleartext');
    ClosePair(Host, Client);
    OpenPair(Listener, Port, Host, Client);
    Rejected := False;
    try
      Viewer.Connect(Client, Token);
    except
      on E: ELazDesk do
        Rejected := E.Message = 'Protected unused transport required';
    end;
    Check(Rejected and (Viewer.State = vsDisconnected), 'Default viewer accepted cleartext');
    ClosePair(Host, Client);
    FreeAndNil(Sharing);

    Options.AllowUnprotected := True;
    Sharing := TLdSharing.Create(CreateSyntheticCapture(320,180), Options);
    Sharing.AuditDirectory := ParamStr(2);
    Sharing.Start;
    Viewer.AllowUnprotected := True;
    OpenPair(Listener, Port, Host, Client);
    Sharing.AddPeer(Host, Token, 'test helper (wrong token)');
    Viewer.Connect(Client, WrongToken);
    Deadline := GetTickCount64 + 5000;
    repeat
      Require(Sharing.Step, 'Sharing step');
      Viewer.Step;
      if (Sharing.ClientCount = 0) and (Viewer.State = vsDisconnected) then
        Break;
      Sleep(5);
    until GetTickCount64 >= Deadline;
    Check((Sharing.ClientCount = 0) and (Viewer.State = vsDisconnected) and
      not Latest.Snapshot(F), 'Cleartext bypassed token authentication');
    ClosePair(Host, Client);

    OpenPair(Listener, Port, Host, Client);
    Sharing.AddPeer(Host, Token, 'test helper (correct token)');
    Viewer.Connect(Client, Token);
    // Withhold all viewer feedback until several images have been sent.
    Deadline := GetTickCount64 + 5000;
    repeat
      Require(Sharing.Step,'WebSocket pipeline');
      Sleep(5);
    until (Sharing.NetworkMetrics.VideoFrames >= QWord(Options.MaxFramesInFlight)) or
      (GetTickCount64 >= Deadline);
    Check((Sharing.ClientCount = 1) and (Sharing.Peers[0].FramesInFlight = Options.MaxFramesInFlight)
      and (Sharing.Peers[0].LastAckSequence = 0), 'WebSocket did not fill window');
    Deadline := GetTickCount64 + 10000;
    repeat
      Require(Sharing.Step, 'Sharing step');
      S := Viewer.Step;
      if not (S in [lsOk, lsAgain]) then
        Require(S, 'Viewer step');
      if Latest.Snapshot(F) and (Sharing.Metrics.AckedFrames >= 3) and
        (Viewer.NetworkMetrics.RoundTripTime.Count > 0) and
        (Sharing.NetworkMetrics.RoundTripTime.Count > 0) and
        (Viewer.NetworkMetrics.VideoReceiveMbps > 0) and
        (Sharing.NetworkMetrics.VideoSendMbps > 0) then
        Break;
      Sleep(5);
    until GetTickCount64 >= Deadline;
    Check(Latest.Snapshot(F) and ValidFrame(F), 'No decoded loopback image');
    Check((Viewer.NetworkMetrics.RoundTripTime.Count > 0) and
      (Sharing.NetworkMetrics.RoundTripTime.Count > 0) and
      (Viewer.NetworkMetrics.VideoReceiveMbps > 0) and (Sharing.NetworkMetrics.VideoSendMbps > 0),
      'No WebSocket RTT or video measurements');
    Check((Sharing.Metrics.AckedFrames >= 3) and (Viewer.Metrics.NackedFrames = 0),
      'WebSocket did not drain window');
    WriteLn('PASS: WebSocket RTT and video rates in both endpoint snapshots');
    Check(not Viewer.ControlEnabled and (Viewer.Permissions = [lpView]),
      'Viewing consent unexpectedly granted control');
    Rejected := False;
    try
      Viewer.AllowUnprotected := False;
    except
      on ELazDesk do
        Rejected := True;
    end;
    Check(Rejected, 'Live viewer channel policy change accepted');
    Viewer.Disconnect;
    Sharing.Stop;
    WriteLn('PASS: cleartext default denial, explicit opt-in, token and viewing consent');
  finally
    Viewer.Free;
    Sharing.Free;
    ClosePair(Host, Client);
    Listener.Close;
  end;
end;

begin
  try
    Run;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      ExitCode := 1;
    end;
  end;
end.

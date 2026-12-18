program test_network_metrics;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.metrics, lazdesk.protocol, lazdesk.options,
  lazdesk.capture, lazdesk.render, lazdesk.transport, lazdesk.transport.memory,
  lazdesk.sharing, lazdesk.viewer;

const
  Key = 'network-test-only-credential-0123456789-abcdefgh';

procedure Check(OK: Boolean; const Reason: string);
begin
  if not OK then raise Exception.Create(Reason);
end;

procedure TestTimers;
var
  M: TLdNetworkMeter;
  N: TLdNetworkMetrics;
  P: TLdRttProbe;
  I: Integer;
  ID, Old, T: QWord;
begin
  M.Reset(100);
  M.Sent(1250000,625000);
  M.Received(625000);
  M.VideoReceived(312500);
  for I := 1 to 30 do M.Frame;
  M.Tick(1099);
  Check(M.Snapshot(1099,0,True).RateIntervalMs = 0, 'Early rate');
  M.Tick(1350);
  M.Reply(1351,0);
  M.Reply(1352,12);
  N := M.Snapshot(1358,1,True);
  Check((N.RateIntervalMs = 1250) and (Abs(N.SendMbps-8)<0.00001) and
    (Abs(N.VideoSendMbps-4)<0.00001) and (Abs(N.ReceiveMbps-4)<0.00001) and
    (Abs(N.VideoReceiveMbps-2)<0.00001) and (Abs(N.VideoFPS-24)<0.00001),
    'Rates must use the actual elapsed time');
  Check((N.LastRttAgeMs = 6) and (MeanMs(N.RoundTripTime) = 6) and
    (N.PingsPending = 1), 'RTT snapshot');
  M.Tick(2350);
  N := M.Snapshot(2350,0,True);
  Check((N.VideoFrames = 30) and (N.VideoFPS = 0) and (N.SendMbps = 0) and
    (N.VideoReceiveMbps = 0) and (N.SentBytes = 1250000), 'Idle window');

  P := Default(TLdRttProbe);
  Check(P.Due(0,ID) and (ID <> 0), 'No first ping');
  P.Sent(0);
  Check(not P.Accept(ID+1,12,T) and P.Pending, 'Unmatched pong');
  Check(P.Accept(ID,12,T) and (T = 12), 'Correlated pong');
  Check(not P.Accept(ID,14,T), 'Duplicate pong');
  Check(not P.Due(1999,ID) and P.Due(2000,ID), 'Probe cadence');
  P.Sent(2000);
  Check(not P.Due(4000,Old), 'Overlapping pings');
  Check(not P.Accept(ID,7000,T) and P.Expire(7000) and not P.Expire(7001),
    'Expired pong or repeated timeout');
  Check(P.Due(7001,Old), 'No retry');
  P.Sent(7001);
  P.Cancel;
  Check(P.Due(7002,ID) and (ID <> Old), 'Reset reused ID');
  P.Sent(7002);
  Check(not P.Accept(Old,7002,T) and P.Accept(ID,7002,T) and (T = 0),
    'Stale reply after reset or valid zero RTT rejected');
  Check(not UnpackProbe(PackAck(0),T) and not UnpackProbe('abc',T) and
    not UnpackProbe(PackAck(1)+'x',T), 'Invalid probe');
end;

procedure TestProtocol;
var
  A, B: ILdTransport;
  V: TLdViewer;
  Proto: ILdProtocol;
  Msg: TLdMessage;
  Wire: RawByteString;
begin
  Proto := CreateProtocol;
  Wire := Proto.Pack(mkPing,PackAck(1));
  Wire[3] := AnsiChar(LDVersion-1);
  Check(not Proto.Unpack(Wire,Msg), 'Accepted earlier protocol');
  V := TLdViewer.Create(TLdLatestFrame.Create);
  try
    CreateMemoryPair(A,B);
    V.Connect(B,Key);
    Require(A.Send(Proto.Pack(mkPing,PackAck(1))),'pre-auth ping');
    Check((V.Step = lsClosed) and (V.NetworkMetrics.PingsSent = 0),
      'Probed before authentication');
    CreateMemoryPair(A,B,1);
    V.Connect(B,Key);
    // Leave hello in the outgoing queue, so no ping can be sent.
    Require(A.Send(Proto.Pack(mkAccepted,AnsiChar(PermissionBits([lpView])))), 'accept');
    Require(V.Step,'full queue');
    Check((V.NetworkMetrics.PingsSent = 0) and (V.NetworkMetrics.PingsPending = 0)
      and (V.NetworkMetrics.SentBytes = Length(Key)+8), 'Counted failed send');
    Require(A.Receive(Wire),'hello');
    V.ResetMetrics;
    Require(V.Step,'first probe');
    Require(A.Receive(Wire),'probe');
    Check(Proto.Unpack(Wire,Msg) and (Msg.Kind = mkPing), 'Missing probe');
    V.ResetMetrics;
    Require(A.Send(Proto.Pack(mkPong,Msg.Data)),'old pong');
    Require(V.Step,'stale pong');
    Check((V.NetworkMetrics.RoundTripTime.Count = 0) and
      (V.NetworkMetrics.PingsPending = 1), 'Old pong accepted');
    Require(A.Send(Proto.Pack(mkPong,#0)),'bad pong');
    Check(V.Step = lsClosed, 'Malformed pong accepted');
  finally
    V.Free;
  end;
end;

procedure TestPeers;
var
  A, B: ILdTransport;
  S: TLdSharing;
  V, W: TLdViewer;
  Peers: TLdPeers;
  N, X, Y: TLdNetworkMetrics;
  Deadline: QWord;

  procedure Pump;
  begin
    Require(S.Step,'sharing');
    Require(V.Step,'viewer 1');
    Require(W.Step,'viewer 2');
    Sleep(3);
  end;

begin
  S := TLdSharing.Create(CreateSyntheticCapture(320,180),DefaultOptions);
  V := TLdViewer.Create(TLdLatestFrame.Create);
  W := TLdViewer.Create(TLdLatestFrame.Create);
  try
    S.AuditDirectory := ParamStr(1);
    S.Start;
    CreateMemoryPair(A,B);
    S.AddPeer(A,Key+'1','test 1');
    V.Connect(B,Key+'1');
    CreateMemoryPair(A,B);
    S.AddPeer(A,Key+'2','test 2');
    W.Connect(B,Key+'2');
    Deadline := GetTickCount64 + 5000;
    repeat
      Pump;
      N := S.NetworkMetrics;
    until ((V.NetworkMetrics.RateIntervalMs > 0) and (W.NetworkMetrics.RateIntervalMs > 0)
      and (N.RoundTripTime.Count >= 2)) or (GetTickCount64 >= Deadline);
    Peers := S.Peers;
    Check(Length(Peers) = 2,'Peer count');
    X := Peers[0].NetworkMetrics;
    Y := Peers[1].NetworkMetrics;
    Check((N.SentBytes = X.SentBytes+Y.SentBytes) and
      (N.ReceivedBytes = X.ReceivedBytes+Y.ReceivedBytes) and
      (N.VideoSentBytes = X.VideoSentBytes+Y.VideoSentBytes) and
      (N.VideoFrames = X.VideoFrames+Y.VideoFrames) and
      (N.RoundTripTime.Count = X.RoundTripTime.Count+Y.RoundTripTime.Count) and
      (X.RoundTripTime.Count > 0) and (Y.RoundTripTime.Count > 0), 'Host totals');
    Check((V.NetworkMetrics.RoundTripTime.Count > 0) and
      (W.NetworkMetrics.RoundTripTime.Count > 0) and (N.VideoSendMbps > 0) and
      (N.SendMbps > N.VideoSendMbps) and (V.NetworkMetrics.VideoReceiveMbps > 0)
      and (Y.VideoFPS > 0), 'Missing active samples');
    Check((X.SentBytes = V.NetworkMetrics.ReceivedBytes) and
      (Y.SentBytes = W.NetworkMetrics.ReceivedBytes) and
      (X.VideoSentBytes = V.NetworkMetrics.VideoReceivedBytes) and
      (Y.VideoSentBytes = W.NetworkMetrics.VideoReceivedBytes) and
      (X.VideoFrames = V.NetworkMetrics.VideoFrames), 'Transport parity');

    S.Pause;
    Pump;
    Pump;
    S.ResetMetrics;
    V.ResetMetrics;
    W.ResetMetrics;
    Check((S.NetworkMetrics.SentBytes = 0) and (V.NetworkMetrics.VideoFrames = 0)
      and (S.NetworkMetrics.RateIntervalMs = 0), 'Reset');
    Pump;
    Pump;
    Pump;
    N := S.NetworkMetrics;
    Check((N.RoundTripTime.Count >= 2) and (V.NetworkMetrics.RoundTripTime.Count > 0)
      and (N.VideoSentBytes = 0) and (N.SentBytes > 0), 'RTT during pause');
    V.Disconnect;
    Check((V.NetworkMetrics.RateIntervalMs = 0) and (V.NetworkMetrics.PingsPending = 0)
      and (V.NetworkMetrics.SentBytes > 0), 'Disconnected snapshot');
    Require(S.Step,'remove peer');
    Check((Length(S.Peers) = 1) and (S.NetworkMetrics.SentBytes >= N.SentBytes),
      'Removed peer missing from totals');
  finally
    W.Free;
    V.Free;
    S.Free;
  end;
end;

type
  TGateTransport = class(TInterfacedObject,ILdTransport)
    Inner: ILdTransport;
    Blocked: Boolean;
    function Send(const Data: RawByteString): TLdStatus;
    function Receive(out Data: RawByteString): TLdStatus;
    function Connected: Boolean;
    function Security: TLdChannelSecurity;
    function MaxMessage: Integer;
    procedure Close;
  end;

function TGateTransport.Send(const Data: RawByteString): TLdStatus;
begin
  if Blocked then Exit(lsFull);
  Result := Inner.Send(Data);
end;
function TGateTransport.Receive(out Data: RawByteString): TLdStatus;
begin Result := Inner.Receive(Data); end;
function TGateTransport.Connected: Boolean;
begin Result := Inner.Connected; end;
function TGateTransport.Security: TLdChannelSecurity;
begin Result := Inner.Security; end;
function TGateTransport.MaxMessage: Integer;
begin Result := Inner.MaxMessage; end;
procedure TGateTransport.Close;
begin Inner.Close; end;

procedure TestFeedbackRetry;
var
  A,B,Port: ILdTransport;
  Gate: TGateTransport;
  S: TLdSharing;
  V: TLdViewer;
  O: TLdOptions;
  Deadline: QWord;
  procedure Pump;
  begin
    Require(S.Step,'sharing with feedback blocked');
    Require(V.Step,'viewer with feedback blocked');
    Sleep(2);
  end;
begin
  O := DefaultOptions;
  O.FPS := 60;
  O.MaxFramesInFlight := 8;
  S := TLdSharing.Create(CreateSyntheticCapture(320,180),O);
  V := TLdViewer.Create(TLdLatestFrame.Create);
  try
    S.AuditDirectory := ParamStr(1);
    S.Start;
    CreateMemoryPair(A,B,64);
    Gate := TGateTransport.Create;
    Gate.Inner := B;
    Port := Gate;
    S.AddPeer(A,Key+'-feedback','feedback retries');
    V.Connect(Port,Key+'-feedback');
    Gate.Blocked := True;
    Deadline := GetTickCount64+500;
    repeat Pump until GetTickCount64>=Deadline;
    Check((V.State=vsConnected) and (V.Metrics.AppliedFrames>0) and
      (V.Metrics.FeedbackRetries>0) and (S.Peers[0].LastAckSequence=0),'Feedback backpressure closed or falsely credited');
    Gate.Blocked := False;
    Deadline := GetTickCount64+3000;
    repeat Pump until (S.Peers[0].LastPresentedSequence>0) or (GetTickCount64>=Deadline);
    Check((S.ClientCount=1) and (S.Peers[0].LastAckSequence>0) and
      (S.Peers[0].LastPresentedSequence>0) and (V.Metrics.NackedFrames=0),'Feedback retry broke order');
  finally
    V.Free;
    S.Free;
  end;
end;


begin
  TestTimers;
  TestProtocol;
  TestPeers;
  TestFeedbackRetry;
  WriteLn('PASS: RTT correlation, timeouts, rates, backpressure, two peers and paused video');
end.

program test_flights;

{$mode objfpc}{$H+}{$B-}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.options, lazdesk.capture, lazdesk.render,
  lazdesk.transport, lazdesk.transport.memory, lazdesk.sharing, lazdesk.sharing.peer, lazdesk.viewer,
  lazdesk.protocol, lazdesk.serialization, lazdesk.video.fragments;

const
  Credential = 'memory-only-flight-test-0123456789-abcdefgh';

type
  TChanges = class(TInterfacedObject, ILdCapture)
    Image: TLdFrame;
    function Next(out Frame: TLdFrame): TLdStatus;
    function Backend: string;
    function Capabilities: TLdCapabilities;
    procedure Close;
  end;

function TChanges.Next(out Frame: TLdFrame): TLdStatus;
begin
  Inc(Image.Info.Sequence);
  Image.Info.TimeMs := GetTickCount64;
  Image.Pixels[1] := AnsiChar((Image.Info.Sequence * 77) mod 256);
  Frame := Image;
  Result := lsOk;
end;

function TChanges.Backend: string;
begin
  Result := 'changes';
end;

function TChanges.Capabilities: TLdCapabilities;
begin
  Result := [capCapture];
end;

procedure TChanges.Close;
begin
end;

procedure Check(OK: Boolean; const Reason: string);
begin
  if not OK then raise Exception.Create(Reason);
end;

procedure Run(Window: Integer; Corrupt, InvalidAck: Boolean);
var
  S: TLdSharing;
  V: TLdViewer;
  O: TLdOptions;
  Source: TChanges;
  Sink: TLdLatestFrame;
  A, U, D, B: ILdTransport;
  Proto: ILdProtocol;
  I: Integer;
  Deadline, Seq, Prior, Last: QWord;
  R: TLdFrame;
  P: TLdPeerInfo;
  Broken: Boolean;
  ReplyWire: RawByteString;
  ProgressMsg: TLdMessage;

  procedure ForwardMessages(const FromPort, ToPort: ILdTransport; Down: Boolean);
  var
    Wire: RawByteString;
    M: TLdMessage;
  begin
    while FromPort.Receive(Wire) = lsOk do
    begin
      Check(Proto.Unpack(Wire,M),'Envelope');
      if Down and (M.Kind = mkVideoFragment) and (Get32(M.Data,14) = 0) then
      begin
        Check(VideoFragmentSequence(M.Data,Seq) and (Seq > Prior),'Replayed sequence');
        if Ord(M.Data[1]) = Ord(mkDelta) then
          Check(Get64(M.Data,LDVideoFragmentHeader+1) = Prior,'Wrong delta base');
        Prior := Seq;
        if Corrupt and not Broken then
        begin
          // Corrupt the JPEG signature, preserving the envelope and sequence.
          Check(Ord(M.Data[1]) = Ord(mkFrame),'First body is not full');
          M.Data[LDVideoFragmentHeader+36] := #0;
          Wire := Proto.Pack(M.Kind,M.Data);
          Broken := True;
        end;
      end;
      Require(ToPort.Send(Wire),'Relay');
    end;
  end;

  procedure FillWindow;
  begin
    Deadline := GetTickCount64 + 4000;
    repeat
      Require(S.Step,'Fill sender');
      P := S.Peers[0];
      if P.FramesInFlight = Window then Break;
      Sleep(2);
    until GetTickCount64 >= Deadline;
    Check(P.WaitingAck and (P.FramesInFlight = Window) and
      (P.BufferedVideoBytes > 0) and (P.BufferedVideoBytes <= LDMaxVideoBody) and
      (P.InFlightBytes <= LDVideoWindow*LDVideoChunk),'Missing bound');
    Sleep(22);
    Require(S.Step,'Check saturated window');
    Check(S.Peers[0].LastScheduledSequence = P.LastScheduledSequence,'Window overflow');
  end;

begin
  O := DefaultOptions;
  O.MaxFramesInFlight := Window;
  O.TileSize := 64;
  O.FPS := 60;
  Source := TChanges.Create;
  Source.Image := NewFrame(320,192,pfRGB24,1,1);
  for I := 1 to Length(Source.Image.Pixels) do
    Source.Image.Pixels[I] := AnsiChar((I div 11) mod 256);
  Proto := CreateProtocol;
  S := TLdSharing.Create(Source,O);
  Sink := TLdLatestFrame.Create;
  V := TLdViewer.Create(Sink);
  try
    Prior := 0;
    Broken := False;
    S.AuditDirectory := ParamStr(1);
    S.Start;
    CreateMemoryPair(A,U,64);
    CreateMemoryPair(D,B,64);
    S.AddPeer(A,Credential,'pipeline');
    V.Connect(B,Credential);
    ForwardMessages(D,U,False);
    FillWindow;
    Check((P.LastAckSequence = 0) and (P.Metrics.FullFrames = 1) and
      (P.Metrics.DeltaFrames = QWord(Window-1)), 'Expected full plus chained deltas before ACK');
    Last := P.LastScheduledSequence;
    ForwardMessages(U,D,True);
    Deadline := GetTickCount64+4000;
    repeat
      Require(V.Step,'Receive several images');
      Sleep(1);
    until (V.NetworkMetrics.VideoFrames=QWord(Window)) or (GetTickCount64>=Deadline);
    Check((V.StreamInfo.MaxFramesInFlight = Window) and
      (V.NetworkMetrics.VideoFrames = QWord(Window)), 'Viewer failed to ingest window');
    Deadline := GetTickCount64+4000;
    while (V.PendingVideoFrames > 0) and (GetTickCount64 < Deadline) do
    begin
      Sleep(2);
      Require(V.Step,'Drain decoder');
    end;
    Check(V.PendingVideoFrames = 0,'Stalled decoder');
    if InvalidAck then
    begin
      // Even if all fragment credits are valid, only the head can retire.
      while D.Receive(ReplyWire) = lsOk do
        if Proto.Unpack(ReplyWire,ProgressMsg) and (ProgressMsg.Kind = mkVideoProgress) then
          Require(U.Send(ReplyWire),'Progress');
      Require(U.Send(Proto.Pack(mkFrameAck,PackAck(Last))),'Wrong ACK');
      Require(S.Step,'Reject ACK');
      Check(S.ClientCount = 0,'Accepted out-of-order ACK');
      Exit;
    end;
    if Corrupt then
      Check(Broken and (V.Metrics.NackedFrames = QWord(Window)) and
        (V.DisplayedSequence = 0) and not Sink.Snapshot(R),'Broken delta chain published')
    else
      Check((V.DisplayedSequence = Last) and (V.Metrics.AppliedFrames = QWord(Window)) and
        (V.Metrics.PresentedFrames+V.Metrics.CoalescedFrames = QWord(Window))
        and (V.Metrics.NackedFrames = 0),'Missing presentation');
    ForwardMessages(D,U,False);
    Deadline := GetTickCount64+4000;
    repeat
      Require(S.Step,'Process feedback');
      Sleep(1);
    until (S.Peers[0].Metrics.AckTime.Count>=QWord(Window)) or (GetTickCount64>=Deadline);
    Check(S.Peers[0].Metrics.AckTime.Count = QWord(Window),'Missing per-frame ACK timings');
    if Corrupt then
    begin
      Deadline := GetTickCount64+4000;
      repeat
        ForwardMessages(U,D,True);
        Require(V.Step,'Recovery viewer');
        ForwardMessages(D,U,False);
        Require(S.Step,'Recovery host');
        Sleep(2);
      until (S.Peers[0].LastAckSequence > Last) or (GetTickCount64 >= Deadline);
      Check((V.DisplayedSequence > Last) and (V.Metrics.FullFrames > 0) and
        (V.Metrics.NackedFrames = QWord(Window)), 'No JPEG repair');
    end;
    FillWindow;
    ForwardMessages(U,D,True);
    Require(V.Step,'Start decoding before pause');
    S.Pause;
    Require(S.Step,'Cancel window');
    ForwardMessages(U,D,True);
    Require(V.Step,'Cancel decode');
    Check((V.PendingVideoFrames = 0) and not Sink.Snapshot(R) and
      (S.Peers[0].FramesInFlight = 0) and (S.Peers[0].BufferedVideoBytes = 0),
      'Epoch leaked queue or pixels');
    ForwardMessages(D,U,False);
    Require(U.Send(Proto.Pack(mkFrameAck,PackAck(P.LastScheduledSequence))),'Late ACK');
    Require(S.Step,'Drain old feedback');
    Check((S.ClientCount = 1) and (S.Peers[0].LastAckSequence = 0),'Old epoch feedback');
    S.Resume;
    O.MaxFramesInFlight := 1;
    S.Options := O;
    Deadline := GetTickCount64+4000;
    repeat
      Require(S.Step,'Resume');
      Sleep(1);
    until (S.Peers[0].FramesInFlight = 1) or (GetTickCount64 >= Deadline);
    ForwardMessages(U,D,True);
    Require(V.Step,'Resume viewer');
    Check((S.Peers[0].FramesInFlight = 1) and (V.StreamInfo.MaxFramesInFlight = 1),
      'Live window setting');
  finally
    V.Free;
    S.Free;
  end;
end;

procedure TestSlowPeer;
var
  O: TLdOptions;
  S: TLdSharing;
  Fast, Slow: TLdViewer;
  A, B, C, D: ILdTransport;
  Deadline, SlowLast: QWord;
  Peers: TLdPeers;
begin
  O := DefaultOptions;
  O.FPS := 60;
  O.MaxFramesInFlight := 4;
  S := TLdSharing.Create(CreateSyntheticCapture(320,192),O);
  Fast := TLdViewer.Create(TLdLatestFrame.Create);
  Slow := TLdViewer.Create(TLdLatestFrame.Create);
  try
    S.AuditDirectory := ParamStr(1);
    S.Start;
    CreateMemoryPair(A,B,32);
    CreateMemoryPair(C,D,32);
    S.AddPeer(A,Credential+'-1','slow');
    S.AddPeer(C,Credential+'-2','fast');
    Slow.Connect(B,Credential+'-1');
    Fast.Connect(D,Credential+'-2');
    Deadline := GetTickCount64 + 5000;
    repeat
      Require(S.Step,'Host with slow viewer');
      Require(Fast.Step,'Fast viewer');
      Peers := S.Peers;
      Sleep(2);
    until (Peers[1].Metrics.AckedFrames >= 6) or (GetTickCount64 >= Deadline);
    Check((Peers[0].FramesInFlight = 4) and (Peers[0].LastAckSequence = 0)
      and (Peers[1].Metrics.AckedFrames >= 6), 'Slow viewer stalled the fast one');
    SlowLast := Peers[0].LastScheduledSequence;
    O.MaxFramesInFlight := 1;
    S.Options := O;
    Deadline := GetTickCount64 + 5000;
    repeat
      Require(S.Step,'Drain on shrink');
      Require(Fast.Step,'Fast viewer after shrink');
      Require(Slow.Step,'Slow viewer after shrink');
      Peers := S.Peers;
      Sleep(2);
    until ((Peers[0].LastAckSequence > SlowLast) and
      (Slow.StreamInfo.MaxFramesInFlight = 1)) or (GetTickCount64 >= Deadline);
    Check((Peers[0].LastAckSequence > SlowLast) and (Peers[0].FramesInFlight <= 1)
      and (Peers[1].FramesInFlight <= 1) and (Slow.StreamInfo.MaxFramesInFlight = 1)
      and (Slow.Metrics.NackedFrames = 0),'Live shrink discarded queued data');
  finally
    Fast.Free;
    Slow.Free;
    S.Free;
  end;
end;

// 100 KB images on a 1 MB/s link with a 30 ms round trip; injected clock.
procedure TestQueueLimit;
var
  P: TLdSharePeer;

  procedure Admit(At: QWord; Bytes: Integer);
  begin
    P.Flights[P.FlightCount].Transfer.Data := StringOfChar('x',Bytes);
    P.Flights[P.FlightCount].Transfer.Sent := Bytes;
    P.Flights[P.FlightCount].StartedAt := At;
    Inc(P.BufferedBytes,Bytes);
    Inc(P.FlightCount);
  end;

begin
  P := TLdSharePeer.Create;
  try
    P.Accepted := True;
    P.Delivery.Probed(30,True);
    Admit(1000,100000);
    Check(P.CanSchedule(3,1000),'Unknown rate must keep the frame window');
    P.AcknowledgeFirst(1130);
    Check((Abs(P.Delivery.BytesPerMs-1000)<1) and (P.FlightCount=0),'Delivery rate');
    Admit(2000,100000);
    Check((P.QueueDelay(2000)=100) and not P.CanSchedule(3,2000) and
      (P.Window(3,2000)=1),'Second large image queued behind the first');
    Check(P.CanSchedule(3,2060),'Link left idle at the end of a transfer');
    Admit(2060,100000);
    Check((P.QueueDelay(2060)=140) and not P.CanSchedule(3,2060),'Queued tail');
    P.AcknowledgeFirst(2130);
    Check((P.QueueDelay(2130)=70) and (P.QueueDelay(2300)=0),'Queue after an ACK');
    P.AcknowledgeFirst(2230);
    // Small updates never fill the link: the frame window alone applies.
    Admit(3000,1000);
    Admit(3010,1000);
    Check(P.CanSchedule(3,3010) and not P.CanSchedule(2,3010),'Small updates');
    // A probe behind an image measures the queue, not the path.
    P.Delivery.Probed(400,False);
    Check(P.Delivery.Rtt=30,'Loaded probe raised the round trip');
    P.Delivery.Probed(20,False);
    Check(P.Delivery.Rtt=20,'Lower round trip');
    P.Delivery.Probed(50,True);
    Check(P.Delivery.Rtt=50,'Changed route');
  finally
    P.Free;
  end;
end;

var
  Opt: TLdOptions;
begin
  Opt := DefaultOptions;
  Check(Opt.MaxFramesInFlight = 3,'Default window');
  Opt.MaxFramesInFlight := 0;
  Check(not ValidOptions(Opt),'Zero window');
  Opt.MaxFramesInFlight := LDMaxFramesInFlight+1;
  Check(not ValidOptions(Opt),'Oversized window');
  Run(1,False,False);
  Run(3,False,False);
  Run(8,False,False);
  Run(4,True,False);
  Run(3,False,True);
  TestSlowPeer;
  TestQueueLimit;
  WriteLn('PASS: bounded frame windows, delta chain, NACK repair, ACK order, cancellation and resize');
end.

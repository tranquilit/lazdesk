program memory_session;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.metrics, lazdesk.core, lazdesk.options, lazdesk.capture, lazdesk.render,
  lazdesk.sharing, lazdesk.viewer, lazdesk.transport, lazdesk.transport.memory;

const
  /// Fixed credential only for this process-local synthetic demonstration.
  Token = 'local-demo-only-0123456789-abcdefgh';
var
  S: TLdSharing;
  V: TLdViewer;
  L: TLdLatestFrame;
  Sink: ILdFrameSink;
  A,B: ILdTransport;
  F: TLdFrame;
  N: TLdNetworkMetrics;
  D: QWord;
begin
  L := TLdLatestFrame.Create;
  Sink := L;
  S := TLdSharing.Create(CreateSyntheticCapture(320,180),DefaultOptions);
  V := TLdViewer.Create(Sink);
  try
    if ParamStr(1) <> '' then S.AuditDirectory := ParamStr(1);
    S.Start;
    CreateMemoryPair(A,B);
    S.AddPeer(A,Token,'process-local demo');
    V.Connect(B,Token);
    D := GetTickCount64+10000;
    repeat
      Require(S.Step,'Share');
      Require(V.Step,'View');
      N := V.NetworkMetrics;
      if (N.RateIntervalMs > 0) and (N.RoundTripTime.Count > 0) and L.Snapshot(F) then Break;
      Sleep(5);
    until GetTickCount64 >= D;
    if not L.Snapshot(F) then raise ELazDesk.Create('No image received');
    WriteLn('Received ',F.Info.Width,'x',F.Info.Height);
    if (N.RateIntervalMs = 0) or (N.RoundTripTime.Count = 0) then
      raise ELazDesk.Create('Missing network measurements');
    WriteLn('Viewer RTT ',N.RoundTripTime.LastMs,' ms, mean ',MeanMs(N.RoundTripTime):0:1,
      ' ms, P95 upper bound ',PercentileUpperMs(N.RoundTripTime,95),' ms');
    WriteLn('Viewer RX ',N.ReceiveMbps:0:3,' Mbit/s, TX ',N.SendMbps:0:3,
      ' Mbit/s, video RX ',N.VideoReceiveMbps:0:3,' Mbit/s, ',N.VideoFPS:0:1,' fps');
    N := S.NetworkMetrics;
    WriteLn('Host TX ',N.SendMbps:0:3,' Mbit/s, video TX ',N.VideoSendMbps:0:3,' Mbit/s');
    V.Disconnect;
    S.Stop;
  finally
    V.Free;
    S.Free;
    Sink := nil;
  end;
end.

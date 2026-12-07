program bench_multipeer;
{$mode objfpc}{$H+}{$B-}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.capture, lazdesk.codec, lazdesk.security,
  lazdesk.transport, lazdesk.transport.memory, lazdesk.session, lazdesk.protocol,
  lazdesk.pipeline, lazdesk.metrics;

const
  Token = '01234567890123456789012345678901';  // local benchmark only

procedure Run(Peers: Integer; SlowLast: Boolean; const Name: string);
var
  Server: TLdRemoteServer;
  Clients: array of TLdRemoteClient;
  Sinks: array of ILdFrameSink;
  Latest: array of TLdLatestFrame;
  A, B: ILdTransport;
  Source: ILdCapture;
  S: TLdStatus;
  Frame: TLdFrame;
  I: Integer;
  ID, Start, Tick, Deadline, SlowNext: QWord;
  Timing: TLdTiming;
  Stats: TLdServerStats;
  Ready: Boolean;
  FastFrames, SlowFrames: QWord;
begin
  Source := CreateSyntheticCapture(640, 360);
  Server := TLdRemoteServer.Create(Source, CreateEncoder(lcRle),
    CreateTokenAuthenticator(Token, [lpView]), CreateFixedAuthorization([lpView]), 15);
  try
    Server.SetPeerLimit(Peers);
    Server.EnableAsyncEncoding(128);
    Server.EnableTileCache;
    SetLength(Clients, Peers);
    SetLength(Sinks, Peers);
    SetLength(Latest, Peers);
    for I := 0 to Peers - 1 do
    begin
      CreateMemoryPair(A, B, 32);
      Require(Server.TryAddPeer(A, ID), 'Add benchmark peer');
      Latest[I] := TLdLatestFrame.Create;
      Sinks[I] := Latest[I];
      Clients[I] := TLdRemoteClient.Create(B, CreateProtocol, Sinks[I], Token, lcRle, [lpView]);
    end;
    Deadline := GetTickCount64 + 10000;
    repeat
      S := Server.Step;
      if not (S in [lsOk, lsAgain, lsFull]) then
        Require(S, 'Warm-up server');
      Ready := True;
      for I := 0 to Peers - 1 do
      begin
        Require(Clients[I].Poll, 'Warm-up client');
        Ready := Ready and (Clients[I].State = ssActive) and Latest[I].Snapshot(Frame);
      end;
      if Ready then
        Break;
      if GetTickCount64 >= Deadline then
        raise ELazDesk.Create('Warm-up timeout');
      Sleep(2);
    until False;
    Timing := Default(TLdTiming);
    Start := GetTickCount64;
    Deadline := Start + 3000;
    SlowNext := Start;
    repeat
      Tick := GetTickCount64;
      S := Server.Step;
      ObserveTiming(Timing, GetTickCount64 - Tick);
      if not (S in [lsOk, lsAgain, lsFull]) then
        Require(S, 'Benchmark server');
      for I := 0 to Peers - 1 do
        if not SlowLast or (I <> Peers - 1) or (GetTickCount64 >= SlowNext) then
        begin
          Require(Clients[I].Poll, 'Benchmark client');
          if SlowLast and (I = Peers - 1) then
            SlowNext := GetTickCount64 + 200;
        end;
      Sleep(2);
    until GetTickCount64 >= Deadline;
    Stats := Server.Stats;
    FastFrames := 0;
    SlowFrames := 0;
    for I := 0 to Peers - 1 do
      if SlowLast and (I = Peers - 1) then
        SlowFrames := Clients[I].Stats.DecodedFrames
      else
        Inc(FastFrames, Clients[I].Stats.DecodedFrames);
    WriteLn(Name, ',', Peers, ',', GetTickCount64 - Start, ',', Timing.Count, ',',
      PercentileUpperMs(Timing, 50), ',', PercentileUpperMs(Timing, 95), ',',
      PercentileUpperMs(Timing, 99), ',', Timing.MaxMs, ',', Stats.Captures, ',',
      Stats.VideoBytes, ',', Stats.TileCachePeakBytes, ',', FastFrames, ',', SlowFrames);
  finally
    for I := 0 to High(Clients) do
      Clients[I].Free;
    Server.Free;
    Source.Close;
  end;
end;

begin
  WriteLn('scenario,peers,elapsed_ms,steps,p50_upper_ms,p95_upper_ms,p99_upper_ms,max_ms,captures_including_warmup,video_bytes_including_warmup,tile_peak_bytes,fast_decoded_including_warmup,slow_decoded_including_warmup');
  try
    Run(1, False, 'memory_1');
    Run(2, False, 'memory_2');
    Run(8, False, 'memory_8');
    Run(8, True, 'memory_8_slow_poll');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      ExitCode := 1;
    end;
  end;
end.

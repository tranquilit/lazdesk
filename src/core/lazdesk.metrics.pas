unit lazdesk.metrics;

{$mode objfpc}{$H+}{$B-}

{$modeswitch advancedrecords}

interface

const
  /// 0 ms; 1 ms; 2..3; 4..7; ...; last bucket >= 65536 ms.
  LDTimingBucketCount = 18;
  LDNetworkWindowMs = 1000;
  LDPingIntervalMs = 2000;
  LDPingTimeoutMs = 5000;

type
  /// Allocation-free elapsed-time accumulator with logarithmic millisecond buckets.
  TLdTiming = record
    Count, TotalMs, LastMs, MaxMs: QWord;
    Buckets: array[0..LDTimingBucketCount - 1] of QWord;
  end;

  /// Cumulative session counters and rates for the last completed time window.
  // Wire bytes include LazDesk envelopes, excluding tunnel framing and lower layers.
  // Video bytes count only serialized full/delta payload carried in valid fragments.
  TLdNetworkMetrics = record
    ReceivedBytes, SentBytes, VideoReceivedBytes, VideoSentBytes: QWord;
    ReceiveBytesPerSecond, SendBytesPerSecond: Double;
    VideoReceiveBytesPerSecond, VideoSendBytesPerSecond: Double;
    RateIntervalMs: QWord; // zero until the first completed window
    VideoFrames: QWord;
    VideoFPS: Double; // complete bodies sent or assembled, before decode
    RoundTripTime: TLdTiming;
    LastRttAgeMs, PingTimeouts, PingsSent, PingsPending: QWord;
    function ReceiveMbps: Double;
    function SendMbps: Double;
    function VideoReceiveMbps: Double;
    function VideoSendMbps: Double;
  end;

  /// Internal, per endpoint. Use injected monotonic milliseconds for deterministic tests.
  TLdNetworkMeter = record
  private
    fStats: TLdNetworkMetrics;
    fWindowAt, fLastPongAt: QWord;
    fRx, fTx, fVideoRx, fVideoTx, fFrames: QWord;
  public
    procedure Reset(NowMs: QWord);
    procedure Tick(NowMs: QWord);
    procedure Sent(Bytes: QWord; VideoBytes: QWord = 0);
    procedure Received(Bytes: QWord);
    procedure VideoReceived(Bytes: QWord);
    procedure Frame;
    procedure PingSent;
    procedure Timeout;
    procedure Reply(NowMs, ElapsedMs: QWord);
    function Snapshot(NowMs, Pending: QWord; Active: Boolean): TLdNetworkMetrics;
  end;

  /// One outstanding locally timed probe per authenticated connection.
  TLdRttProbe = record
  private
    fSerial, fLastAttempt, fSentAt: QWord;
    fAttempted, fPending: Boolean;
  public
    procedure Cancel;
    function Due(NowMs: QWord; out ID: QWord): Boolean;
    procedure Sent(NowMs: QWord);
    function Expire(NowMs: QWord): Boolean;
    function Accept(ID, NowMs: QWord; out ElapsedMs: QWord): Boolean;
    property Pending: Boolean read fPending;
  end;

/// Add one elapsed-time observation and update its aggregate and histogram.
procedure ObserveTiming(var Timing: TLdTiming; ElapsedMs: QWord);
/// Merge a worker-side batch without losing histogram samples.
procedure MergeTiming(var Timing: TLdTiming; const Batch: TLdTiming);
/// Return the arithmetic mean in milliseconds, or zero when no samples exist.
function MeanMs(const Timing: TLdTiming): Double;
/// Nearest-rank approximate percentile (1..100). Returns the upper bound of
// its bucket, capped by the observed maximum. No samples returns zero.
// This is an upper bound, not an exact quantile or a CPU-time measurement.
function PercentileUpperMs(const Timing: TLdTiming; Percentile: Integer): QWord;

implementation

uses
  lazdesk.core;

procedure ObserveTiming(var Timing: TLdTiming; ElapsedMs: QWord);
var
  I: Integer;
  V: QWord;
begin
  Inc(Timing.Count);
  Inc(Timing.TotalMs, ElapsedMs);
  Timing.LastMs := ElapsedMs;
  if ElapsedMs > Timing.MaxMs then
    Timing.MaxMs := ElapsedMs;
  V := ElapsedMs;
  I := 0;
  while (V <> 0) and (I < High(Timing.Buckets)) do
  begin
    Inc(I);
    V := V shr 1;
  end;
  Inc(Timing.Buckets[I]);
end;

procedure MergeTiming(var Timing: TLdTiming; const Batch: TLdTiming);
var I: Integer;
begin
  if Batch.Count=0 then Exit;
  Inc(Timing.Count,Batch.Count);
  Inc(Timing.TotalMs,Batch.TotalMs);
  Timing.LastMs := Batch.LastMs;
  if Batch.MaxMs>Timing.MaxMs then Timing.MaxMs := Batch.MaxMs;
  for I := Low(Timing.Buckets) to High(Timing.Buckets) do
    Inc(Timing.Buckets[I],Batch.Buckets[I]);
end;

function MeanMs(const Timing: TLdTiming): Double;
begin
  if Timing.Count = 0 then
    Result := 0
  else
    Result := Timing.TotalMs / Timing.Count;
end;

function PercentileUpperMs(const Timing: TLdTiming; Percentile: Integer): QWord;
var
  Rank, Count, Upper: QWord;
  I: Integer;
begin
  if (Percentile < 1) or (Percentile > 100) then
    raise ELazDesk.Create('Percentile must be 1..100');
  if Timing.Count = 0 then
    Exit(0);
  // Avoid overflow in Count * Percentile.
  Rank := (Timing.Count div 100) * QWord(Percentile) +
    ((Timing.Count mod 100) * QWord(Percentile) + 99) div 100;
  Count := 0;
  for I := Low(Timing.Buckets) to High(Timing.Buckets) do
  begin
    Inc(Count, Timing.Buckets[I]);
    if Count >= Rank then
    begin
      if I = High(Timing.Buckets) then
        Exit(Timing.MaxMs);
      Upper := (QWord(1) shl I) - 1;
      if Upper > Timing.MaxMs then
        Upper := Timing.MaxMs;
      Exit(Upper);
    end;
  end;
  Result := Timing.MaxMs;
end;

function TLdNetworkMetrics.ReceiveMbps: Double;
begin
  Result := ReceiveBytesPerSecond * 0.000008;
end;

function TLdNetworkMetrics.SendMbps: Double;
begin
  Result := SendBytesPerSecond * 0.000008;
end;

function TLdNetworkMetrics.VideoReceiveMbps: Double;
begin
  Result := VideoReceiveBytesPerSecond * 0.000008;
end;

function TLdNetworkMetrics.VideoSendMbps: Double;
begin
  Result := VideoSendBytesPerSecond * 0.000008;
end;

procedure TLdNetworkMeter.Reset(NowMs: QWord);
begin
  Self := Default(TLdNetworkMeter);
  fWindowAt := NowMs;
end;

procedure TLdNetworkMeter.Tick(NowMs: QWord);
var
  Dt: QWord;
  Factor: Double;
begin
  if NowMs < fWindowAt then Exit;
  Dt := NowMs - fWindowAt;
  if Dt < LDNetworkWindowMs then Exit;
  Factor := 1000.0 / Dt;
  with fStats do
  begin
    RateIntervalMs := Dt;
    ReceiveBytesPerSecond := (ReceivedBytes - fRx) * Factor;
    SendBytesPerSecond := (SentBytes - fTx) * Factor;
    VideoReceiveBytesPerSecond := (VideoReceivedBytes - fVideoRx) * Factor;
    VideoSendBytesPerSecond := (VideoSentBytes - fVideoTx) * Factor;
    VideoFPS := (VideoFrames - fFrames) * Factor;
    fRx := ReceivedBytes;
    fTx := SentBytes;
    fVideoRx := VideoReceivedBytes;
    fVideoTx := VideoSentBytes;
    fFrames := VideoFrames;
  end;
  fWindowAt := NowMs;
end;

procedure TLdNetworkMeter.Sent(Bytes: QWord; VideoBytes: QWord);
begin
  Inc(fStats.SentBytes, Bytes);
  Inc(fStats.VideoSentBytes, VideoBytes);
end;

procedure TLdNetworkMeter.Received(Bytes: QWord);
begin
  Inc(fStats.ReceivedBytes, Bytes);
end;

procedure TLdNetworkMeter.VideoReceived(Bytes: QWord);
begin
  Inc(fStats.VideoReceivedBytes, Bytes);
end;

procedure TLdNetworkMeter.Frame;
begin
  Inc(fStats.VideoFrames);
end;

procedure TLdNetworkMeter.PingSent;
begin
  Inc(fStats.PingsSent);
end;

procedure TLdNetworkMeter.Timeout;
begin
  Inc(fStats.PingTimeouts);
end;

procedure TLdNetworkMeter.Reply(NowMs, ElapsedMs: QWord);
begin
  ObserveTiming(fStats.RoundTripTime, ElapsedMs);
  fLastPongAt := NowMs;
end;

function TLdNetworkMeter.Snapshot(NowMs, Pending: QWord; Active: Boolean): TLdNetworkMetrics;
begin
  Result := fStats;
  if (fStats.RoundTripTime.Count <> 0) and (NowMs >= fLastPongAt) then
    Result.LastRttAgeMs := NowMs - fLastPongAt;
  if Active then
    Result.PingsPending := Pending
  else
  begin
    Result.ReceiveBytesPerSecond := 0;
    Result.SendBytesPerSecond := 0;
    Result.VideoReceiveBytesPerSecond := 0;
    Result.VideoSendBytesPerSecond := 0;
    Result.VideoFPS := 0;
    Result.RateIntervalMs := 0;
  end;
end;

procedure TLdRttProbe.Cancel;
begin
  // Keep the serial across ResetMetrics so an old reply cannot match a new ping.
  fPending := False;
  fAttempted := False;
end;

function TLdRttProbe.Due(NowMs: QWord; out ID: QWord): Boolean;
begin
  ID := 0;
  Result := not fPending and (not fAttempted or
    ((NowMs >= fLastAttempt) and (NowMs - fLastAttempt >= LDPingIntervalMs)));
  if not Result then Exit;
  fAttempted := True;
  fLastAttempt := NowMs;
  if fSerial = High(QWord) then fSerial := 1 else Inc(fSerial);
  ID := fSerial;
end;

procedure TLdRttProbe.Sent(NowMs: QWord);
begin
  fSentAt := NowMs;
  fPending := True;
end;

function TLdRttProbe.Expire(NowMs: QWord): Boolean;
begin
  Result := fPending and (NowMs >= fSentAt) and (NowMs - fSentAt >= LDPingTimeoutMs);
  if Result then fPending := False;
end;

function TLdRttProbe.Accept(ID, NowMs: QWord; out ElapsedMs: QWord): Boolean;
begin
  ElapsedMs := 0;
  Result := fPending and (ID = fSerial) and (NowMs >= fSentAt) and
    (NowMs - fSentAt < LDPingTimeoutMs);
  if not Result then Exit;
  fPending := False;
  ElapsedMs := NowMs - fSentAt;
end;

end.

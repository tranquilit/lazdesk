unit lazdesk.sharing.peer;

{$mode objfpc}{$H+}{$B-}
{$modeswitch advancedrecords}

// Internal state of one attached viewer: identity, video flights and feedback.

interface

uses
  lazdesk.core,
  lazdesk.metrics,
  lazdesk.options,
  lazdesk.cursor,
  lazdesk.transport,
  lazdesk.protocol,
  lazdesk.video.fragments,
  lazdesk.security,
  lazdesk.audit;

type
  /// Cumulative counters of one viewer.
  TLdPeerMetrics = record
    AckTime: TLdTiming;
    FullFrames, DeltaFrames, DisplayFrames, ParallelFullFrames, AckedFrames, NackedFrames, FragmentsSent,
      SentBytes, SendRetries, RateLimited, StaleDrops: QWord;
  end;

  /// Service rate of one viewer, measured from its frame acknowledgements.
  // The slowest stage of the path (link or decoder) sets it. Times are injected
  // monotonic milliseconds. Unknown until a large enough body is acknowledged.
  TLdDelivery = record
    BytesPerMs: Double;   // zero: unknown
    Rtt: QWord;           // round trip without video ahead of the probe
    LastAckAt: QWord;
    procedure Acknowledged(NowMs, StartedAt: QWord; Bytes: Integer);
    procedure Probed(ElapsedMs: QWord; Idle: Boolean);
  end;

  /// Owned and driven by TLdSharing on its owner thread.
  TLdSharePeer = class
    ID, Base, Presented, Cancelled, Epoch, LayoutEpoch, LastSeen, Started, LastFull: QWord;
    Metrics: TLdPeerMetrics;
    Network: TLdNetworkMeter;
    Probe: TLdRttProbe;
    ProbeIdle: Boolean; // no video was in flight when the probe left
    Delivery: TLdDelivery;
    StateEpoch, CursorSerial, LastScheduled: QWord;
    LastCursor: TLdCursor;
    LastState: RawByteString;
    FeedbackAt, FeedbackMs, LastVideoSentAt: QWord;
    SubscriptionMask, SubscriptionRevision: QWord;
    SubscribedDisplays: Boolean;
    DisplayAt: array[0..LDMaxDisplays-1] of QWord;
    AppliedHistory: array[0..LDPresentationHistory-1] of QWord;
    AppliedIndex: Integer;
    VideoCredit: Double;
    CreditAt: QWord;
    CreditRate: Integer;
    Deferred: TLdMessage;
    HasDeferred: Boolean;
    Connection: ILdConnection;
    Transport: ILdTransport;
    Auth: ILdAuthenticator;
    Identity: string;
    Audit: TLdAuditLog;
    Permissions: TLdPermissions;
    Accepted, Requested, Dead: Boolean;
    Flights: array[0..LDMaxFramesInFlight-1] of record
      Transfer: TLdVideoTransfer;
      StartedAt, CaptureAt: QWord;
    end;
    FlightCount, BufferedBytes: Integer;
    Recovering: Boolean;
    function WasApplied(Seq: QWord): Boolean;
    procedure RecordApplied(Seq: QWord);
    procedure ClearApplied;
    function OutstandingBytes: Integer;
    /// Time the admitted bodies still need to leave the link, estimated.
    function QueueDelay(NowMs: QWord): QWord;
    /// Largest number of bodies this peer may hold now.
    function Window(Limit: Integer; NowMs: QWord): Integer;
    function CanSchedule(Limit: Integer; NowMs: QWord): Boolean;
    procedure AcknowledgeFirst(NowMs: QWord);
    function AcceptProgress(const Body: RawByteString): Boolean;
    procedure RetireFirst;
    procedure CancelVideo;
    destructor Destroy; override;
  end;

implementation

uses
  Math;

const
  /// Next image admitted when the queue ahead of it is shorter than this. It
  // covers its preparation, so the link does not become idle meanwhile.
  QueueTargetMs = 40;
  /// Smaller and quicker bodies mostly measure scheduling, not the link.
  MeterBytes = 16384;
  MeterMs = 20;

procedure TLdDelivery.Acknowledged(NowMs, StartedAt: QWord; Bytes: Integer);
var
  From, Elapsed: QWord;
  Sample: Double;
begin
  // Either the link was idle when this body started, or it was busy with the
  // previous one until that one's acknowledgement left.
  From := Max(StartedAt + Rtt, LastAckAt);
  LastAckAt := NowMs;
  Elapsed := 1;
  if NowMs > From then
    Elapsed := NowMs - From;
  if (Bytes < MeterBytes) and (Elapsed < MeterMs) then
    Exit;
  Sample := Bytes / Elapsed;
  if BytesPerMs = 0 then
    BytesPerMs := Sample
  else
    BytesPerMs := (BytesPerMs + Sample) / 2;
end;

procedure TLdDelivery.Probed(ElapsedMs: QWord; Idle: Boolean);
begin
  // A probe behind an image waits for it. Only a lower value is certain then.
  if Idle or (Rtt = 0) or (ElapsedMs < Rtt) then
    Rtt := ElapsedMs;
end;

function TLdSharePeer.WasApplied(Seq: QWord): Boolean;
var V: QWord;
begin
  if Seq=0 then Exit(False);
  for V in AppliedHistory do if V=Seq then Exit(True);
  Result := False;
end;

procedure TLdSharePeer.RecordApplied(Seq: QWord);
begin
  AppliedHistory[AppliedIndex] := Seq;
  AppliedIndex := (AppliedIndex+1) mod Length(AppliedHistory);
end;

procedure TLdSharePeer.ClearApplied;
begin
  FillChar(AppliedHistory,SizeOf(AppliedHistory),0);
  AppliedIndex := 0;
  Presented := 0;
end;

function TLdSharePeer.OutstandingBytes: Integer;
var I: Integer;
begin
  Result := 0;
  for I := 0 to FlightCount-1 do
    with Flights[I].Transfer do Inc(Result, Sent-Acked);
end;

function TLdSharePeer.QueueDelay(NowMs: QWord): QWord;
var
  I: Integer;
  EndsAt: Double;
begin
  Result := 0;
  if (FlightCount = 0) or (Delivery.BytesPerMs = 0) then Exit;
  EndsAt := 0;
  if Delivery.LastAckAt > Delivery.Rtt then
    EndsAt := Delivery.LastAckAt - Delivery.Rtt;
  for I := 0 to FlightCount-1 do
    with Flights[I] do
      EndsAt := Max(EndsAt,Double(StartedAt)) + Length(Transfer.Data)/Delivery.BytesPerMs;
  if EndsAt > NowMs then Result := Round(EndsAt-NowMs);
end;

function TLdSharePeer.Window(Limit: Integer; NowMs: QWord): Integer;
begin
  Result := Limit;
  // The count alone let three large images wait on a slow link, each one
  // adding its whole transfer time to the delay seen by the viewer.
  if (FlightCount > 0) and (QueueDelay(NowMs) > QueueTargetMs) then
    Result := Min(Limit,FlightCount);
end;

function TLdSharePeer.CanSchedule(Limit: Integer; NowMs: QWord): Boolean;
begin
  Result := Accepted and not Dead and (FlightCount < Window(Limit,NowMs));
  if not Result or (FlightCount = 0) then Exit;
  // A single assembly per viewer. Only the tail may still be sending.
  with Flights[FlightCount-1].Transfer do
    Result := not Recovering and (Sent = Length(Data)) and
      (BufferedBytes < LDMaxVideoBody);
end;

function TLdSharePeer.AcceptProgress(const Body: RawByteString): Boolean;
var I: Integer;
begin
  // Progress can lead presentation by several frames, but is strictly FIFO.
  for I := 0 to FlightCount-1 do
    if not VideoTransferComplete(Flights[I].Transfer) then
      Exit(AcceptVideoProgress(Flights[I].Transfer, Body));
  Result := False;
end;

procedure TLdSharePeer.AcknowledgeFirst(NowMs: QWord);
begin
  Delivery.Acknowledged(NowMs,Flights[0].StartedAt,Length(Flights[0].Transfer.Data));
  RetireFirst;
end;

procedure TLdSharePeer.RetireFirst;
var I: Integer;
begin
  Dec(BufferedBytes,Length(Flights[0].Transfer.Data));
  Dec(FlightCount);
  for I := 0 to FlightCount-1 do Flights[I] := Flights[I+1];
  Flights[FlightCount].Transfer := Default(TLdVideoTransfer);
end;

procedure TLdSharePeer.CancelVideo;
begin
  Cancelled := LastScheduled;
  while FlightCount > 0 do RetireFirst;
  Recovering := False;
  LastVideoSentAt := 0;
  Base := 0;
  ClearApplied;
  SubscribedDisplays := False;
  SubscriptionMask := 0;
  Inc(SubscriptionRevision);
  FillChar(DisplayAt,SizeOf(DisplayAt),0);
end;

destructor TLdSharePeer.Destroy;
begin
  Audit.Free;
  inherited Destroy;
end;

end.

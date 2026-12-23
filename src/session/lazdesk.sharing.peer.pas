unit lazdesk.sharing.peer;

{$mode objfpc}{$H+}{$B-}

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

  /// Owned and driven by TLdSharing on its owner thread.
  TLdSharePeer = class
    ID, Base, Presented, Cancelled, Epoch, LayoutEpoch, LastSeen, Started, LastFull: QWord;
    Metrics: TLdPeerMetrics;
    Network: TLdNetworkMeter;
    Probe: TLdRttProbe;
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
    function CanSchedule(Limit: Integer): Boolean;
    function AcceptProgress(const Body: RawByteString): Boolean;
    procedure RetireFirst;
    procedure CancelVideo;
    destructor Destroy; override;
  end;

implementation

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

function TLdSharePeer.CanSchedule(Limit: Integer): Boolean;
begin
  Result := Accepted and not Dead and (FlightCount < Limit);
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

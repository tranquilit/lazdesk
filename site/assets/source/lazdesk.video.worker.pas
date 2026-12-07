unit lazdesk.video.worker;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  Classes,
  SysUtils,
  SyncObjs,
  lazdesk.core,
  lazdesk.codec,
  lazdesk.processing,
  lazdesk.tiles,
  lazdesk.compositor,
  lazdesk.transport;

type
  /// Immutable encoding input containing current/base frames, damage and consumer requirements.
  TLdEncodeJob = record
    Current, Previous: TLdFrame;
    Damage: TLdFrameDamage;
    ForceFull, NeedFull: Boolean;
    MaxDeltaBytes: Integer;
    UseTileCache: Boolean;
    Bases, RefreshBases: array of QWord;
  end;

  /// Serialized video update for a particular consumer base sequence.
  TLdVideoVariant = record
    BaseSequence: QWord;
    Status: TLdStatus;
    Data: RawByteString;
  end;

  /// Collection of prepared variants for different acknowledged bases.
  TLdVideoVariants = array of TLdVideoVariant;

  /// Media serialization only: no session, socket or protocol envelope.
  TLdPreparedVideo = record
    Frame: TLdFrame;
    BaseSequence: QWord;
    ForceFull: Boolean;
    FullData, DeltaData: RawByteString;
    TileMode: Boolean;
    Variants: TLdVideoVariants;
  end;

  /// Decode request containing a full image or a delta and its base frame.
  TLdDecodeJob = record
    Base: TLdFrame;
    Full: TLdEncoded;
    Delta: TLdEncodedUpdate;
    IsDelta: Boolean;
  end;

  /// Lifecycle states of the single-slot video worker job.
  TLdVideoJobState = (vjsIdle, vjsQueued, vjsRunning, vjsDone);

  /// A bounded single-job worker. The owner submits an immutable snapshot
  // and retrieves the result. No native desktop, LCL or transport calls.
  // Codec/detector implementations must support exclusive use on a worker
  // thread; their owner must not call them between Submit and Take.
  TLdVideoJobThread = class(TThread)
  protected
    fJobLock: TRTLCriticalSection;
    fJobWake: TEvent;
    fJobState: TLdVideoJobState;
    fWorkStatus: TLdStatus;
    fWorkerStarted: Boolean;
    /// Initialize the synchronization state of a suspended single-job worker.
    constructor Create;
    /// Start the initialized worker after its subclass is ready.
    procedure StartWorker;
    /// Terminate and join the worker before releasing its resources.
    procedure StopWorker;
    /// Process queued jobs and publish their results under the job synchronization contract.
    procedure Execute; override;
    /// Execute the current job exclusively on the worker thread.
    function Work: TLdStatus; virtual; abstract;
  public
    /// Stop the worker and release synchronization resources.
    destructor Destroy; override;
    /// Report whether the job slot is occupied.
    function Busy: Boolean;
  end;

  /// Single-job worker owning the encoder, damage detector and optional tile cache.
  TLdEncodeWorker = class(TLdVideoJobThread)
  private
    fEncoder: ILdEncoder;
    fDetector: ILdDamageDetector;
    fTiles: TLdTileCache;
    fJob: TLdEncodeJob;
    fResult: TLdPreparedVideo;
    fResetCache: Boolean;
    fTileStats: TLdTileCacheStats;
  protected
    /// Execute the current job exclusively on the worker thread.
    function Work: TLdStatus; override;
  public
    /// Initialize and start an encoding worker with optional tile retention budget.
    constructor Create(const Encoder: ILdEncoder; const Detector: ILdDamageDetector;
      TileSize: Integer = 256; const Budget: ILdQueueBudget = nil);
    /// Join the worker before releasing encoder and cache resources.
    destructor Destroy; override;
    /// Idle cache is released immediately. If encoding is in flight, release
    // it at Take; the caller must discard an obsolete prepared result.
    procedure ResetCache;
    /// Return the last published tile-cache statistics.
    function TileStats: TLdTileCacheStats;
    /// Submit a job only when the worker slot is available.
    function Submit(const Job: TLdEncodeJob): Boolean;
    /// Retrieve a completed job result and release the slot; false if no result is ready.
    function Take(out Status: TLdStatus; out Video: TLdPreparedVideo): Boolean;
  end;

  /// Single-job worker owning the decoder and composition state.
  TLdDecodeWorker = class(TLdVideoJobThread)
  private
    fDecoder: ILdDecoder;
    fCompositor: ILdCompositor;
    fLastFrame: TLdFrame;
    fJob: TLdDecodeJob;
    fResult: TLdFrame;
  protected
    /// Execute the current job exclusively on the worker thread.
    function Work: TLdStatus; override;
  public
    /// Initialize and start a decoding worker using the supplied decoder.
    constructor Create(const Decoder: ILdDecoder);
    /// Submit a job only when the worker slot is available.
    function Submit(const Job: TLdDecodeJob): Boolean;
    /// Retrieve a completed job result and release the slot; false if no result is ready.
    function Take(out Status: TLdStatus; out Frame: TLdFrame): Boolean;
  end;

/// Prepare serialized full and/or differential updates for an encoding job.
function PrepareVideo(const Job: TLdEncodeJob; const Encoder: ILdEncoder;
  const Detector: ILdDamageDetector; out Video: TLdPreparedVideo): TLdStatus;
/// Prepare updates using the tile cache and the requested consumer base sequences.
function PrepareCachedVideo(const Job: TLdEncodeJob; const Encoder: ILdEncoder;
  Cache: TLdTileCache; out Video: TLdPreparedVideo): TLdStatus;
/// Decode a full or differential video job into a portable frame.
function DecodeVideo(const Job: TLdDecodeJob; const Decoder: ILdDecoder;
  out Frame: TLdFrame): TLdStatus;

implementation

uses
  lazdesk.delta,
  lazdesk.serialization;

function PrepareVideo(const Job: TLdEncodeJob; const Encoder: ILdEncoder;
  const Detector: ILdDamageDetector; out Video: TLdPreparedVideo): TLdStatus;
var
  Update: TLdEncodedUpdate;
  Encoded: TLdEncoded;
  DeltaStatus: TLdStatus;
  NeedFull: Boolean;
begin
  Video := Default(TLdPreparedVideo);
  if (Encoder = nil) or not ValidFrame(Job.Current) or
     (Job.Current.Info.Sequence = 0) then
    Exit(lsInvalid);
  Video.Frame := Job.Current;
  Video.BaseSequence := Job.Previous.Info.Sequence;
  Video.ForceFull := Job.ForceFull;
  DeltaStatus := lsFull;
  if not Job.ForceFull then
  begin
    DeltaStatus := EncodeDelta(Job.Current, Job.Previous, Detector, Encoder,
      Job.MaxDeltaBytes, Update);
    if DeltaStatus = lsOk then
    begin
      Video.DeltaData := PackDelta(Update);
      if Video.DeltaData = '' then
        DeltaStatus := lsFull;
    end;
    if not (DeltaStatus in [lsOk, lsAgain, lsFull]) then
      Exit(DeltaStatus);
  end;
  NeedFull := Job.NeedFull or Job.ForceFull or (DeltaStatus = lsFull);
  if (DeltaStatus = lsAgain) and not NeedFull then
    Exit(lsAgain);
  if NeedFull then
  begin
    Result := Encoder.Encode(Job.Current, Encoded);
    if Result <> lsOk then
      Exit;
    if not Encoded.KeyFrame or (Encoded.Codec <> Encoder.Codec) or
       (Encoded.Info.Sequence <> Job.Current.Info.Sequence) then
      Exit(lsInvalid);
    Video.FullData := PackEncoded(Encoded);
    if Video.FullData = '' then
      Exit(lsInvalid);
    if Length(Video.DeltaData) >= Length(Video.FullData) then
      Video.DeltaData := '';
  end;
  Result := lsOk;
end;

function PrepareCachedVideo(const Job: TLdEncodeJob; const Encoder: ILdEncoder;
  Cache: TLdTileCache; out Video: TLdPreparedVideo): TLdStatus;
var
  Snapshot: TLdTileSnapshot;
  Delta: TLdEncodedUpdate;
  Encoded: TLdEncoded;
  I, J, K, N: Integer;
  S: TLdStatus;
  NeedFull, HaveDelta: Boolean;
begin
  Video := Default(TLdPreparedVideo);
  if (Cache = nil) or (Encoder = nil) or not ValidFrame(Job.Current) or
     (Length(Job.Bases) > LDMaxPeers) or (Job.MaxDeltaBytes < 64) then
    Exit(lsInvalid);
  if Job.ForceFull then
    Cache.Reset;
  Result := Cache.Update(Job.Current, Encoder, Job.Damage, Snapshot);
  if Result <> lsOk then
    Exit;
  Video.Frame := Job.Current;
  Video.TileMode := True;
  Video.ForceFull := Job.ForceFull;
  NeedFull := Job.NeedFull or Job.ForceFull;
  HaveDelta := False;
  SetLength(Video.Variants, Length(Job.Bases));
  N := 0;
  for I := 0 to High(Job.Bases) do
  begin
    J := 0;
    while (J < N) and (Video.Variants[J].BaseSequence <> Job.Bases[I]) do
      Inc(J);
    if J < N then
      Continue;
    Video.Variants[N].BaseSequence := Job.Bases[I];
    S := TileDelta(Snapshot, Job.Bases[I], Job.MaxDeltaBytes, Delta);
    // Keep the input freshness policy even on an entirely static desktop.
    // A per-peer periodic refresh does not invalidate the shared tile cache.
    if S = lsAgain then
      for K := 0 to High(Job.RefreshBases) do
        if Job.RefreshBases[K] = Job.Bases[I] then
        begin
          S := lsFull;
          Break;
        end;
    if S = lsOk then
    begin
      Video.Variants[N].Data := PackDelta(Delta);
      if Video.Variants[N].Data = '' then
        S := lsFull;
    end;
    if not (S in [lsOk, lsAgain, lsFull]) then
      Exit(S);
    Video.Variants[N].Status := S;
    NeedFull := NeedFull or (S = lsFull);
    HaveDelta := HaveDelta or (S = lsOk);
    Inc(N);
  end;
  SetLength(Video.Variants, N);
  if NeedFull then
  begin
    Result := Encoder.Encode(Job.Current, Encoded);
    if Result <> lsOk then
      Exit;
    if not Encoded.KeyFrame or (Encoded.Codec <> Encoder.Codec) or
       (Encoded.Info.Sequence <> Job.Current.Info.Sequence) then
      Exit(lsInvalid);
    Video.FullData := PackEncoded(Encoded);
    if Video.FullData = '' then
      Exit(lsInvalid);
    for I := 0 to High(Video.Variants) do
      if (Video.Variants[I].Status = lsOk) and
         (Length(Video.Variants[I].Data) >= Length(Video.FullData)) then
      begin
        Video.Variants[I].Status := lsFull;
        Video.Variants[I].Data := '';
      end;
  end;
  if NeedFull or HaveDelta then
    Result := lsOk
  else
    Result := lsAgain;
end;

function DecodeVideoInternal(const Job: TLdDecodeJob; const Decoder: ILdDecoder;
  const Compositor: ILdCompositor; ResetBase: Boolean;
  out Frame: TLdFrame): TLdStatus;
var
  Sequence: QWord;
begin
  Frame := Default(TLdFrame);
  if Decoder = nil then
    Exit(lsInvalid);
  try
    if Job.IsDelta then
    begin
      Sequence := Job.Delta.Sequence;
      if Compositor = nil then
        Exit(lsInvalid);
      Result := lsOk;
      if ResetBase then
        Result := Compositor.Reset(Job.Base);
      if Result = lsOk then
        Result := ApplyEncodedDelta(Job.Delta, Decoder, Compositor);
      if (Result = lsOk) and not Compositor.Snapshot(Frame) then
        Result := lsInvalid;
    end
    else
    begin
      Sequence := Job.Full.Info.Sequence;
      Result := Decoder.Decode(Job.Full, Frame);
    end;
    if (Result = lsOk) and (not ValidFrame(Frame) or
       (Frame.Info.Sequence <> Sequence)) then
      Result := lsInvalid;
  except
    Result := lsFailed;
  end;
  if Result <> lsOk then
  begin
    Frame := Default(TLdFrame);
    try
      Decoder.Reset;
    except
      Result := lsFailed;
    end;
  end;
end;

function DecodeVideo(const Job: TLdDecodeJob; const Decoder: ILdDecoder;
  out Frame: TLdFrame): TLdStatus;
begin
  if Job.IsDelta then
    Result := DecodeVideoInternal(Job, Decoder, CreateCompositor, True, Frame)
  else
    Result := DecodeVideoInternal(Job, Decoder, nil, False, Frame);
end;

constructor TLdVideoJobThread.Create;
begin
  inherited Create(True);
  InitCriticalSection(fJobLock);
  FreeOnTerminate := False;
  fJobWake := TEvent.Create(nil, False, False, '');
end;

procedure TLdVideoJobThread.StartWorker;
begin
  Start;
  fWorkerStarted := True;
end;

procedure TLdVideoJobThread.StopWorker;
begin
  Terminate;
  if fJobWake <> nil then
    fJobWake.SetEvent;
  if fWorkerStarted then
  begin
    WaitFor;
    fWorkerStarted := False;
  end;
end;

destructor TLdVideoJobThread.Destroy;
begin
  StopWorker;
  inherited Destroy;
  fJobWake.Free;
  DoneCriticalSection(fJobLock);
end;

function TLdVideoJobThread.Busy: Boolean;
begin
  EnterCriticalSection(fJobLock);
  try
    Result := fJobState <> vjsIdle;
  finally
    LeaveCriticalSection(fJobLock);
  end;
end;

procedure TLdVideoJobThread.Execute;
var
  Pending: Boolean;
  S: TLdStatus;
begin
  while not Terminated do
  begin
    EnterCriticalSection(fJobLock);
    try
      Pending := fJobState = vjsQueued;
      if Pending then
        fJobState := vjsRunning;
    finally
      LeaveCriticalSection(fJobLock);
    end;
    if not Pending then
    begin
      fJobWake.WaitFor(100);
      Continue;
    end;
    try
      S := Work;
    except
      S := lsFailed;
    end;
    EnterCriticalSection(fJobLock);
    try
      fWorkStatus := S;
      fJobState := vjsDone;
    finally
      LeaveCriticalSection(fJobLock);
    end;
  end;
end;

constructor TLdEncodeWorker.Create(const Encoder: ILdEncoder;
  const Detector: ILdDamageDetector; TileSize: Integer; const Budget: ILdQueueBudget);
begin
  inherited Create;
  if (Encoder = nil) or (Detector = nil) then
    raise ELazDesk.Create('Missing encode worker components');
  fEncoder := Encoder;
  fDetector := Detector;
  fTiles := TLdTileCache.Create(TileSize, Budget);
  StartWorker;
end;

destructor TLdEncodeWorker.Destroy;
begin
  // Join before releasing worker-owned state.
  StopWorker;
  fTiles.Free;
  inherited Destroy;
end;

procedure TLdEncodeWorker.ResetCache;
begin
  EnterCriticalSection(fJobLock);
  try
    if fJobState = vjsIdle then
    begin
      fTiles.Reset;
      fTileStats := fTiles.Stats;
      fResetCache := False;
    end
    else
      fResetCache := True;
  finally
    LeaveCriticalSection(fJobLock);
  end;
end;

function TLdEncodeWorker.TileStats: TLdTileCacheStats;
begin
  EnterCriticalSection(fJobLock);
  try
    Result := fTileStats;
  finally
    LeaveCriticalSection(fJobLock);
  end;
end;

function TLdEncodeWorker.Submit(const Job: TLdEncodeJob): Boolean;
begin
  EnterCriticalSection(fJobLock);
  try
    Result := not Terminated and (fJobState = vjsIdle);
    if Result then
    begin
      fJob := Job;
      fJobState := vjsQueued;
      fJobWake.SetEvent;
    end;
  finally
    LeaveCriticalSection(fJobLock);
  end;
end;

function TLdEncodeWorker.Work: TLdStatus;
begin
  try
    if fJob.UseTileCache then
      Result := PrepareCachedVideo(fJob, fEncoder, fTiles, fResult)
    else
    begin
      fTiles.Reset;
      Result := PrepareVideo(fJob, fEncoder, fDetector, fResult);
    end;
  finally
    fJob := Default(TLdEncodeJob);
    EnterCriticalSection(fJobLock);
    try
      fTileStats := fTiles.Stats;
    finally
      LeaveCriticalSection(fJobLock);
    end;
  end;
end;

function TLdEncodeWorker.Take(out Status: TLdStatus;
  out Video: TLdPreparedVideo): Boolean;
begin
  Status := lsAgain;
  Video := Default(TLdPreparedVideo);
  EnterCriticalSection(fJobLock);
  try
    Result := fJobState = vjsDone;
    if Result then
    begin
      Status := fWorkStatus;
      Video := fResult;
      fResult := Default(TLdPreparedVideo);
      if fResetCache then
      begin
        fTiles.Reset;
        fTileStats := fTiles.Stats;
        fResetCache := False;
      end;
      fJobState := vjsIdle;
    end;
  finally
    LeaveCriticalSection(fJobLock);
  end;
end;

constructor TLdDecodeWorker.Create(const Decoder: ILdDecoder);
begin
  inherited Create;
  if Decoder = nil then
    raise ELazDesk.Create('Missing decoder');
  fDecoder := Decoder;
  StartWorker;
end;

function TLdDecodeWorker.Submit(const Job: TLdDecodeJob): Boolean;
begin
  EnterCriticalSection(fJobLock);
  try
    Result := not Terminated and (fJobState = vjsIdle);
    if Result then
    begin
      fJob := Job;
      fJobState := vjsQueued;
      fJobWake.SetEvent;
    end;
  finally
    LeaveCriticalSection(fJobLock);
  end;
end;

function TLdDecodeWorker.Work: TLdStatus;
var
  ResetBase: Boolean;
begin
  try
    if fJob.IsDelta then
    begin
      // Only reuse the canonical surface for the exact published snapshot.
      // Equal sequence numbers alone do not prove identical caller data.
      ResetBase := (fCompositor = nil) or not ValidFrame(fJob.Base) or
        (fJob.Base.Info.Sequence <> fLastFrame.Info.Sequence) or
        (fJob.Base.Info.Width <> fLastFrame.Info.Width) or
        (fJob.Base.Info.Height <> fLastFrame.Info.Height) or
        (fJob.Base.Info.Format <> fLastFrame.Info.Format) or
        (Pointer(fJob.Base.Pixels) <> Pointer(fLastFrame.Pixels));
      if fCompositor = nil then
        fCompositor := CreatePooledCompositor;
      Result := DecodeVideoInternal(fJob, fDecoder, fCompositor, ResetBase, fResult);
    end
    else
    begin
      // A full frame is already immutable; create a new canonical surface
      // lazily on the first following delta.
      fCompositor := nil;
      Result := DecodeVideo(fJob, fDecoder, fResult);
    end;
    if Result = lsOk then
      fLastFrame := fResult
    else
    begin
      fCompositor := nil;
      fLastFrame := Default(TLdFrame);
    end;
  finally
    fJob := Default(TLdDecodeJob);
  end;
end;

function TLdDecodeWorker.Take(out Status: TLdStatus; out Frame: TLdFrame): Boolean;
begin
  Status := lsAgain;
  Frame := Default(TLdFrame);
  EnterCriticalSection(fJobLock);
  try
    Result := fJobState = vjsDone;
    if Result then
    begin
      Status := fWorkStatus;
      Frame := fResult;
      fResult := Default(TLdFrame);
      fJobState := vjsIdle;
    end;
  finally
    LeaveCriticalSection(fJobLock);
  end;
end;

end.

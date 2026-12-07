unit lazdesk.pipeline;

{$mode objfpc}
{$H+}

interface

uses
  lazdesk.core,
  lazdesk.capture,
  lazdesk.processing,
  lazdesk.codec;

type
  /// Consumer of capture samples carrying pixels and metadata.
  ILdSampleSink = interface
    ['{910F36B5-59A7-4F86-9CC9-BC9438C22703}']
    /// Deliver one authorized capture sample to the sink.
    function ConsumeSample(const Sample: TLdCaptureSample): TLdStatus;
  end;

  /// Processor that transforms sample pixels and associated metadata.
  ILdSampleProcessor = interface
    ['{910F36B5-59A7-4F86-9CC9-BC9438C22704}']
    /// Transform a sample and its geometry/damage into the output sample.
    function ProcessSample(const Source: TLdCaptureSample; out Dest: TLdCaptureSample): TLdStatus;
  end;

  /// Consumer of complete portable frame values.
  ILdFrameSink = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A1A}']
    /// Deliver an immutable frame to the consumer.
    function Consume(const Frame: TLdFrame): TLdStatus;
  end;

  /// Optional invalidation of locally retained pixels, owner thread unless the
  // sink documents otherwise. Clear is used on revocation and epoch changes.
  ILdFrameClearSink = interface
    ['{EFAD7E24-72BC-46E8-AFB7-E9ACDFB9A244}']
    /// Discard retained or displayed frame state.
    procedure ClearFrame;
  end;

  /// Consumer of encoded frame values.
  ILdEncodedSink = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A1B}']
    /// Deliver an encoded frame to the consumer.
    function ConsumeEncoded(const Encoded: TLdEncoded):
      TLdStatus;
  end;

  /// Counters for acquisitions, delivered frames and pipeline failures.
  TLdPipelineStats = record
    Captured, Delivered, Encoded, Dropped, Failed: QWord;
  end;

  /// Caller-owned synchronous scheduler. No threads or network dependencies.
  // Compose branches with AddSink; shared encoded output via AddEncodedSink.
  // Sinks are called sequentially; a slow sink must queue itself if desired.
  TLdPipeline = class
  private
    FSource: ILdCapture;
    FEncoder: ILdEncoder;
    FProcessors: array of ILdProcessor;
    FSinks: array of ILdFrameSink;
    FEncodedSinks: array of ILdEncodedSink;
    FSampleSinks: array of ILdSampleSink;
    FSampleProcessors: array of ILdSampleProcessor;
    FAllowUnverified: Boolean;
    FLastSourceStatus, FLastSinkStatus: TLdStatus;
    FStats: TLdPipelineStats;
  public
    /// Create an owner-thread pipeline over a capture source.
    constructor Create(const Source: ILdCapture; AllowUnverified: Boolean = False);
    /// Append a frame processor to the processing chain.
    procedure AddProcessor(const P: ILdProcessor);
    /// Append a complete-frame consumer.
    procedure AddSink(const S: ILdFrameSink);
    /// Remove the specified complete-frame consumer.
    function RemoveSink(const S: ILdFrameSink): Boolean;
    /// Remove the specified frame processor.
    function RemoveProcessor(const P: ILdProcessor): Boolean;
    /// Remove the specified encoded-frame consumer.
    function RemoveEncodedSink(const S: ILdEncodedSink): Boolean;
    /// Remove the configured frame, sample and encoded sinks.
    procedure ClearSinks;
    /// Remove the configured frame and sample processors.
    procedure ClearProcessors;
    /// Sample processors transform image+layout together. Sample sinks receive
    // their output BEFORE legacy frame-only processors.
    procedure AddSampleProcessor(const P: ILdSampleProcessor);
    /// Remove a sample-aware processor from the processing chain.
    function RemoveSampleProcessor(const P: ILdSampleProcessor): Boolean;
    /// Append a consumer of complete capture samples.
    procedure AddSampleSink(const S: ILdSampleSink);
    /// Remove a sample-aware consumer.
    function RemoveSampleSink(const S: ILdSampleSink): Boolean;
    /// Set the encoder used by the encoded branch of the pipeline.
    procedure SetEncoder(const E: ILdEncoder);
    /// Append an encoded-frame consumer.
    procedure AddEncodedSink(const S: ILdEncodedSink);
    /// Acquire and process at most one sample, returning the pipeline operation status.
    function Step: TLdStatus;
    /// Status of the most recent source acquisition.
    property LastSourceStatus: TLdStatus read FLastSourceStatus;
    /// Status observed while delivering to the pipeline sinks.
    property LastSinkStatus: TLdStatus read FLastSinkStatus;
    /// Return a snapshot of pipeline statistics.
    property Stats: TLdPipelineStats read FStats;
  end;

  /// Adapter decoding encoded frames before forwarding them to a frame sink.
  TLdDecodeSink = class(TInterfacedObject, ILdEncodedSink)
  private
    FDecoder: ILdDecoder;
    FDest: ILdFrameSink;
  public
    /// Bind a decoder and the destination frame sink.
    constructor Create(const Decoder: ILdDecoder; const Dest: ILdFrameSink);
    /// Deliver an encoded frame to the consumer.
    function ConsumeEncoded(const Encoded: TLdEncoded): TLdStatus;
  end;

  /// Adapter applying a frame processor before forwarding to a frame sink.
  TLdProcessSink = class(TInterfacedObject, ILdFrameSink)
  private
    FProcessor: ILdProcessor;
    FDest: ILdFrameSink;
  public
    /// Bind a frame processor and the destination frame sink.
    constructor Create(const Processor: ILdProcessor; const Dest: ILdFrameSink);
    /// Deliver an immutable frame to the consumer.
    function Consume(const Frame: TLdFrame): TLdStatus;
  end;

  /// Adapter encoding frames before forwarding to an encoded sink.
  TLdEncodeSink = class(TInterfacedObject, ILdFrameSink)
  private
    FEncoder: ILdEncoder;
    FDest: ILdEncodedSink;
  public
    /// Bind an encoder and the destination encoded sink.
    constructor Create(const Encoder: ILdEncoder; const Dest: ILdEncodedSink);
    /// Deliver an immutable frame to the consumer.
    function Consume(const Frame: TLdFrame): TLdStatus;
  end;

  /// Thread-safe latest-frame holder for a producer and snapshot reader.
  TLdLatestFrame = class(TInterfacedObject, ILdFrameSink, ILdFrameClearSink)
  private
    FLock: TRTLCriticalSection;
    FFrame: TLdFrame;
  public
    /// Initialize the latest-frame holder and its lock.
    constructor Create;
    /// Release the retained frame and synchronization resources.
    destructor Destroy; override;
    /// Deliver an immutable frame to the consumer.
    function Consume(const Frame: TLdFrame): TLdStatus;
    /// Discard retained or displayed frame state.
    procedure ClearFrame;
    /// Read the currently retained immutable frame, if available.
    function Snapshot(out Frame: TLdFrame): Boolean;
  end;

implementation

constructor TLdPipeline.Create(const Source: ILdCapture; AllowUnverified: Boolean);
begin
  inherited Create;
  if Source = nil then
    raise ELazDesk.Create('Missing source');
  FSource := Source;
  FAllowUnverified := AllowUnverified;
end;

procedure TLdPipeline.AddProcessor(const P: ILdProcessor);
begin
  if P = nil then
    raise ELazDesk.Create('Missing processor');
  SetLength(FProcessors, Length(FProcessors) + 1);
  FProcessors[High(FProcessors)] := P;
end;

procedure TLdPipeline.AddSink(const S: ILdFrameSink);
begin
  if S = nil then
    raise ELazDesk.Create('Missing sink');
  SetLength(FSinks, Length(FSinks) + 1);
  FSinks[High(FSinks)] := S;
end;

function TLdPipeline.RemoveSink(const S: ILdFrameSink): Boolean;
var
  I, J: Integer;
begin
  for I := 0 to High(FSinks) do
    if FSinks[I] = S then
    begin
      for J := I to High(FSinks) - 1 do
        FSinks[J] := FSinks[J + 1];
      SetLength(FSinks, Length(FSinks) - 1);
      Exit(True);
    end;
  Result := False;
end;

function TLdPipeline.RemoveProcessor(const P: ILdProcessor): Boolean;
var
  I, J: Integer;
begin
  for I := 0 to High(FProcessors) do
    if FProcessors[I] = P then
    begin
      for J := I to High(FProcessors) - 1 do
        FProcessors[J] := FProcessors[J + 1];
      SetLength(FProcessors, Length(FProcessors) - 1);
      Exit(True);
    end;
  Result := False;
end;

function TLdPipeline.RemoveEncodedSink(const S: ILdEncodedSink): Boolean;
var
  I, J: Integer;
begin
  for I := 0 to High(FEncodedSinks) do
    if FEncodedSinks[I] = S then
    begin
      for J := I to High(FEncodedSinks) - 1 do
        FEncodedSinks[J] := FEncodedSinks[J + 1];
      SetLength(FEncodedSinks, Length(FEncodedSinks) - 1);
      Exit(True);
    end;
  Result := False;
end;

function TLdPipeline.RemoveSampleSink(const S: ILdSampleSink): Boolean;
var
  I, J: Integer;
begin
  for I := 0 to High(FSampleSinks) do
    if FSampleSinks[I] = S then
    begin
      for J := I to High(FSampleSinks) - 1 do
        FSampleSinks[J] := FSampleSinks[J + 1];
      SetLength(FSampleSinks, Length(FSampleSinks) - 1);
      Exit(True);
    end;
  Result := False;
end;

procedure TLdPipeline.ClearSinks;
begin
  SetLength(FSinks, 0);
  SetLength(FEncodedSinks, 0);
  SetLength(FSampleSinks, 0);
end;

procedure TLdPipeline.ClearProcessors;
begin
  SetLength(FProcessors, 0);
  SetLength(FSampleProcessors, 0);
end;

procedure TLdPipeline.AddSampleProcessor(const P: ILdSampleProcessor);
begin
  if P = nil then
    raise ELazDesk.Create('Missing sample processor');
  SetLength(FSampleProcessors, Length(FSampleProcessors) + 1);
  FSampleProcessors[High(FSampleProcessors)] := P;
end;

function TLdPipeline.RemoveSampleProcessor(const P: ILdSampleProcessor): Boolean;
var
  I, J: Integer;
begin
  for I := 0 to High(FSampleProcessors) do
    if FSampleProcessors[I] = P then
    begin
      for J := I to High(FSampleProcessors) - 1 do
        FSampleProcessors[J] := FSampleProcessors[J + 1];
      SetLength(FSampleProcessors, Length(FSampleProcessors) - 1);
      Exit(True);
    end;
  Result := False;
end;

procedure TLdPipeline.AddSampleSink(const S: ILdSampleSink);
begin
  if S = nil then
    raise ELazDesk.Create('Missing sample sink');
  SetLength(FSampleSinks, Length(FSampleSinks) + 1);
  FSampleSinks[High(FSampleSinks)] := S;
end;

procedure TLdPipeline.SetEncoder(const E: ILdEncoder);
begin
  FEncoder := E;
end;

procedure TLdPipeline.AddEncodedSink(const S: ILdEncodedSink);
begin
  if S = nil then
    raise ELazDesk.Create('Missing encoded sink');
  SetLength(FEncodedSinks, Length(FEncodedSinks) + 1);
  FEncodedSinks[High(FEncodedSinks)] := S;
end;

function TLdPipeline.Step: TLdStatus;
var
  F, T: TLdFrame;
  E: TLdEncoded;
  Sample, Transformed: TLdCaptureSample;
  I: Integer;
  S: TLdStatus;

procedure Report(A: TLdStatus);
begin
  if A = lsOk then
    Inc(FStats.Delivered)
  else
  begin
    if A in [lsAgain, lsFull] then
      Inc(FStats.Dropped)
    else
      Inc(FStats.Failed);
    if FLastSinkStatus = lsOk then
      FLastSinkStatus := A;
    if Result = lsOk then
      Result := A;
  end;
end;

begin
  FLastSourceStatus := lsOk;
  FLastSinkStatus := lsOk;
  if (Length(FEncodedSinks) > 0) and (FEncoder = nil) then
    Exit(lsInvalid);
  if (Length(FSampleSinks) <> 0) or (Length(FSampleProcessors) <> 0) then
  begin
    Result := AcquireSample(FSource, Sample, FAllowUnverified);
    F := Sample.Frame;
  end
  else
    Result := FSource.Next(F);
  FLastSourceStatus := Result;
  if Result <> lsOk then
    Exit;
  if not ValidFrame(F) then
  begin
    FLastSourceStatus := lsInvalid;
    Exit(lsInvalid);
  end;
  Inc(FStats.Captured);
  for I := 0 to High(FSampleProcessors) do
  begin
    S := FSampleProcessors[I].ProcessSample(Sample, Transformed);
    if S = lsOk then
      if not ValidCaptureSample(Transformed) or
        (Transformed.DesktopRevision <> Sample.DesktopRevision) or
        (Transformed.ShareRevision <> Sample.ShareRevision) or
        (Transformed.SourceGeneration <> Sample.SourceGeneration) then
          S := lsInvalid;
    if S <> lsOk then
    begin
      Report(S);
      Exit;
    end;
    Sample := Transformed;
    F := Sample.Frame;
  end;
  for I := 0 to High(FSampleSinks) do
    Report(FSampleSinks[I].ConsumeSample(Sample));
  for I := 0 to High(FProcessors) do
  begin
    S := FProcessors[I].Process(F, T);
    if S <> lsOk then
    begin
      Report(S);
      Exit;
    end;
    F := T;
  end;
  for I := 0 to High(FSinks) do
    Report(FSinks[I].Consume(F));
  if Length(FEncodedSinks) > 0 then
  begin
    S := FEncoder.Encode(F, E);
    if S <> lsOk then
    begin
      Report(S);
      Exit;
    end;
    Inc(FStats.Encoded);
    for I := 0 to High(FEncodedSinks) do
      Report(FEncodedSinks[I].ConsumeEncoded(E));
  end;
end;

constructor TLdDecodeSink.Create(const Decoder: ILdDecoder; const Dest: ILdFrameSink);
begin
  inherited Create;
  if (Decoder = nil) or (Dest = nil) then
    raise ELazDesk.Create('Missing decoder/sink');
  FDecoder := Decoder;
  FDest := Dest;
end;

function TLdDecodeSink.ConsumeEncoded(const Encoded: TLdEncoded): TLdStatus;
var
  F: TLdFrame;
begin
  Result := FDecoder.Decode(Encoded, F);
  if Result = lsOk then
    Result := FDest.Consume(F);
end;

constructor TLdProcessSink.Create(const Processor: ILdProcessor; const Dest: ILdFrameSink);
begin
  inherited Create;
  if (Processor = nil) or (Dest = nil) then
    raise ELazDesk.Create('Missing processor/sink');
  FProcessor := Processor;
  FDest := Dest;
end;

function TLdProcessSink.Consume(const Frame: TLdFrame): TLdStatus;
var
  F: TLdFrame;
begin
  Result := FProcessor.Process(Frame, F);
  if Result = lsOk then
    Result := FDest.Consume(F);
end;

constructor TLdEncodeSink.Create(const Encoder: ILdEncoder; const Dest: ILdEncodedSink);
begin
  inherited Create;
  if (Encoder = nil) or (Dest = nil) then
    raise ELazDesk.Create('Missing encoder/sink');
  FEncoder := Encoder;
  FDest := Dest;
end;

function TLdEncodeSink.Consume(const Frame: TLdFrame): TLdStatus;
var
  E: TLdEncoded;
begin
  Result := FEncoder.Encode(Frame, E);
  if Result = lsOk then
    Result := FDest.ConsumeEncoded(E);
end;

constructor TLdLatestFrame.Create;
begin
  inherited Create;
  InitCriticalSection(FLock);
end;

destructor TLdLatestFrame.Destroy;
begin
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function TLdLatestFrame.Consume(const Frame: TLdFrame): TLdStatus;
begin
  if not ValidFrame(Frame) then
    Exit(lsInvalid);
  EnterCriticalSection(FLock);
  try
    FFrame := Frame;
  finally
    LeaveCriticalSection(FLock);
  end;
  Result := lsOk;
end;

procedure TLdLatestFrame.ClearFrame;
begin
  EnterCriticalSection(FLock);
  try
    FFrame := Default(TLdFrame);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TLdLatestFrame.Snapshot(out Frame: TLdFrame): Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Frame := FFrame;
  finally
    LeaveCriticalSection(FLock);
  end;
  Result := ValidFrame(Frame);
end;

end.

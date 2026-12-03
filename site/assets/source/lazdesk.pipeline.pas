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
  ILdFrameSink = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A1A}']
    function Consume(const Frame: TLdFrame): TLdStatus;
  end;

  ILdEncodedSink = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A1B}']
    function ConsumeEncoded(const Encoded: TLdEncoded):
      TLdStatus;
  end;

  TLdPipelineStats = record
    Captured, Delivered, Encoded, Dropped, Failed: QWord;
  end;
  // Caller-owned synchronous scheduler. No threads or network dependencies.
  // Compose branches with AddSink; shared encoded output via AddEncodedSink.
  // Sinks are called sequentially; a slow sink must queue itself if desired.
  TLdPipeline = class
  private
    FSource: ILdCapture;
    FEncoder: ILdEncoder;
    FProcessors: array of ILdProcessor;
    FSinks: array of ILdFrameSink;
    FEncodedSinks: array of ILdEncodedSink;
    FStats: TLdPipelineStats;
  public
    constructor Create(const Source: ILdCapture);
    procedure AddProcessor(const P: ILdProcessor);
    procedure AddSink(const S: ILdFrameSink);
    procedure SetEncoder(const E: ILdEncoder);
    procedure AddEncodedSink(const S: ILdEncodedSink);
    function Step: TLdStatus;
    property Stats: TLdPipelineStats read FStats;
  end;

  TLdDecodeSink = class(TInterfacedObject, ILdEncodedSink)
  private
    FDecoder: ILdDecoder;
    FDest: ILdFrameSink;
  public
    constructor Create(const Decoder: ILdDecoder; const Dest: ILdFrameSink);
    function ConsumeEncoded(const Encoded: TLdEncoded): TLdStatus;
  end;

  TLdProcessSink = class(TInterfacedObject, ILdFrameSink)
  private
    FProcessor: ILdProcessor;
    FDest: ILdFrameSink;
  public
    constructor Create(const Processor: ILdProcessor; const Dest: ILdFrameSink);
    function Consume(const Frame: TLdFrame): TLdStatus;
  end;

  TLdEncodeSink = class(TInterfacedObject, ILdFrameSink)
  private
    FEncoder: ILdEncoder;
    FDest: ILdEncodedSink;
  public
    constructor Create(const Encoder: ILdEncoder; const Dest: ILdEncodedSink);
    function Consume(const Frame: TLdFrame): TLdStatus;
  end;

  TLdLatestFrame = class(TInterfacedObject, ILdFrameSink)
  private
    FLock: TRTLCriticalSection;
    FFrame: TLdFrame;
  public
    constructor Create;
    destructor Destroy; override;
    function Consume(const Frame: TLdFrame): TLdStatus;
    function Snapshot(out Frame: TLdFrame): Boolean;
  end;

implementation

constructor TLdPipeline.Create(const Source: ILdCapture);
begin
  inherited Create;
  if Source = nil then
    raise ELazDesk.Create('Missing source');
  FSource := Source;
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
    if Result = lsOk then
      Result := A;
  end;
end;

begin
  if (Length(FEncodedSinks) > 0) and (FEncoder = nil) then
    Exit(lsInvalid);
  Result := FSource.Next(F);
  if Result <> lsOk then
    Exit;
  if not ValidFrame(F) then
    Exit(lsInvalid);
  Inc(FStats.Captured);
  for I := 0 to High(FProcessors) do
  begin
    Result := FProcessors[I].Process(F, T);
    if Result <> lsOk then
      Exit;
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

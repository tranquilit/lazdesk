unit lazdesk.codec.jpeg;

{$mode objfpc}
{$H+}
{$B-}
{$pointermath on}

interface

uses
  lazdesk.codec;

type
  /// JPEG implementation preference: automatic, native TurboJPEG or Pascal fallback.
  TLdJpegBackend = (jbAuto, jbTurboJpeg, jbPascal);

  /// Optional encoder interface identifying the JPEG implementation actually selected.
  ILdJpegEncoderInfo = interface
    ['{47A02F20-382C-42F8-BB56-B826DA42F982}']
    /// Return the effective JPEG implementation name.
    function ImplementationName: string;
  end;

/// One encoder with a bounded persistent region pool (1 = sequential).
// Auto prefers TurboJPEG, falling back to the compiled-in FCL writer.
function CreateJpegEncoder(Quality: Integer = 80; Threads: Integer = 3;
  Backend: TLdJpegBackend = jbAuto): ILdEncoder;
/// Parse a textual JPEG backend preference.
function ParseJpegBackend(const Name: string): TLdJpegBackend;

/// Link this unit to register JPEG. Decoding can use FCL without TurboJPEG.
// ForcePascal is useful for portable tests and hosts without the native library.
function CreateJpegDecoder(ForcePascal: Boolean = False): ILdDecoder;

implementation

uses
  SysUtils,
  Math,
  Classes,
  SyncObjs,
  FPImage,
  FPReadJPEG,
  FPWriteJPEG,
  lazdesk.core,
  lazdesk.processing,
  kvm_frame,
  kvm_turbojpeg,
  kvm_turbojpeg_decode,
  kvm_jpeg_guard;

const
  /// About 200 us of encoding, several times the cost of waking a thread.
  MinWorkerPixels = 32768;

type
  // One workspace per encoder/worker. Never share mutable FCL state.
  TLdJpegWorkspace = record
    Image: TFPMemoryImage;
    Writer: TFPWriterJPEG;
    Stream: TMemoryStream;
  end;
  TLdJpegInputStream = class(TCustomMemoryStream)
  private
    FData: RawByteString;
  public
    constructor Create(const Data: RawByteString);
    function Write(const Buffer; Count: LongInt): LongInt; override;
  end;
  // Each worker owns a native handle and a private result array. The
  // coordinator waits for all submitted jobs, even on a partial failure.
  TLdJpegRegionWorker = class(TThread)
  private
    fWake, fDone: TEvent;
    fStarted, fUseTurbo: Boolean;
    fFrame: TRgbFrame;
    fInfo: TLdFrameInfo;
    fRegions: TLdRects;
    fFirst, fStep, fQuality: Integer;
    fResult: TLdEncodedPatches;
    fStatus: TLdStatus;
  protected
    procedure Execute; override;
  public
    constructor Create(UseTurbo: Boolean);
    destructor Destroy; override;
    procedure Submit(const Frame: TRgbFrame; const Info: TLdFrameInfo;
      const Regions: TLdRects; Quality, First, Step: Integer);
    function Collect(var Patches: TLdEncodedPatches): TLdStatus;
  end;

  TLdJpegEncoder = class(TInterfacedObject, ILdEncoder, ILdEncoderQuality,
    ILdRegionEncoder, ILdJpegEncoderInfo)
  private
    FEncoder: TTurboJpegEncoder;
    FWorkspace: TLdJpegWorkspace;
    FQuality: Integer;
    fThreads: Integer;
    fWorkers: array of TLdJpegRegionWorker;
  public
    constructor Create(Q, Threads: Integer; Backend: TLdJpegBackend);
    destructor Destroy; override;
    function Codec: TLdCodec;
    procedure Reset;
    function Quality: Integer;
    function ImplementationName: string;
    function SetQuality(Value: Integer): TLdStatus;
    function Encode(const Frame: TLdFrame; out Encoded: TLdEncoded): TLdStatus;
    function EncodeRegions(const Frame: TLdFrame; const Regions: TLdRects;
      out Patches: TLdEncodedPatches): TLdStatus;
  end;

  TLdJpegDecoder = class(TInterfacedObject, ILdDecoder, ILdRegionDecoder)
  private
    FDecoder: TKvmTurboJpegDecoder;
  public
    constructor Create(ForcePascal: Boolean);
    destructor Destroy; override;
    function Codec: TLdCodec;
    procedure Reset;
    function Decode(const Encoded: TLdEncoded; out Frame: TLdFrame): TLdStatus;
    function CanDecodeRegions: Boolean;
    function DecodeRegion(const Encoded: TLdEncoded; const Area: TLdRect;
      var Dest: TLdFrame): TLdStatus;
  end;

function JpegSource(const Frame: TLdFrame; out R: TRgbFrame): TLdStatus;
var
  F: TLdFrame;
begin
  R := Default(TRgbFrame);
  if not ValidFrame(Frame) then
    Exit(lsInvalid);
  if Frame.Info.Format in [pfRGB24, pfBGR24] then
    F := Frame
  else if ConvertFrame(Frame, pfBGR24, F) <> lsOk then
    Exit(lsInvalid);
  R.Width := F.Info.Width;
  R.Height := F.Info.Height;
  R.RGB := F.Pixels;
  if F.Info.Format = pfBGR24 then
    R.Order := kpoBGR
  else
    R.Order := kpoRGB;
  Result := lsOk;
end;

procedure ClearWorkspace(var W: TLdJpegWorkspace);
begin
  FreeAndNil(W.Image);
  FreeAndNil(W.Writer);
  FreeAndNil(W.Stream);
end;

constructor TLdJpegInputStream.Create(const Data: RawByteString);
begin
  inherited Create;
  FData := Data;
  SetPointer(Pointer(FData), Length(FData));
end;

function TLdJpegInputStream.Write(const Buffer; Count: LongInt): LongInt;
begin
  raise EStreamError.Create('Read-only JPEG input');
end;

// FCL is compiled into the application; no libjpeg at runtime. Each
// encoder/worker retains its own image, writer and stream until reset.
function EncodePascalJpeg(const Source: TRgbFrame; const R: TLdRect;
  Quality: Integer; var W: TLdJpegWorkspace; out Jpeg: RawByteString): Boolean;
var
  X, Y: Integer;
  P: PByte;
  Color: TFPColor;
begin
  Result := False;
  Jpeg := '';
  if not ValidRect(R, Source.Width, Source.Height) or
     (Quality < 1) or (Quality > 100) or
     (Length(Source.RGB) <> Int64(Source.Width) * Source.Height * 3) then
    Exit;
  try
    if W.Image = nil then
      W.Image := TFPMemoryImage.Create(R.W, R.H)
    else if (W.Image.Width <> R.W) or (W.Image.Height <> R.H) then
    begin
      FreeAndNil(W.Image);
      W.Image := TFPMemoryImage.Create(R.W, R.H);
    end;
    if W.Writer = nil then
      W.Writer := TFPWriterJPEG.Create;
    if W.Stream = nil then
      W.Stream := TMemoryStream.Create;
    W.Writer.CompressionQuality := Quality;
    W.Writer.ProgressiveEncoding := False;
    W.Writer.GrayScale := False;
    Color.Alpha := $ffff;
    for Y := 0 to R.H - 1 do
    begin
      P := PByte(Pointer(Source.RGB)) +
        ((R.Y + Y) * Source.Width + R.X) * 3;
      for X := 0 to R.W - 1 do
      begin
        if Source.Order = kpoBGR then
        begin
          Color.Blue := Word(P[0]) * 257;
          Color.Red := Word(P[2]) * 257;
        end
        else
        begin
          Color.Red := Word(P[0]) * 257;
          Color.Blue := Word(P[2]) * 257;
        end;
        Color.Green := Word(P[1]) * 257;
        W.Image.Colors[X, Y] := Color;
        Inc(P, 3);
      end;
    end;
    W.Stream.Size := 0;
    W.Stream.Position := 0;
    W.Image.SaveToStream(W.Stream, W.Writer);
    if (W.Stream.Size < 1) or (W.Stream.Size > LDMaxEncodedBytes) then
      Exit;
    SetLength(Jpeg, SizeInt(W.Stream.Size));
    Move(W.Stream.Memory^, Jpeg[1], Length(Jpeg));
    Result := True;
  except
    Jpeg := '';
    ClearWorkspace(W);
  end;
end;

function EncodeOne(Encoder: TTurboJpegEncoder; const Source: TRgbFrame;
  const Info: TLdFrameInfo; const R: TLdRect; Quality: Integer;
  var Workspace: TLdJpegWorkspace; out Patch: TLdEncodedPatch): TLdStatus;
begin
  Patch := Default(TLdEncodedPatch);
  if Encoder = nil then
  begin
    if not EncodePascalJpeg(Source, R, Quality, Workspace, Patch.Encoded.Data) then
      Exit(lsFailed);
  end
  else if not Encoder.EncodeRect(Source, R.X, R.Y, R.W, R.H, Quality,
      Patch.Encoded.Data) then
    Exit(lsFailed);
  Patch.Area := R;
  Patch.Encoded.Info := Info;
  Patch.Encoded.Info.Width := R.W;
  Patch.Encoded.Info.Height := R.H;
  Patch.Encoded.Info.Format := pfBGR24;
  Patch.Encoded.Info.Stride := R.W * 3;
  Patch.Encoded.Codec := lcJpeg;
  Patch.Encoded.KeyFrame := True;
  Result := lsOk;
end;

constructor TLdJpegRegionWorker.Create(UseTurbo: Boolean);
begin
  inherited Create(True);
  fUseTurbo := UseTurbo;
  FreeOnTerminate := False;
  fWake := TEvent.Create(nil, False, False, '');
  fDone := TEvent.Create(nil, False, False, '');
  Start;
  fStarted := True;
end;

destructor TLdJpegRegionWorker.Destroy;
begin
  Terminate;
  if fWake <> nil then
    fWake.SetEvent;
  if fStarted then
    WaitFor;
  inherited Destroy;
  fWake.Free;
  fDone.Free;
end;

procedure TLdJpegRegionWorker.Submit(const Frame: TRgbFrame;
  const Info: TLdFrameInfo; const Regions: TLdRects;
  Quality, First, Step: Integer);
begin
  // Only the coordinator submits/collects, with exactly one outstanding job.
  fFrame := Frame;
  fInfo := Info;
  fRegions := Regions;
  fQuality := Quality;
  fFirst := First;
  fStep := Step;
  fWake.SetEvent;
end;

procedure TLdJpegRegionWorker.Execute;
var
  Encoder: TTurboJpegEncoder;
  Workspace: TLdJpegWorkspace;
  I, N: Integer;
begin
  Encoder := nil;
  Workspace := Default(TLdJpegWorkspace);
  try
    while not Terminated do
    begin
      if fWake.WaitFor(High(Cardinal)) <> wrSignaled then
        Continue;
      if Terminated then
        Break;
      try
        if fUseTurbo and (Encoder = nil) then
          Encoder := TTurboJpegEncoder.Create;
        SetLength(fResult, 1 + (High(fRegions) - fFirst) div fStep);
        I := fFirst;
        N := 0;
        fStatus := lsOk;
        while I < Length(fRegions) do
        begin
          fStatus := EncodeOne(Encoder, fFrame, fInfo, fRegions[I],
            fQuality, Workspace, fResult[N]);
          if fStatus <> lsOk then
            Break;
          Inc(I, fStep);
          Inc(N);
        end;
      except
        fStatus := lsFailed;
      end;
      fFrame := Default(TRgbFrame);
      fRegions := nil;
      if fStatus <> lsOk then
        fResult := nil;
      fDone.SetEvent;
    end;
  finally
    ClearWorkspace(Workspace);
    Encoder.Free;
  end;
end;

function TLdJpegRegionWorker.Collect(var Patches: TLdEncodedPatches): TLdStatus;
var
  I: Integer;
begin
  if fDone.WaitFor(High(Cardinal)) <> wrSignaled then
    Exit(lsFailed);
  Result := fStatus;
  if Result = lsOk then
    for I := 0 to High(fResult) do
      Patches[fFirst + I * fStep] := fResult[I];
  fResult := nil;
end;

constructor TLdJpegEncoder.Create(Q, Threads: Integer; Backend: TLdJpegBackend);
begin
  inherited Create;
  if (Q < 1) or (Q > 100) then
    raise ELazDesk.Create('JPEG quality');
  if (Threads < 1) or (Threads > 8) then
    raise ELazDesk.Create('JPEG threads must be between 1 and 8');
  FQuality := Q;
  fThreads := Threads;
  if Backend <> jbPascal then
    try
      FEncoder := TTurboJpegEncoder.Create;
    except
      on E: ETurboJpeg do
        if Backend = jbTurboJpeg then
          raise;
    end;
end;

destructor TLdJpegEncoder.Destroy;
var
  I: Integer;
begin
  for I := 0 to High(fWorkers) do
    fWorkers[I].Free;
  ClearWorkspace(FWorkspace);
  FEncoder.Free;
  inherited Destroy;
end;

function TLdJpegEncoder.Codec: TLdCodec;
begin
  Result := lcJpeg;
end;

function TLdJpegEncoder.ImplementationName: string;
begin
  if FEncoder = nil then
    Result := 'pascal'
  else
    Result := 'turbojpeg';
end;

procedure TLdJpegEncoder.Reset;
begin
  ClearWorkspace(FWorkspace);
end;

function TLdJpegEncoder.Quality: Integer;
begin
  Result := FQuality;
end;

function TLdJpegEncoder.SetQuality(Value: Integer): TLdStatus;
begin
  if (Value < 1) or (Value > 100) then
    Exit(lsInvalid);
  FQuality := Value;
  Result := lsOk;
end;

function TLdJpegEncoder.Encode(const Frame: TLdFrame; out Encoded: TLdEncoded): TLdStatus;
var
  Source: TRgbFrame;
  R: TLdRect;
  Patch: TLdEncodedPatch;
begin
  Encoded := Default(TLdEncoded);
  Result := JpegSource(Frame, Source);
  if Result <> lsOk then
    Exit;
  R.X := 0;
  R.Y := 0;
  R.W := Source.Width;
  R.H := Source.Height;
  Result := EncodeOne(FEncoder, Source, Frame.Info, R, FQuality, FWorkspace, Patch);
  if Result = lsOk then
    Encoded := Patch.Encoded;
end;

function TLdJpegEncoder.EncodeRegions(const Frame: TLdFrame;
  const Regions: TLdRects; out Patches: TLdEncodedPatches): TLdStatus;
var
  Source: TRgbFrame;
  Work: TLdEncodedPatches;
  I, N, Workers, Submitted, Step: Integer;
  TotalArea: Int64;
  S: TLdStatus;
begin
  Patches := nil;
  if Length(Regions) > LDMaxPatches then
    Exit(lsInvalid);
  Result := JpegSource(Frame, Source);
  if Result <> lsOk then
    Exit;
  TotalArea := 0;
  for I := 0 to High(Regions) do
  begin
    if not ValidRect(Regions[I], Source.Width, Source.Height) then
      Exit(lsInvalid);
    Inc(TotalArea, Int64(Regions[I].W) * Regions[I].H);
    if TotalArea > Int64(Source.Width) * Source.Height then
      Exit(lsInvalid);
  end;
  N := Length(Regions);
  if N = 0 then
    Exit(lsOk);
  // One worker per extra region, unless the work is too small to be worth
  // waking a thread. Two or three large regions must be shared too: they are
  // the strips of a parallel full image and the screens of a batch.
  Workers := Min(fThreads - 1, N - 1);
  if Workers > TotalArea div MinWorkerPixels then
    Workers := TotalArea div MinWorkerPixels;
  while Length(fWorkers) < Workers do
  begin
    I := Length(fWorkers);
    SetLength(fWorkers, I + 1);
    try
      fWorkers[I] := TLdJpegRegionWorker.Create(FEncoder <> nil);
    except
      SetLength(fWorkers, I);
      Workers := I;
    end;
  end;
  Step := Workers + 1;
  SetLength(Work, N);
  Submitted := 0;
  Result := lsOk;
  try
    try
      for I := 0 to Workers - 1 do
      begin
        fWorkers[I].Submit(Source, Frame.Info, Regions, FQuality, I + 1, Step);
        Inc(Submitted);
      end;
      I := 0;
      while I < N do
      begin
        Result := EncodeOne(FEncoder, Source, Frame.Info, Regions[I],
          FQuality, FWorkspace, Work[I]);
        if Result <> lsOk then
          Break;
        Inc(I, Step);
      end;
    except
      Result := lsFailed;
    end;
  finally
    for I := 0 to Submitted - 1 do
    begin
      S := fWorkers[I].Collect(Work);
      if S <> lsOk then
        Result := S;
    end;
  end;
  if Result = lsOk then
    Patches := Work;
end;

constructor TLdJpegDecoder.Create(ForcePascal: Boolean);
begin
  inherited Create;
  if not ForcePascal then
  begin
    FDecoder := TKvmTurboJpegDecoder.Create;
    if not FDecoder.Available then
      FreeAndNil(FDecoder);
  end;
end;

destructor TLdJpegDecoder.Destroy;
begin
  FDecoder.Free;
  inherited Destroy;
end;

function TLdJpegDecoder.Codec: TLdCodec;
begin
  Result := lcJpeg;
end;

procedure TLdJpegDecoder.Reset;
begin
end;

function DecodePascalJpeg(const Encoded: TLdEncoded; out Pixels: RawByteString): Boolean;
var
  Stream: TLdJpegInputStream;
  Reader: TFPReaderJPEG;
  Image: TFPMemoryImage;
  X, Y: Integer;
  P: PByte;
  Color: TFPColor;
begin
  Result := False;
  Pixels := '';
  Stream := nil;
  Reader := nil;
  Image := nil;
  // Do not let untrusted JPEG dimensions trigger a larger allocation.
  if not JpegMatchesSize(Encoded.Data, Encoded.Info.Width, Encoded.Info.Height) then
    Exit;
  try
    try
      Stream := TLdJpegInputStream.Create(Encoded.Data);
      Reader := TFPReaderJPEG.Create;
      Image := TFPMemoryImage.Create(0, 0);
      Image.LoadFromStream(Stream, Reader);
      if (Image.Width <> Encoded.Info.Width) or (Image.Height <> Encoded.Info.Height) then
        Exit;
      SetLength(Pixels, FrameSize(Encoded.Info));
      P := Pointer(Pixels);
      for Y := 0 to Image.Height - 1 do
        for X := 0 to Image.Width - 1 do
        begin
          Color := Image.Colors[X, Y];
          P[0] := Color.Blue shr 8;
          P[1] := Color.Green shr 8;
          P[2] := Color.Red shr 8;
          Inc(P, 3);
        end;
      Result := True;
    except
      Pixels := '';
    end;
  finally
    Image.Free;
    Reader.Free;
    Stream.Free;
  end;
end;

function TLdJpegDecoder.Decode(const Encoded: TLdEncoded; out Frame: TLdFrame): TLdStatus;
begin
  Frame := Default(TLdFrame);
  if (Encoded.Codec <> lcJpeg) or not Encoded.KeyFrame or (Encoded.Info.Format <> pfBGR24) or
    (FrameSize(Encoded.Info) = 0) or (Length(Encoded.Data) = 0) or (Length(Encoded.Data) >
    LDMaxEncodedBytes) then
    Exit(lsInvalid);
  if not JpegMatchesSize(Encoded.Data, Encoded.Info.Width, Encoded.Info.Height) then
    Exit(lsInvalid);
  if FDecoder <> nil then
  begin
    if not FDecoder.DecodeToBgr(Encoded.Data, Encoded.Info.Width, Encoded.Info.Height,
      Frame.Pixels) then
      Exit(lsInvalid);
  end
  else if not DecodePascalJpeg(Encoded, Frame.Pixels) then
    Exit(lsInvalid);
  Frame.Info := Encoded.Info;
  if not ValidFrame(Frame) then
  begin
    Frame := Default(TLdFrame);
    Exit(lsInvalid);
  end;
  Result := lsOk;
end;

function TLdJpegDecoder.CanDecodeRegions: Boolean;
begin
  Result := FDecoder <> nil;
end;

function TLdJpegDecoder.DecodeRegion(const Encoded: TLdEncoded; const Area: TLdRect;
  var Dest: TLdFrame): TLdStatus;
begin
  if FDecoder = nil then
    Exit(lsUnsupported);
  if (Encoded.Codec <> lcJpeg) or not Encoded.KeyFrame or
    (Encoded.Info.Format <> pfBGR24) or (Dest.Info.Format <> pfBGR24) or
    not ValidFrame(Dest) or not ValidRect(Area, Dest.Info.Width, Dest.Info.Height) or
    (Encoded.Info.Width <> Area.W) or (Encoded.Info.Height <> Area.H) or
    (FrameSize(Encoded.Info) = 0) or not JpegMatchesSize(Encoded.Data, Area.W, Area.H) then
    Exit(lsInvalid);
  UniqueString(Dest.Pixels);
  if not FDecoder.DecodeIntoBgr(Encoded.Data, Area.X, Area.Y, Area.W, Area.H,
    Dest.Info.Width, Dest.Info.Height, Dest.Pixels) then Exit(lsInvalid);
  Result := lsOk;
end;

function ParseJpegBackend(const Name: string): TLdJpegBackend;
begin
  if SameText(Name, 'auto') then
    Result := jbAuto
  else if SameText(Name, 'turbojpeg') then
    Result := jbTurboJpeg
  else if SameText(Name, 'pascal') then
    Result := jbPascal
  else
    raise ELazDesk.Create('JPEG backend must be auto, turbojpeg or pascal');
end;

function CreateJpegEncoder(Quality, Threads: Integer;
  Backend: TLdJpegBackend): ILdEncoder;
begin
  Result := TLdJpegEncoder.Create(Quality, Threads, Backend);
end;

function Enc(Quality: Integer): ILdEncoder;
begin
  Result := CreateJpegEncoder(Quality);
end;

function CreateJpegDecoder(ForcePascal: Boolean): ILdDecoder;
begin
  Result := TLdJpegDecoder.Create(ForcePascal);
end;

function Dec: ILdDecoder;
begin
  Result := CreateJpegDecoder;
end;

initialization
  RegisterCodec(lcJpeg, @Enc, @Dec);
end.

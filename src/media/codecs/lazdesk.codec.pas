unit lazdesk.codec;

{$mode objfpc}
{$H+}
{$B-}
{$pointermath on}

interface

uses
  SysUtils,
  lazdesk.core;

type
  /// Frame encoder contract, independent of transport and native capture.
  ILdEncoder = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A15}']
    /// Encode a valid frame using the current codec configuration.
    function Encode(const Frame: TLdFrame;
      out Encoded: TLdEncoded): TLdStatus;
    /// Return the codec identifier used by this instance.
    function Codec: TLdCodec;
    /// Reset codec state before establishing a new independent video base.
    procedure Reset;
  end;

  /// Optional owner-thread quality adjustment; the encoded format is unchanged.
  ILdEncoderQuality = interface
    ['{F41F8994-C3DF-4A14-8565-FB15D1949F1B}']
    /// Return the encoder's current quality setting.
    function Quality: Integer;
    /// Attempt to apply a new encoder quality setting.
    function SetQuality(Value: Integer): TLdStatus;
  end;

  /// Optional bulk encoding of independently decodable rectangles. Results
  // preserve the requested order and are published only on complete success.
  ILdRegionEncoder = interface
    ['{FA541F5E-76A7-4B91-85AD-5D8D1B4EF63C}']
    /// Encode the requested source regions as independent patches.
    function EncodeRegions(const Frame: TLdFrame; const Regions: TLdRects;
      out Patches: TLdEncodedPatches): TLdStatus;
  end;

  /// Portable decoder contract producing CPU frame pixels from encoded data.
  ILdDecoder = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A16}']
    /// Decode and validate an encoded frame into the output frame.
    function Decode(const Encoded: TLdEncoded;
      out Frame: TLdFrame): TLdStatus;
    /// Return the codec identifier used by this instance.
    function Codec: TLdCodec;
    /// Reset codec state before establishing a new independent video base.
    procedure Reset;
  end;

  /// Optional decoder into a caller-owned canonical destination. On failure
  // the destination may have been modified and MUST NOT be published.
  ILdRegionDecoder = interface
    ['{8AC16E02-6871-4146-9D8F-E14F69A61305}']
    /// Report whether this decoder supports decoding directly into a destination region.
    function CanDecodeRegions: Boolean;
    /// Decode an encoded region into a caller-provided destination surface.
    function DecodeRegion(const Encoded: TLdEncoded; const Area: TLdRect;
      var Dest: TLdFrame): TLdStatus;
  end;

  /// Registered callback for creating an encoder of a codec.
  TLdEncoderFactory = function(Quality: Integer): ILdEncoder;

  /// Registered callback for creating a decoder of a codec.
  TLdDecoderFactory = function: ILdDecoder;

/// Register encoder and decoder factories for a codec at startup.
procedure RegisterCodec(C: TLdCodec; E: TLdEncoderFactory; D: TLdDecoderFactory);
/// Instantiate the registered encoder for the requested codec.
function CreateEncoder(C: TLdCodec; Quality: Integer = 80): ILdEncoder;
/// Instantiate the registered decoder for the requested codec.
function CreateDecoder(C: TLdCodec): ILdDecoder;
/// Report whether a codec has registered encoder and decoder factories.
function CodecAvailable(C: TLdCodec): Boolean;
/// Encode regions through the specialized encoder interface or the portable fallback.
function EncodeFrameRegions(const Encoder: ILdEncoder; const Frame: TLdFrame;
  const Regions: TLdRects; out Patches: TLdEncodedPatches): TLdStatus;

implementation

uses
  lazdesk.processing;

type
  TLdBasicCodec = class(TInterfacedObject, ILdEncoder, ILdDecoder)
  private
    FCodec: TLdCodec;
  public
    constructor Create(C: TLdCodec);
    function Encode(const Frame: TLdFrame; out Encoded: TLdEncoded): TLdStatus;
    function Decode(const Encoded: TLdEncoded; out Frame: TLdFrame): TLdStatus;
    function Codec: TLdCodec;
    procedure Reset;
  end;

var
  Encoders: array[TLdCodec] of TLdEncoderFactory;
  Decoders: array[TLdCodec] of TLdDecoderFactory;

function EncodeFrameRegions(const Encoder: ILdEncoder; const Frame: TLdFrame;
  const Regions: TLdRects; out Patches: TLdEncodedPatches): TLdStatus;
var
  Batch: ILdRegionEncoder;
  Work: TLdEncodedPatches;
  Tile: TLdFrame;
  I: Integer;
  TotalArea: Int64;
begin
  Patches := nil;
  if (Encoder = nil) or not ValidFrame(Frame) or
     (Encoder.Codec = lcH264) or (Length(Regions) > LDMaxPatches) then
    Exit(lsInvalid);
  TotalArea := 0;
  for I := 0 to High(Regions) do
  begin
    if not ValidRect(Regions[I], Frame.Info.Width, Frame.Info.Height) then
      Exit(lsInvalid);
    Inc(TotalArea, Int64(Regions[I].W) * Regions[I].H);
    if TotalArea > Int64(Frame.Info.Width) * Frame.Info.Height then
      Exit(lsInvalid);
  end;
  if Length(Regions) = 0 then
    Exit(lsOk);
  if Supports(Encoder, ILdRegionEncoder, Batch) then
  begin
    Result := Batch.EncodeRegions(Frame, Regions, Work);
    if Result <> lsOk then
      Exit;
  end
  else
  begin
    SetLength(Work, Length(Regions));
    for I := 0 to High(Regions) do
    begin
      Work[I].Area := Regions[I];
      Result := CropFrame(Frame, Regions[I], Tile);
      if Result <> lsOk then
        Exit;
      Result := Encoder.Encode(Tile, Work[I].Encoded);
      if Result <> lsOk then
        Exit;
    end;
  end;
  if Length(Work) <> Length(Regions) then
    Exit(lsInvalid);
  for I := 0 to High(Work) do
    with Work[I] do
      if (Area.X <> Regions[I].X) or (Area.Y <> Regions[I].Y) or
         (Area.W <> Regions[I].W) or (Area.H <> Regions[I].H) or
         (Encoded.Codec <> Encoder.Codec) or not Encoded.KeyFrame or
         (Encoded.Info.Width <> Regions[I].W) or
         (Encoded.Info.Height <> Regions[I].H) or
         (Encoded.Info.Sequence <> Frame.Info.Sequence) or
         (Encoded.Info.TimeMs <> Frame.Info.TimeMs) or
         (FrameSize(Encoded.Info) = 0) or (Encoded.Data = '') then
        Exit(lsInvalid);
  Patches := Work;
  Result := lsOk;
end;

constructor TLdBasicCodec.Create(C: TLdCodec);
begin
  inherited Create;
  FCodec := C;
end;

function TLdBasicCodec.Codec: TLdCodec;
begin
  Result := FCodec;
end;

procedure TLdBasicCodec.Reset;
begin
end;

function TLdBasicCodec.Encode(const Frame: TLdFrame; out Encoded: TLdEncoded): TLdStatus;
var
  I, J, N, Run: SizeInt;
  V: AnsiChar;
begin
  Encoded := Default(TLdEncoded);
  if not ValidFrame(Frame) then
    Exit(lsInvalid);
  Encoded.Info := Frame.Info;
  Encoded.Codec := FCodec;
  Encoded.KeyFrame := True;
  if FCodec = lcRaw then
  begin
    Encoded.Data := Frame.Pixels;
    Exit(lsOk);
  end;
  // Simple bounded byte RLE; worst case twice the input; no wire dependency.
  N := Length(Frame.Pixels);
  SetLength(Encoded.Data, N * 2);
  I := 1;
  J := 1;
  while I <= N do
  begin
    V := Frame.Pixels[I];
    Run := 1;
    while (Run < 255) and (I + Run <= N) and (Frame.Pixels[I + Run] = V) do
      Inc(Run);
    Encoded.Data[J] := AnsiChar(Run);
    Encoded.Data[J + 1] := V;
    Inc(J, 2);
    Inc(I, Run);
  end;
  SetLength(Encoded.Data, J - 1);
  Result := lsOk;
end;

function TLdBasicCodec.Decode(const Encoded: TLdEncoded; out Frame: TLdFrame): TLdStatus;
var
  N, I, J, K: SizeInt;
begin
  Frame := Default(TLdFrame);
  N := FrameSize(Encoded.Info);
  if (N = 0) or (Encoded.Codec <> FCodec) or not Encoded.KeyFrame then
    Exit(lsInvalid);
  if FCodec = lcRaw then
  begin
    if Length(Encoded.Data) <> N then
      Exit(lsInvalid);
    Frame.Info := Encoded.Info;
    Frame.Pixels := Encoded.Data;
    Exit(lsOk);
  end;
  if (Length(Encoded.Data) = 0) or Odd(Length(Encoded.Data)) or (Length(Encoded.Data) > 2 * N) then
    Exit(lsInvalid);
  // Validate expansion before allocating output.
  I := 1;
  J := 0;
  while I <= Length(Encoded.Data) do
  begin
    K := Ord(Encoded.Data[I]);
    if K = 0 then
      Exit(lsInvalid);
    Inc(J, K);
    if J > N then
      Exit(lsInvalid);
    Inc(I, 2);
  end;
  if J <> N then
    Exit(lsInvalid);
  Frame.Info := Encoded.Info;
  SetLength(Frame.Pixels, N);
  I := 1;
  J := 1;
  while I <= Length(Encoded.Data) do
  begin
    K := Ord(Encoded.Data[I]);
    FillChar(Frame.Pixels[J], K, Ord(Encoded.Data[I + 1]));
    Inc(J, K);
    Inc(I, 2);
  end;
  Result := lsOk;
end;

function RawEncoder(Quality: Integer): ILdEncoder;
begin
  Result := TLdBasicCodec.Create(lcRaw);
end;

function RawDecoder: ILdDecoder;
begin
  Result := TLdBasicCodec.Create(lcRaw);
end;

function RleEncoder(Quality: Integer): ILdEncoder;
begin
  Result := TLdBasicCodec.Create(lcRle);
end;

function RleDecoder: ILdDecoder;
begin
  Result := TLdBasicCodec.Create(lcRle);
end;

procedure RegisterCodec(C: TLdCodec; E: TLdEncoderFactory; D: TLdDecoderFactory);
begin
  if Assigned(Encoders[C]) or not Assigned(E) or not Assigned(D) then
    raise ELazDesk.Create('Invalid or duplicate codec');
  Encoders[C] := E;
  Decoders[C] := D;
end;

function CodecAvailable(C: TLdCodec): Boolean;
begin
  Result := Assigned(Encoders[C]) and Assigned(Decoders[C]);
end;

function CreateEncoder(C: TLdCodec; Quality: Integer): ILdEncoder;
begin
  if not CodecAvailable(C) then
    raise ELazDesk.Create('Encoder not registered');
  Result := Encoders[C](Quality);
end;

function CreateDecoder(C: TLdCodec): ILdDecoder;
begin
  if not CodecAvailable(C) then
    raise ELazDesk.Create('Decoder not registered');
  Result := Decoders[C]();
end;

initialization
  RegisterCodec(lcRaw, @RawEncoder, @RawDecoder);
  RegisterCodec(lcRle, @RleEncoder, @RleDecoder);
end.

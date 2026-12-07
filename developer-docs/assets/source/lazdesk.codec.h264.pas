unit lazdesk.codec.h264;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  lazdesk.codec;

/// The provided native bridge produces SPS/PPS/IDR on every encoded frame.
// A future inter-frame codec needs a streaming/flush and keyframe contract.
function CreateH264Encoder(const Name, Device: string; FPS, Kbps: Integer): ILdEncoder;

implementation

uses
  SysUtils,
  lazdesk.core,
  lazdesk.processing,
  kvm_codec,
  kvm_frame;

type
  TLdH264Encoder = class(TInterfacedObject, ILdEncoder)
  private
    FName, FDevice: string;
    FFPS, FKbps, FW, FH: Integer;
    FEncoder: TKvmH264Encoder;
  public
    constructor Create(const Name, Device: string; FPS, Kbps: Integer);
    destructor Destroy; override;
    function Codec: TLdCodec;
    procedure Reset;
    function Encode(const Frame: TLdFrame; out Encoded: TLdEncoded): TLdStatus;
  end;

  TLdH264Decoder = class(TInterfacedObject, ILdDecoder)
  private
    FDecoder: TKvmH264Decoder;
  public
    constructor Create;
    destructor Destroy; override;
    function Codec: TLdCodec;
    procedure Reset;
    function Decode(const Encoded: TLdEncoded; out Frame: TLdFrame): TLdStatus;
  end;

constructor TLdH264Encoder.Create(const Name, Device: string; FPS, Kbps: Integer);
var
  Why: string;
begin
  inherited Create;
  if (FPS < 1) or (FPS > 60) or (Kbps < 128) or (Kbps > 100000) then
    raise ELazDesk.Create('H264 settings');
  if not kvm_codec.CodecAvailable(Why) then
    raise ELazDesk.Create(Why);
  FName := Name;
  FDevice := Device;
  FFPS := FPS;
  FKbps := Kbps;
end;

destructor TLdH264Encoder.Destroy;
begin
  Reset;
  inherited Destroy;
end;

function TLdH264Encoder.Codec: TLdCodec;
begin
  Result := lcH264;
end;

procedure TLdH264Encoder.Reset;
begin
  FreeAndNil(FEncoder);
  FW := 0;
  FH := 0;
end;

function TLdH264Encoder.Encode(const Frame: TLdFrame; out Encoded: TLdEncoded): TLdStatus;
var
  F: TLdFrame;
  R: TRgbFrame;
  Why: string;
begin
  Encoded := Default(TLdEncoded);
  if not ValidFrame(Frame) then
    Exit(lsInvalid);
  if Odd(Frame.Info.Width) or Odd(Frame.Info.Height) then
    Exit(lsUnsupported);
  if Frame.Info.Format in [pfRGB24, pfBGR24] then
    F := Frame
  else if ConvertFrame(Frame, pfRGB24, F) <> lsOk then
    Exit(lsInvalid);
  if (FEncoder = nil) or (FW <> F.Info.Width) or (FH <> F.Info.Height) then
  begin
    Reset;
    FEncoder := TKvmH264Encoder.Create(FName, FDevice, F.Info.Width, F.Info.Height, FFPS, FKbps);
    FW := F.Info.Width;
    FH := F.Info.Height;
  end;
  R.Width := FW;
  R.Height := FH;
  R.RGB := F.Pixels;
  R.Order := kpoRGB;
  if F.Info.Format = pfBGR24 then
    R.Order := kpoBGR;
  if not FEncoder.Encode(R, Encoded.Data, Why) then
    Exit(lsFailed);
  Encoded.Info := F.Info;
  Encoded.Info.Format := pfRGB24;
  Encoded.Info.Stride := FW * 3;
  Encoded.Codec := lcH264;
  Encoded.KeyFrame := True;
  Result := lsOk;
end;

constructor TLdH264Decoder.Create;
begin
  inherited Create;
  FDecoder := TKvmH264Decoder.Create;
end;

destructor TLdH264Decoder.Destroy;
begin
  FDecoder.Free;
  inherited Destroy;
end;

function TLdH264Decoder.Codec: TLdCodec;
begin
  Result := lcH264;
end;

procedure TLdH264Decoder.Reset;
begin
  FreeAndNil(FDecoder);
  FDecoder := TKvmH264Decoder.Create;
end;

function TLdH264Decoder.Decode(const Encoded: TLdEncoded; out Frame: TLdFrame): TLdStatus;
var
  R: TRgbFrame;
  Why: string;
begin
  Frame := Default(TLdFrame);
  if (Encoded.Codec <> lcH264) or not Encoded.KeyFrame or (Encoded.Info.Format <> pfRGB24) or
    (FrameSize(Encoded.Info) = 0) then
    Exit(lsInvalid);
  if not FDecoder.Decode(Encoded.Data, Encoded.Info.Width, Encoded.Info.Height, R, Why) then
    Exit(lsInvalid);
  Frame.Info := Encoded.Info;
  Frame.Pixels := R.RGB;
  if not ValidFrame(Frame) then
    Exit(lsInvalid);
  Result := lsOk;
end;

function CreateH264Encoder(const Name, Device: string; FPS, Kbps: Integer): ILdEncoder;
begin
  Result := TLdH264Encoder.Create(Name, Device, FPS, Kbps);
end;

function Enc(Quality: Integer): ILdEncoder;
begin
  Result := CreateH264Encoder('auto', '', 15, 4000);
end;

function Dec: ILdDecoder;
begin
  Result := TLdH264Decoder.Create;
end;

initialization
  RegisterCodec(lcH264, @Enc, @Dec);
end.

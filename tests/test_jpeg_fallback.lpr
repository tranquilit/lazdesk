program test_jpeg_fallback;

{$mode objfpc}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  SysUtils,
  lazdesk.core,
  lazdesk.codec,
  lazdesk.codec.jpeg;

var
  Fixture: TFileStream;
  Decoder: ILdDecoder;
  Encoded: TLdEncoded;
  Frame, Source: TLdFrame;
  Encoder, Parallel: ILdEncoder;
  Info: ILdJpegEncoderInfo;
  Areas: TLdRects;
  Patches, ParallelPatches: TLdEncodedPatches;
  I: Integer;
begin
  if ParamCount <> 1 then
    raise ELazDesk.Create('Expected path to 5x3 JPEG fixture');
  Fixture := TFileStream.Create(ParamStr(1), fmOpenRead or fmShareDenyWrite);
  try
    Encoded := Default(TLdEncoded);
    Encoded.Info.Width := 5;
    Encoded.Info.Height := 3;
    Encoded.Info.Stride := 15;
    Encoded.Info.Format := pfBGR24;
    Encoded.Info.Sequence := 1;
    Encoded.Codec := lcJpeg;
    Encoded.KeyFrame := True;
    if (Fixture.Size < 1) or (Fixture.Size > LDMaxPayload) then
      raise ELazDesk.Create('Invalid JPEG fixture size');
    SetLength(Encoded.Data, Fixture.Size);
    Fixture.ReadBuffer(Encoded.Data[1], Length(Encoded.Data));
  finally
    Fixture.Free;
  end;
  Decoder := CreateJpegDecoder(True);
  Require(Decoder.Decode(Encoded, Frame), 'Decode JPEG using FCL only');
  if not ValidFrame(Frame) or (Frame.Info.Width <> 5) or (Frame.Info.Height <> 3) or
     (Frame.Info.Stride <> 15) then
    raise ELazDesk.Create('FCL JPEG geometry');
  Inc(Encoded.Info.Width);
  Inc(Encoded.Info.Stride, 3);
  if Decoder.Decode(Encoded, Frame) = lsOk then
    raise ELazDesk.Create('Invalid JPEG geometry accepted');
  WriteLn('PASS: original LazDesk fixture decoded without TurboJPEG');

  Encoder := CreateJpegEncoder(85, 1, jbPascal);
  if not Supports(Encoder, ILdJpegEncoderInfo, Info) or
     (Info.ImplementationName <> 'pascal') then
    raise ELazDesk.Create('Forced software JPEG backend not selected');
  Source := NewFrame(101, 57, pfRGB24, 1, 2);
  // Constant red pixels test the RGB/BGR conversion and odd-width stride.
  for I := 0 to Source.Info.Width * Source.Info.Height - 1 do
  begin
    Source.Pixels[I * 3 + 1] := AnsiChar(240);
    Source.Pixels[I * 3 + 2] := AnsiChar(20);
    Source.Pixels[I * 3 + 3] := AnsiChar(5);
  end;
  Require(Encoder.Encode(Source, Encoded), 'FCL JPEG encode');
  Require(Decoder.Decode(Encoded, Frame), 'FCL JPEG round trip');
  if not ValidFrame(Frame) or (Frame.Info.Format <> pfBGR24) or
     (Frame.Info.Width <> 101) or (Frame.Info.Height <> 57) or
     (Ord(Frame.Pixels[3]) < 200) or (Ord(Frame.Pixels[1]) > 50) then
    raise ELazDesk.Create('Software JPEG color or geometry');
  Parallel := CreateJpegEncoder(85, 3, jbPascal);
  SetLength(Areas, 6);
  for I := 0 to High(Areas) do
  begin
    Areas[I].X := (I mod 3) * 31;
    Areas[I].Y := (I div 3) * 23;
    Areas[I].W := 31;
    Areas[I].H := 23;
  end;
  Require(EncodeFrameRegions(Encoder, Source, Areas, Patches), 'FCL sequential regions');
  Require(EncodeFrameRegions(Parallel, Source, Areas, ParallelPatches), 'FCL parallel regions');
  for I := 0 to High(Patches) do
  begin
    if Patches[I].Encoded.Data <> ParallelPatches[I].Encoded.Data then
      raise ELazDesk.Create('Software JPEG parallel parity');
    Require(Decoder.Decode(ParallelPatches[I].Encoded, Frame), 'FCL decode region');
    if (Frame.Info.Width <> 31) or (Frame.Info.Height <> 23) then
      raise ELazDesk.Create('FCL region geometry');
  end;
  WriteLn('PASS: FCL JPEG encode/decode and parallel regions without TurboJPEG');
end.

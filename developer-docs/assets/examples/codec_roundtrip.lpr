program codec_roundtrip;

{$mode objfpc}
{$H+}
{$pointermath on}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils,
  Classes,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.processing,
  lazdesk.codec,
  lazdesk.codec.jpeg,
  lazdesk.renderer.ppm;

// Compare codecs on the SAME image. JPEG is explicitly portable FCL.
// An optional argument selects auto or turbojpeg instead of pascal.
procedure RoundTrip(const Frame: TLdFrame; const Encoder: ILdEncoder;
  const Decoder: ILdDecoder; const LabelText: string; Lossless: Boolean);
var
  Encoded: TLdEncoded;
  Decoded, RGB: TLdFrame;
  EncodeMs, DecodeMs, Start: QWord;
  Stream: TFileStream;
begin
  Start := GetTickCount64;
  Require(Encoder.Encode(Frame, Encoded), 'encode ' + LabelText);
  EncodeMs := GetTickCount64 - Start;
  Start := GetTickCount64;
  Require(Decoder.Decode(Encoded, Decoded), 'decode ' + LabelText);
  DecodeMs := GetTickCount64 - Start;
  if (Decoded.Info.Width <> Frame.Info.Width) or
     (Decoded.Info.Height <> Frame.Info.Height) then
    raise ELazDesk.Create('Unexpected decoded dimensions');
  if Lossless then
  begin
    Require(ConvertFrame(Decoded, pfRGB24, RGB), 'compare RGB');
    if RGB.Pixels <> Frame.Pixels then
      raise ELazDesk.Create('Lossless round trip changed the pixels');
  end;

  SavePpm('codec-' + LabelText + '.ppm', Decoded);
  if Encoded.Codec = lcJpeg then
  begin
    // JPEG data is a standard standalone JPEG file. RAW/RLE are not.
    Stream := TFileStream.Create('codec-' + LabelText + '.jpg', fmCreate);
    try
      Stream.WriteBuffer(Encoded.Data[1], Length(Encoded.Data));
    finally
      Stream.Free;
    end;
  end;
  WriteLn(LabelText, ': ', Length(Encoded.Data), ' bytes / ',
    Length(Frame.Pixels), ' raw, encode ', EncodeMs, ' ms, decode ',
    DecodeMs, ' ms');
end;

procedure Run;
var
  Capture: ILdCapture;
  Frame: TLdFrame;
  Jpeg: ILdEncoder;
  Info: ILdJpegEncoderInfo;
  Backend: TLdJpegBackend;
  LabelText: string;
begin
  Backend := jbPascal;
  if ParamCount >= 1 then
    Backend := ParseJpegBackend(ParamStr(1));
  Capture := CreateSyntheticCapture(640, 360);
  try
    Require(Capture.Next(Frame), 'capture');
    SavePpm('codec-original.ppm', Frame);
    RoundTrip(Frame, CreateEncoder(lcRaw), CreateDecoder(lcRaw), 'raw', True);
    RoundTrip(Frame, CreateEncoder(lcRle), CreateDecoder(lcRle), 'rle', True);

    Jpeg := CreateJpegEncoder(80, 1, Backend);
    LabelText := 'jpeg';
    if Supports(Jpeg, ILdJpegEncoderInfo, Info) then
      LabelText := 'jpeg-' + Info.ImplementationName;
    RoundTrip(Frame, Jpeg, CreateJpegDecoder(Backend = jbPascal),
      LabelText, False);
  finally
    Capture.Close;
  end;
end;

begin
  try
    Run;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.Message);
      ExitCode := 1;
    end;
  end;
end.

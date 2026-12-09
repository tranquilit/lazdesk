program encoding;

{$mode objfpc}{$H+}

uses
  lazdesk.core, lazdesk.capture, lazdesk.codec, lazdesk.codec.jpeg,
  lazdesk.renderer.ppm;

var
  Source: ILdCapture;
  Encoder: ILdEncoder;
  Decoder: ILdDecoder;
  F, Decoded: TLdFrame;
  E: TLdEncoded;
begin
  Source := CreateSyntheticCapture(320,180);
  Encoder := CreateJpegEncoder(80);
  Decoder := CreateJpegDecoder;
  Require(Source.Next(F),'Capture');
  Require(Encoder.Encode(F,E),'JPEG');
  Require(Decoder.Decode(E,Decoded),'Decode');
  WriteLn('JPEG bytes: ',Length(E.Data));
  Source.Close;
end.

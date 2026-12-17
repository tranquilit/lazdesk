program test_static_turbojpeg;
{$mode objfpc}{$H+}
{$IFNDEF LAZDESK_TURBOJPEG_STATIC}{$FATAL This test requires static TurboJPEG}{$ENDIF}
{$IFDEF KVM_STANDALONE}{$FATAL This test must not use KVM_STANDALONE}{$ENDIF}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, LazDeskCore, kvm_frame, kvm_turbojpeg, kvm_turbojpeg_decode, kvm_jpeg_guard;

var
  Encoder: TTurboJpegEncoder;
  Decoder: TKvmTurboJpegDecoder;
  Frame: TRgbFrame;
  JPEG,BGR: RawByteString;
  I: Integer;
procedure Require(Ok: Boolean; const MessageText: string);
begin
  if not Ok then raise Exception.Create(MessageText);
end;
begin
  Encoder:=nil; Decoder:=nil;
  try
    Encoder:=TTurboJpegEncoder.Create;
    Decoder:=TKvmTurboJpegDecoder.Create;
    Require(Decoder.Available,'Static decoder unavailable');
    Require(AllocateFrame(Frame,64,48),'Frame allocation failed');
    // Uniform color: test channel order and the actual codec round-trip.
    for I:=0 to 64*48-1 do
    begin
      Frame.RGB[I*3+1]:=AnsiChar(210);
      Frame.RGB[I*3+2]:=AnsiChar(110);
      Frame.RGB[I*3+3]:=AnsiChar(30);
    end;
    Require(Encoder.EncodeRect(Frame,0,0,64,48,90,JPEG),'Static JPEG encode failed');
    Require(JpegMatchesSize(JPEG,64,48),'JPEG dimensions mismatch');
    Require(Decoder.DecodeToBgr(JPEG,64,48,BGR),'Static JPEG decode failed');
    Require(Length(BGR)=64*48*3,'BGR length mismatch');
    Require(Abs(Ord(BGR[1])-30)<=5,'Blue channel mismatch');
    Require(Abs(Ord(BGR[2])-110)<=5,'Green channel mismatch');
    Require(Abs(Ord(BGR[3])-210)<=5,'Red channel mismatch');
    Require(not Decoder.DecodeToBgr(JPEG,63,48,BGR),'Malformed geometry accepted');
    WriteLn('PASS: actual TurboJPEG static encode/decode and malformed geometry');
  finally
    Decoder.Free; Encoder.Free;
  end;
end.

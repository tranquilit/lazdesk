program video_file;

{$mode objfpc}{$H+}

uses
  SysUtils, lazdesk.core, lazdesk.capture, lazdesk.codec, lazdesk.codec.jpeg,
  lazdesk.recording, lazdesk.render, lazdesk.renderer.ppm;

var
  W: ILdRecordingWriter;
  Sink: ILdEncodedSink;
  C: ILdCapture;
  E: ILdEncoder;
  F: TLdFrame;
  Enc: TLdEncoded;
  Name: string;
  I: Integer;
begin
  Name := ParamStr(1);
  if Name = '' then Name := 'synthetic.ldrec';
  if FileExists(Name) then raise ELazDesk.Create('Choose a new video file');
  C := CreateSyntheticCapture(320,180);
  E := CreateJpegEncoder;
  W := CreateRecordingWriter(Name);
  Sink := W as ILdEncodedSink;
  for I := 1 to 5 do
  begin
    Require(C.Next(F),'Capture');
    Require(E.Encode(F,Enc),'JPEG');
    Require(Sink.ConsumeEncoded(Enc),'Write video');
    Sleep(40);
  end;
  Require(W.Finish,'Finalize video');
  Sink := nil;
  W := nil;
  C.Close;
  C := CreateRecordingCapture(OpenRecording(Name));
  Require(C.Next(F),'Read recorded frame');
  WriteLn('Read ',F.Info.Width,'x',F.Info.Height,' from optional video file');
  C.Close;
end.

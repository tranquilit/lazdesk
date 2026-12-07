program record_play;

{$mode objfpc}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.codec,
  lazdesk.pipeline,
  lazdesk.recording,
  lazdesk.renderer.ppm;

// Local recording followed by sequential playback. No GUI or network.
// Argument: [demo.ldrec]. The output file is recreated on each run.
procedure Run;
var
  Capture, Player: ILdCapture;
  Writer: ILdRecordingWriter;
  Sink: ILdEncodedSink;
  Pipeline: TLdPipeline;
  I, Count: Integer;
  Frame: TLdFrame;
  Status: TLdStatus;
  FileName: string;
begin
  FileName := 'demo.ldrec';
  if ParamCount >= 1 then
    FileName := ParamStr(1);

  Capture := CreateSyntheticCapture(320, 200);
  try
    Writer := CreateRecordingWriter(FileName);
    Pipeline := TLdPipeline.Create(Capture);
    try
      Pipeline.SetEncoder(CreateEncoder(lcRle));
      Sink := Writer;
      Pipeline.AddEncodedSink(Sink);
      for I := 1 to 30 do
      begin
        Require(Pipeline.Step, 'record');
        Sleep(40);  // timestamps reflect a real, short capture interval
      end;
      Require(Writer.Finish, 'finish');
    finally
      Pipeline.Free;
      Sink := nil;
      Writer := nil;  // close the file before reopening it
    end;
  finally
    Capture.Close;
  end;

  Player := CreateRecordingCapture(OpenRecording(FileName));
  try
    Count := 0;
    repeat
      Status := Player.Next(Frame);
      if Status = lsClosed then
        Break;  // validated end marker
      Require(Status, 'play');
      Inc(Count);
      if Count = 1 then
        SavePpm('first-frame.ppm', Frame);
    until False;
    if Count <> 30 then
      raise ELazDesk.Create('Unexpected frame count');
    WriteLn('Recorded and replayed ', Count, ' frames: ',
      ExpandFileName(FileName));
  finally
    Player.Close;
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

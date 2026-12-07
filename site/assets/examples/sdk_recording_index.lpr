program sdk_recording_index;

{$mode objfpc}{$H+}{$B-}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils,
  lazdesk.core,
  lazdesk.codec.jpeg,
  lazdesk.recording,
  lazdesk.renderer.ppm;

/// Incrementally index a trusted, unencrypted recording, then reconstruct a
// timestamp. Playback never injects recorded input into the operating system.
procedure Run;
var
  Reader: ILdSessionRecordingReader;
  Index: ILdRecordingIndex;
  Playback: TLdRecordingPlayback;
  Progress: TLdIndexProgress;
  S: TLdStatus;
  PositionMs, LastReport: QWord;
  OutputName: string;
begin
  if ParamCount <> 3 then
  begin
    WriteLn('Usage: sdk_recording_index recording.ldrec time-ms output.ppm');
    Exit;
  end;
  if not TryStrToQWord(ParamStr(2), PositionMs) then
    raise ELazDesk.Create('Invalid timestamp in milliseconds');
  OutputName := ParamStr(3);
  if FileExists(OutputName) or DirectoryExists(OutputName) then
    raise ELazDesk.Create('Choose a new output file');
  Reader := OpenSessionRecording(ParamStr(1));
  if not Supports(Reader, ILdRecordingIndex, Index) then
    raise ELazDesk.Create('Incremental index unavailable');
  S := Index.BeginIndex;
  LastReport := 0;
  try
    while S = lsAgain do
    begin
      S := Index.StepIndex(64, Progress);
      if (S <> lsAgain) or (GetTickCount64 - LastReport >= 250) then
      begin
        LastReport := GetTickCount64;
        WriteLn('Index: ', Progress.BytesRead, '/', Progress.TotalBytes,
          ' bytes; keyframes=', Progress.Keyframes);
      end;
      // A GUI can return to its event loop here and cancel instead of continuing.
    end;
    Require(S, 'Build index');
  finally
    Index.CancelIndex;
  end;
  if PositionMs > Reader.DurationMs then
    raise ELazDesk.Create('Timestamp outside recording duration');
  Playback := TLdRecordingPlayback.Create(Reader);
  try
    Require(Playback.Seek(PositionMs), 'Seek');
    if not ValidFrame(Playback.Frame) then
      raise ELazDesk.Create('No image at requested timestamp');
    SavePpm(OutputName, Playback.Frame);
    WriteLn('Saved ', OutputName, ' at ', Playback.PositionMs, ' ms');
  finally
    Playback.Free;
  end;
end;

begin
  try
    Run;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      ExitCode := 1;
    end;
  end;
end.

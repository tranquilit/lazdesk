# Recording and playback

## Full-frame recording (minimum)

Open `examples/record_play.lpi`. Core only; default RLE and LDREC002. Use a new output file. `CreateRecordingWriter` creates/truncates the requested path; it does not automatically publish a temporary file.

```pascal
Writer := CreateRecordingWriter('demo.ldrec');
Encoder := CreateEncoder(lcRle);
Require(Source.Next(Frame), 'capture');
Require(Encoder.Encode(Frame, Encoded), 'encode');
Require(Writer.ConsumeEncoded(Encoded), 'record');
Require(Writer.Finish, 'finish');
Writer := nil;
```

Repeat capture/encode/consume for more frames. `ConsumeEncoded` uses writer elapsed time in LDREC002. Finish explicitly; an interrupted file is invalid. GUI capture writes `.part` and renames only after successful finalization. Use a new filename; do not open an active file for playback.

## Independent branches

`examples/preview_record.lpi` captures once and previews full resolution while resizing only the recording branch:

```pascal
Pipeline := TLdPipeline.Create(Source);
Pipeline.AddSink(CreateLclRenderer(View));
Writer := CreateRecordingWriter('preview.ldrec');
EncodedSink := Writer;
Branch := TLdEncodeSink.Create(CreateJpegEncoder(80, 1, jbPascal), EncodedSink);
Pipeline.AddSink(TLdProcessSink.Create(CreateResize(320,180), Branch));
```

Call `Pipeline.Step` from a timer; stop it and free the pipeline before finalizing the writer. These are synchronous sinks. See [pipeline reference](../reference/pipeline.md).

## Capture the real desktop

Open `examples/session_capture.lpi`, choose native backend/monitor, JPEG Pascal, FPS 5 or 10, differential video, a new filename, 3-second delay, optional auto-stop and minimize. Preview off avoids recursive mirrors. Start, use your real applications, then restore and Stop/save. Add markers if needed. No native input injection or global input monitoring.

`session_capture_cli.lpi` also supports `desktop.ldrec auto 0 30 5 delta` for real capture and `session.ldrec synthetic-dual 0 10 5 demo-events delta` for explicit fictional events. The GUI records actual pixels, separate native cursor when available, layout and epoch, not global click/key/text tracks.

Programmatic adapter (same owner thread):

```pascal
Writer := CreateSessionRecordingWriter('desktop.ldrec');
Recorder := TLdCaptureRecorder.Create(Source, Encoder, Writer,
  CursorProvider, True, False);
try
  S := Recorder.CaptureFrame(Frame);
  // poll Recorder.SampleCursor separately; lsAgain = no change.
  Require(Recorder.AddMarker('Demo checkpoint'), 'marker');
finally
  Recorder.Free;
  Require(Writer.Finish, 'finish');
end;
```

Caller controls FPS and deadlines; only allow `lsUnsupported` guard explicitly. Terminal capture or write errors stop the instance. Use [capture recorder reference](../reference/recording.capture.md).

## Explicit events

```pascal
Writer := CreateSessionRecordingWriter('events.ldrec', [rtMouse]);
Event := Default(TLdRecordEvent);
Event.Kind := rkInput;
Event.TimeMs := Writer.ElapsedMs;
Event.Input.Kind := ikMove;
Event.Input.X := 32768;
Event.Input.Y := 32768;
Require(Writer.WriteEvent(Event), 'event');
```

`rtMouse`, `rtKeyboard`, `rtText` are opt-in. Mouse events are different from cursor snapshots. `rkTextReceipt` also requires `rtText`. No automatic hook into remote sessions in v0.3.9. Only explicitly authorized application events should be supplied. Avoid sensitive data; pixels and marker text can also expose secrets.

## Read and seek

```pascal
Reader := OpenSessionRecording('desktop.ldrec');
Require(Reader.BuildIndex, 'validate/index');
Player := TLdRecordingPlayback.Create(Reader);
try
  S := Player.Seek(5000);
  if S in [lsOk, lsClosed] then
    if ValidFrame(Player.Frame) then SavePpm('at-5s.ppm', Player.Frame);
finally
  Player.Free;
end;
```

`BuildIndex` validates structure, not decoded pixel integrity; index is in memory. `AdvanceTo(ms)` applies all due events, `Step(out Event)` applies one, `Seek` rebuilds from an independent frame. `lsClosed` at EOF retains the last image. `OnEvent` does not replay all earlier events on seek. Use a separate timeline index before playback:

```pascal
Timeline := TLdRecordingTimeline.Create;
Require(Timeline.Build(Reader), 'timeline'); // rewinds Reader
// Then construct Player; Through(ms) counts events including ties.
```

Open `recording_viewer.lpi` for 12 tracks, 512 time bins, paginated list, speed and seek. It reads non-encrypted LDREC001/002; `encrypted_recording.lpi` is a console example for protected files. See [format](../technical/ldrec.md) and [diagnostics](../technical/troubleshooting.md).

## Encryption

Use `CreateAesGcmProtector(Key)` with a random **raw 32-byte** key, plus a unique 16-byte context (`FileContext`) for the file. The writer requires both when protected. The `encrypted_recording` example handles hex decoding and random context generation; never pass a password or hex string directly as raw key. Keep keys separate from files and retain them for reading. A new file/context is needed; no append or recovery API. Cleartext files have no authentication. MP4/AVI muxers are not present in this version.

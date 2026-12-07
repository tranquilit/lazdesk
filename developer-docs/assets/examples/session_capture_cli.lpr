program session_capture_cli;

{$mode objfpc}
{$H+}
{$B-}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.cursor,
  lazdesk.desktop,
  lazdesk.input,
  lazdesk.codec,
  lazdesk.codec.jpeg,
  lazdesk.platform.native,
  lazdesk.recording,
  lazdesk.serialization,
  lazdesk.processing,
  lazdesk.delta;

// Captures only the selected source. Native cursor is a separate track when
// available; no global mouse/keyboard hook and no input injection.
// Arguments: [file] [backend] [monitor] [seconds] [fps] [demo-events] [delta] [allow-unverified-session]
function DemoCursor(Seq: QWord): TLdCursor;
var
  X, Y, P: Integer;
begin
  Result := Default(TLdCursor);
  Result.PositionKnown := True;
  Result.VisibilityKnown := True;
  Result.Visible := True;
  Result.X := 3000 + (Seq * 900) mod 59000;
  Result.Y := 20000 + (Seq * 450) mod 38000;
  Result.Width := 16;
  Result.Height := 16;
  Result.ShapeRevision := 1;
  SetLength(Result.PremultipliedBGRA, 16 * 16 * 4);
  FillChar(Result.PremultipliedBGRA[1], 16 * 16 * 4, 0);
  for Y := 0 to 15 do
    for X := 0 to Y div 2 do
    begin
      P := 1 + (Y * 16 + X) * 4;
      if (X > 0) and (X < Y div 2) and (Y < 15) then
      begin
        Result.PremultipliedBGRA[P] := #255;
        Result.PremultipliedBGRA[P + 1] := #255;
        Result.PremultipliedBGRA[P + 2] := #255;
      end;
      Result.PremultipliedBGRA[P + 3] := #255;
    end;
end;

procedure Run;
var
  Options: TLdCaptureOptions;
  Capture: ILdCapture;
  Context: ILdDesktopContext;
  Guard: ILdDesktopGuard;
  Revision: ILdDesktopRevision;
  LayoutProvider: ILdCaptureLayout;
  CursorProvider: ILdCursorProvider;
  Writer: ILdSessionRecordingWriter;
  Encoder: ILdEncoder;
  Tracks: TLdRecordTracks;
  Frame, Previous: TLdFrame;
  Detector: ILdDamageDetector;
  Event: TLdRecordEvent;
  Layout: TLdDisplayLayout;
  LayoutData, LastLayout: RawByteString;
  Cursor: TLdCursor;
  CursorData, LastCursor: RawByteString;
  FileName, PartialName: string;
  Seconds, FPS, Count, Saved, I: Integer;
  Start, Deadline, NextAt, NextCursorAt, Stamp, LastRevision, CurrentRevision, Epoch: QWord;
  Synthetic, DemoEvents, Differential, AllowUnverified, NeedFull: Boolean;
  LastFullAt: QWord;
  Status: TLdStatus;

  procedure SampleCursor(AtMs: QWord);
  var
    CursorStatus: TLdStatus;
    CursorEvent: TLdRecordEvent;
  begin
    Cursor := Default(TLdCursor);
    CursorStatus := lsUnsupported;
    if Synthetic then
    begin
      Cursor := DemoCursor(Count);
      CursorStatus := lsOk;
    end
    else if CursorProvider <> nil then
      CursorStatus := CursorProvider.ReadCursor(Cursor);
    if CursorStatus = lsAgain then
      Exit;
    if CursorStatus = lsUnsupported then
      Cursor := Default(TLdCursor)
    else
      Require(CursorStatus, 'cursor capture');
    CursorData := PackCursor(Cursor);
    if CursorData = '' then
      raise ELazDesk.Create('Invalid cursor snapshot');
    if CursorData <> LastCursor then
    begin
      CursorEvent := Default(TLdRecordEvent);
      CursorEvent.Kind := rkCursor;
      CursorEvent.TimeMs := AtMs;
      CursorEvent.Cursor := Cursor;
      Require(Writer.WriteEvent(CursorEvent), 'write cursor');
      LastCursor := CursorData;
    end;
  end;

begin
  if ParamStr(1) = '--help' then
  begin
    WriteLn('session_capture_cli [file] [backend] [monitor] [seconds] [fps] [demo-events] [delta] [allow-unverified-session]');
    Exit;
  end;
  FileName := 'session.ldrec';
  if ParamCount >= 1 then
    FileName := ParamStr(1);
  PartialName := FileName + '.part';
  if FileExists(FileName) or FileExists(PartialName) then
    raise ELazDesk.Create('Output or partial file exists; choose a different file');
  Options := DefaultCaptureOptions;
  Options.Backend := 'synthetic-dual';
  Options.SeparateCursor := True;
  if ParamCount >= 2 then
    Options.Backend := ParamStr(2);
  if ParamCount >= 3 then
    Options.Monitor := StrToInt(ParamStr(3));
  Seconds := 10;
  if ParamCount >= 4 then
    Seconds := StrToInt(ParamStr(4));
  FPS := 5;
  if ParamCount >= 5 then
    FPS := StrToInt(ParamStr(5));
  if (Seconds < 1) or (Seconds > 3600) or (FPS < 1) or (FPS > 60) then
    raise ELazDesk.Create('Seconds must be 1..3600 and FPS 1..60');
  Options.FPS := FPS;
  Synthetic := SameText(Options.Backend, 'synthetic') or SameText(Options.Backend, 'synthetic-dual');
  DemoEvents := False;
  Differential := False;
  AllowUnverified := False;
  for I := 6 to ParamCount do
    if ParamStr(I) = 'demo-events' then
      DemoEvents := True
    else if ParamStr(I) = 'delta' then
      Differential := True
    else if ParamStr(I) = 'allow-unverified-session' then
      AllowUnverified := True
    else
      raise ELazDesk.Create('Unknown capture option: ' + ParamStr(I));
  if DemoEvents and not Synthetic then
    raise ELazDesk.Create('demo-events is available only with a synthetic source');
  if AllowUnverified then
    WriteLn('WARNING: explicitly allowing unavailable desktop verification');
  Tracks := [];
  if DemoEvents then
    Tracks := [rtMouse, rtKeyboard, rtText];
  Capture := CreateCapture(Options);
  try
    Supports(Capture, ILdDesktopGuard, Guard);
    Supports(Capture, ILdDesktopRevision, Revision);
    Supports(Capture, ILdCaptureLayout, LayoutProvider);
    if not DesktopAccessAllowed(Guard, AllowUnverified) then
      raise ELazDesk.Create('Cannot verify native capture session');
    if Supports(Capture, ILdDesktopContext, Context) then
      CursorProvider := CreateNativeCursor(Context);
    Encoder := CreateJpegEncoder(75, 1, jbPascal);
    Writer := CreateSessionRecordingWriter(PartialName, Tracks);
    Count := 0;
    Saved := 0;
    LastFullAt := 0;
    Previous := Default(TLdFrame);
    if Differential then
      Detector := CreateDamageDetector(128);
    Epoch := 0;
    LastRevision := 0;
    Start := GetTickCount64;
    Deadline := Start + QWord(Seconds) * 1000;
    NextAt := Start;
    NextCursorAt := Start;
    WriteLn('Recording ', Capture.Backend, ' -> ', ExpandFileName(PartialName));
    repeat
      // Sample an independently available native cursor even if DXGI returns
      // no new pixels. Stay on the context owner thread and do not publish
      // coordinates for a new revision before its full image/layout.
      if not Synthetic and ValidFrame(Previous) and
         (GetTickCount64 >= NextCursorAt) then
      begin
        if not DesktopAccessAllowed(Guard, AllowUnverified) then
          raise ELazDesk.Create('Desktop access revoked');
        NextCursorAt := GetTickCount64 + 33;
        if (Revision = nil) or (Revision.Revision = LastRevision) then
          SampleCursor(Writer.ElapsedMs);
      end;
      if GetTickCount64 < NextAt then
      begin
        Sleep(5);
        Continue;
      end;
      if not DesktopAccessAllowed(Guard, AllowUnverified) then
        raise ELazDesk.Create('Desktop access revoked');
      Status := Capture.Next(Frame);
      if Status = lsAgain then
      begin
        Sleep(10);
        Continue;
      end;
      Require(Status, 'capture');
      if not DesktopAccessAllowed(Guard, AllowUnverified) then
        raise ELazDesk.Create('Desktop access revoked');
      Stamp := Writer.ElapsedMs;
      Status := lsUnsupported;
      if LayoutProvider <> nil then
        Status := LayoutProvider.DescribeLayout(Frame.Info, Layout);
      if Status = lsUnsupported then
        Layout := SurfaceLayout(Frame.Info.Width, Frame.Info.Height)
      else
        Require(Status, 'layout');
      LayoutData := PackDisplayLayout(Layout);
      CurrentRevision := 0;
      if Revision <> nil then
        CurrentRevision := Revision.Revision;
      NeedFull := (not ValidFrame(Previous)) or (Stamp - LastFullAt >= 2000) or not Differential;
      if (LayoutData <> LastLayout) or (CurrentRevision <> LastRevision) then
      begin
        Inc(Epoch);
        Event := Default(TLdRecordEvent);
        Event.Kind := rkEpoch;
        Event.TimeMs := Stamp;
        Event.Epoch := Epoch;
        Require(Writer.WriteEvent(Event), 'epoch');
        Event := Default(TLdRecordEvent);
        Event.Kind := rkLayout;
        Event.TimeMs := Stamp;
        Event.Layout := Layout;
        Require(Writer.WriteEvent(Event), 'layout');
        LastLayout := LayoutData;
        LastRevision := CurrentRevision;
        LastCursor := '';
        NeedFull := True;
      end;
      Event := Default(TLdRecordEvent);
      Event.TimeMs := Stamp;
      if not NeedFull then
      begin
        Event.Kind := rkDelta;
        Status := EncodeDelta(Frame, Previous, Detector, Encoder, LDMaxPayload - 8, Event.Delta);
        case Status of
          lsOk:
            begin
              Require(Writer.WriteEvent(Event), 'write delta');
              Previous := Frame;
              Inc(Saved);
            end;
          lsAgain: ;  // preserve last actually written reference
          lsFull, lsInvalid: NeedFull := True;
        else
          Require(Status, 'encode delta');
        end;
      end;
      if NeedFull then
      begin
        Event := Default(TLdRecordEvent);
        Event.Kind := rkFrame;
        Event.TimeMs := Stamp;
        Require(Encoder.Encode(Frame, Event.Encoded), 'encode');
        Require(Writer.WriteEvent(Event), 'write frame');
        Previous := Frame;
        LastFullAt := Stamp;
        Inc(Saved);
      end;
      Inc(Count);
      if Synthetic then
        SampleCursor(Stamp)
      else
      begin
        // The frame establishes a valid geometry for this cursor snapshot.
        SampleCursor(Writer.ElapsedMs);
        NextCursorAt := GetTickCount64 + 33;
      end;
      if DemoEvents and (Count mod FPS = 0) then
      begin
        Event := Default(TLdRecordEvent);
        Event.Kind := rkInput;
        Event.TimeMs := Stamp;
        Event.Input.Kind := ikButton;
        Event.Input.Code := 1;
        Event.Input.X := Cursor.X;
        Event.Input.Y := Cursor.Y;
        Event.Input.Down := True;
        Require(Writer.WriteEvent(Event), 'simulated click down');
        Event.Input.Down := False;
        Require(Writer.WriteEvent(Event), 'simulated click up');
        Event.Input := Default(TLdInputEvent);
        Event.Input.Kind := ikKey;
        Event.Input.Code := $41;
        Event.Input.Down := True;
        Require(Writer.WriteEvent(Event), 'simulated key down');
        Event.Input.Down := False;
        Require(Writer.WriteEvent(Event), 'simulated key up');
        Event.Input := Default(TLdInputEvent);
        Event.Input.Kind := ikText;
        Event.Input.Code := $40;
        Require(Writer.WriteEvent(Event), 'simulated Unicode');
        Event := Default(TLdRecordEvent);
        Event.Kind := rkTextReceipt;
        Event.TimeMs := Stamp;
        Event.Receipt.RequestId := Count;
        Event.Receipt.Requested := 1;
        Event.Receipt.Injected := 1;
        Event.Receipt.Status := lsOk;
        Require(Writer.WriteEvent(Event), 'simulated receipt');
        Event := Default(TLdRecordEvent);
        Event.Kind := rkMarker;
        Event.TimeMs := Stamp;
        Event.Marker := 'Synthetic events, no native injection';
        Require(Writer.WriteEvent(Event), 'marker');
      end;
      NextAt := Start + (QWord(Count) * 1000) div FPS;
      if NextAt < GetTickCount64 then
        NextAt := GetTickCount64 + 1000 div FPS;
    until GetTickCount64 >= Deadline;
    if Count = 0 then
      raise ELazDesk.Create('No captured frame');
    Require(Writer.Finish, 'finish');
    Writer := nil;
    if FileExists(FileName) or not RenameFile(PartialName, FileName) then
      raise ELazDesk.Create('Cannot publish recording; retained ' + PartialName);
    WriteLn(Saved, ' video updates from ', Count, ' captures. Open with recording_viewer.lpi.');
  finally
    CursorProvider := nil;
    LayoutProvider := nil;
    Guard := nil;
    Revision := nil;
    Context := nil;
    Capture.Close;
  end;
end;

begin
  try
    Run;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.Message, ' (any .part file is retained; not a published recording)');
      ExitCode := 1;
    end;
  end;
end.

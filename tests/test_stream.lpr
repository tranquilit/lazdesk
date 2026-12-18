program test_stream;

{$mode objfpc}{$H+}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.options, lazdesk.capture, lazdesk.render,
  lazdesk.input, lazdesk.desktop, lazdesk.cursor, lazdesk.transport,
  lazdesk.transport.memory, lazdesk.sharing, lazdesk.viewer;

type
  TSource = class(TInterfacedObject, ILdCapture, ILdDesktopGuard, ILdCursorProvider,
    ILdCaptureDamage, ILdInputInjector)
    Access: TLdStatus;
    Checks, Captures, Releases: Integer;
    Position: Word;
    Hint: Boolean;
    Image: TLdFrame;
    function DescribeDamage(const Info: TLdFrameInfo; out D: TLdFrameDamage): TLdStatus;
    function CheckAccess: TLdStatus;
    function Next(out Frame: TLdFrame): TLdStatus;
    function Backend: string;
    function Capabilities: TLdCapabilities;
    function ReadCursor(out Cursor: TLdCursor): TLdStatus;
    function Inject(const E: TLdInputEvent): TLdStatus;
    procedure ReleaseAll;
    procedure Close;
  end;

function TSource.CheckAccess: TLdStatus;
begin
  Inc(Checks);
  Result := Access;
end;

function TSource.Next(out Frame: TLdFrame): TLdStatus;
begin
  Inc(Captures);
  Frame := Image;
  Frame.Info.Sequence := Captures;
  Result := lsOk;
end;

function TSource.DescribeDamage(const Info: TLdFrameInfo; out D: TLdFrameDamage): TLdStatus;
begin
  D := Default(TLdFrameDamage);
  if not Hint or (Info.Sequence < 2) then Exit(lsUnsupported);
  D.BaseSequence := Info.Sequence-1;
  D.Kind := dkRegions;
  SetLength(D.Areas,1);
  D.Areas[0].W := 1;
  D.Areas[0].H := 1;
  Result := lsOk;
end;

function TSource.Backend: string;
begin
  Result := 'sim';
end;

function TSource.Capabilities: TLdCapabilities;
begin
  Result := [];
end;

function TSource.ReadCursor(out Cursor: TLdCursor): TLdStatus;
begin
  Cursor := Default(TLdCursor);
  Cursor.PositionKnown := True;
  Cursor.VisibilityKnown := True;
  Cursor.Visible := True;
  Cursor.X := Position;
  Cursor.Width := 1;
  Cursor.Height := 1;
  Cursor.ShapeRevision := 1;
  Cursor.PremultipliedBGRA := #0#0#0#255;
  Result := lsOk;
end;

function TSource.Inject(const E: TLdInputEvent): TLdStatus;
begin
  Result := Access;
end;

procedure TSource.ReleaseAll;
begin
  Inc(Releases);
end;

procedure TSource.Close;
begin
end;

procedure Check(OK: Boolean; const Reason: string);
begin
  if not OK then raise Exception.Create(Reason);
end;

const
  Token = 'stream-test-only-credential-0123456789-abcdefgh';
var
  Source: TSource;
  Ref: ILdCapture;
  Sharing: TLdSharing;
  Viewer: TLdViewer;
  Latest: TLdLatestFrame;
  A, B: ILdTransport;
  O: TLdOptions;
  F: TLdFrame;
  ID, Epoch, Deadline, Seq: QWord;
  I, Before: Integer;

procedure Pump;
var
  Count: Integer;
begin
  Count := Source.Checks;
  Require(Sharing.Step,'sharing');
  Check(Source.Checks = Count+1,'Expected one guard poll');
  Require(Viewer.Step,'viewer');
  Sleep(2);
end;

procedure WaitFrame;
begin
  Deadline := GetTickCount64 + 5000;
  repeat
    Pump;
    if (Viewer.DisplayedSequence > Seq) and Viewer.RemoteCursor.Visible then
    begin
      Seq := Viewer.DisplayedSequence;
      Exit;
    end;
  until GetTickCount64 >= Deadline;
  raise Exception.Create('Timed out waiting for image and cursor');
end;

begin
  Source := TSource.Create;
  Ref := Source;
  Source.Access := lsOk;
  Source.Image := NewFrame(1280, 720, pfRGB24, 1, 0);
  for I := 1 to Length(Source.Image.Pixels) do
    Source.Image.Pixels[I] := AnsiChar((I div 17) mod 256);
  O := DefaultOptions;
  O.AllowControl := True;
  O.SeparateCursor := True;
  O.Adaptive := True;
  O.TileSize := 64;
  O.MaxWidth := 640;
  O.MaxHeight := 360;
  O.FPS := 30;
  Latest := TLdLatestFrame.Create;
  Sharing := TLdSharing.Create(Ref,O,Source);
  Viewer := TLdViewer.Create(Latest);
  try
    Sharing.AuditDirectory := ParamStr(1);
    Sharing.Start;
    CreateMemoryPair(A,B);
    ID := Sharing.AddPeer(A,Token,'stream test');
    Viewer.Connect(B,Token);
    Seq := 0;
    WaitFrame;
    Check(Viewer.StreamInfo.Available and Viewer.StreamInfo.Adaptive and
      Viewer.StreamInfo.SeparateCursor and (Viewer.StreamInfo.TileSize = 64) and
      (Viewer.StreamInfo.JpegThreads = 3), 'Missing stream settings');
    Source.Position := 65535;
    Deadline := GetTickCount64+2000;
    repeat Pump until (Viewer.RemoteCursor.X = 65535) or (GetTickCount64 >= Deadline);
    Check((Viewer.RemoteCursor.X = 65535) and (Seq = Viewer.DisplayedSequence),
      'Cursor movement generated video or was lost');
    Source.Hint := True;
    Source.Image.Pixels[1] := #255;
    WaitFrame;
    Check((Sharing.Metrics.DeltaBytesSaved > 0) and (Viewer.Metrics.DeltaFrames = 1),
      'Small change did not use a smaller delta');
    Check(Sharing.Metrics.DamageHints > 0, 'Lost projected damage hint');
    Source.Hint := False;
    Require(Viewer.RequestControl,'request control');
    Pump;
    Sharing.GrantControl(ID, True);
    Pump;
    Check(Viewer.ControlEnabled, 'Expected one controller');
    Before := Source.Captures;
    Epoch := Viewer.Epoch;
    Source.Access := lsSuspended;
    for I := 1 to 5 do Pump;
    Check((Viewer.State = vsConnected) and (Viewer.StreamState = lvsSuspended) and
      (Sharing.Status = lssSuspended) and (Sharing.ClientCount = 1) and
      (Viewer.Epoch > Epoch) and (Source.Captures = Before) and
      not Latest.Snapshot(F) and not Viewer.ControlEnabled and
      not Viewer.RemoteCursor.Visible,'Suspension leaked state or closed the channel');
    Source.Access := lsOk;
    WaitFrame;
    Check((Sharing.Metrics.Resumptions = 1) and (Viewer.StreamState = lvsLive) and
      (Viewer.Metrics.FullFrames = 2) and (Source.Releases > 0) and
      not Viewer.ControlEnabled, 'Unsafe resume');
    // A flat image changes everywhere, then 25 scattered pixels create
    // many JPEG headers. The full JPEG beats this legal sparse delta.
    Source.Image.Pixels := StringOfChar(#0,Length(Source.Image.Pixels));
    WaitFrame;
    for I := 0 to 24 do
      Source.Image.Pixels[1 + 128*(I div 10)*Source.Image.Info.Stride + (I mod 10)*128*3] := #255;
    WaitFrame;
    Check((Sharing.Metrics.DeltaRejected > 0) and (Viewer.Metrics.FullFrames = 4),
      'An oversized differential update was sent');
    Check((Sharing.TileMetrics.EncodedTiles >= 25) and
      (Sharing.TileMetrics.DenseFallbacks > 0) and (Sharing.TileMetrics.SkippedByDamage > 0),
      'Unexpected tile activity');
    // Keep an ACK in the transport beyond the next rate adjustment.
    Sleep(1100);
    Pump;
    Check((Sharing.EffectiveFPS < O.FPS) and
      (Sharing.EffectiveFPS = Viewer.StreamInfo.EffectiveFPS) and
      (Viewer.StreamInfo.Quality = O.Quality), 'Missing adaptive rate reduction');
    Sharing.Pause;
    Pump;
    Source.Access := lsSuspended;
    Pump;
    Source.Access := lsOk;
    Pump;
    Check((Sharing.Status = lssPaused) and (Viewer.StreamState = lvsPaused),
      'Suspension bypassed local pause');
    Sharing.Resume;
    O.Adaptive := False;
    Sharing.Options := O;
    Check(Sharing.EffectiveFPS = O.FPS, 'FPS ceiling was not restored');
    Pump;
    Check(not Viewer.StreamInfo.Adaptive, 'Settings not updated');
    Source.Access := lsSuspended;
    Pump;
    Sleep(100);
    Pump;
    Check(not Latest.Snapshot(F) and not Viewer.DecodePending, 'Stale decode published');
    Source.Access := lsDenied;
    Check((Sharing.Step = lsDenied) and (Sharing.Status = lssRevoked),
      'Definitive revocation must terminate the session');
    WriteLn('PASS: guard, suspend, resume, controller, cursor, delta, cancellation, pause');
  finally
    Viewer.Free;
    Sharing.Free;
  end;
end.

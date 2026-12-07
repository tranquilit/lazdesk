program test_sdk;
{$mode objfpc}{$H+}{$B-}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.capture, lazdesk.capture.feed,
  lazdesk.capture.selection, lazdesk.processing, lazdesk.pipeline,
  lazdesk.sharing, lazdesk.settings, lazdesk.viewer, lazdesk.security,
  lazdesk.surface, lazdesk.tiles, lazdesk.codec, lazdesk.transport, lazdesk.transport.memory, lazdesk.transport.buffered, lazdesk.session;

procedure Check(Value: Boolean; const Msg: string);
begin
  if not Value then
    raise ELazDesk.Create(Msg);
end;

procedure TestTransform;
var
  F, C, R, Expected, Actual: TLdFrame;
  Area: TLdRect;
  A, B: TLdPixelFormat;
  I: Integer;
begin
  Area.X := 2;
  Area.Y := 1;
  Area.W := 7;
  Area.H := 5;
  for A := Low(TLdPixelFormat) to High(TLdPixelFormat) do
  begin
    F := NewFrame(11, 9, A, 3, 5);
    for I := 1 to Length(F.Pixels) do
      F.Pixels[I] := AnsiChar(I mod 251);
    Require(CropFrame(F, Area, C), 'Crop');
    Require(CreateResize(4, 3).Process(C, R), 'Resize');
    for B := Low(TLdPixelFormat) to High(TLdPixelFormat) do
    begin
      Require(ConvertFrame(R, B, Expected), 'Convert');
      Require(TransformFrame(F, Area, 4, 3, B, Actual), 'Transform');
      Check((Actual.Pixels = Expected.Pixels) and
        (Actual.Info.Sequence = F.Info.Sequence), 'Fused transform equivalence');
    end;
  end;
end;

procedure TestSurface;
var
  F, Expected, Actual: TLdFrame;
  S, Region: ILdSurface;
  Lease: ILdSurfaceRead;
  A: TLdRect;
  Budget: ILdQueueBudget;
  N: Integer;
  P: PByte;
begin
  F := NewFrame(8, 6, pfRGB24, 1, 1);
  for N := 1 to Length(F.Pixels) do
    F.Pixels[N] := AnsiChar(N mod 251);
  Budget := CreateQueueBudget(Length(F.Pixels));
  Require(CreateSurface(F, S, Budget), 'Surface');
  A.X := 2;
  A.Y := 1;
  A.W := 4;
  A.H := 3;
  Require(S.Region(A, Region), 'Region view');
  Require(Region.MapRead(Lease), 'Read lease');
  Check(Lease.Info.Stride = F.Info.Stride, 'Inherited stride');
  Require(CropFrame(F, A, Expected), 'Expected crop');
  Require(Region.ToFrame(Actual), 'Packed region');
  Check(Expected.Pixels = Actual.Pixels, 'Region equivalence');
  S := nil;
  Region := nil;
  Check(Budget.Stats.Used = QWord(Length(F.Pixels)), 'Lease keeps storage charged');
  P := Lease.Data;
  Check(P^ = Ord(Expected.Pixels[1]), 'Read after owner release');
  Lease := nil;
  Check(Budget.Stats.Used = 0, 'Lease releases budget');
end;

procedure TestDamage;
var
  A, B: TLdFrame;
  H: TLdFrameDamage;
  Cache: TLdTileCache;
  E: ILdEncoder;
  Snapshot: TLdTileSnapshot;
  Feed: ILdCaptureFeed;
  Source, Reader: ILdCapture;
  S, R: TLdCaptureSample;
begin
  E := CreateEncoder(lcRaw);
  Cache := TLdTileCache.Create(64);
  Source := CreateSyntheticCapture(128, 64);
  Feed := CreateCaptureFeed(Source);
  try
    A := NewFrame(128, 64, pfRGB24, 1, 1);
    Require(Cache.Update(A, E, Snapshot), 'Baseline');
    B := A;
    UniqueString(B.Pixels);
    B.Info.Sequence := 2;
    B.Pixels[1] := #123;
    H := Default(TLdFrameDamage);
    H.Kind := dkRegions;
    H.BaseSequence := 1;
    SetLength(H.Areas, 1);
    H.Areas[0].W := 1;
    H.Areas[0].H := 1;
    Require(Cache.Update(B, E, H, Snapshot), 'Exact hint');
    Check((Snapshot.Tiles[0].Version = 2) and (Snapshot.Tiles[1].Version = 0), 'Only dirty tile');
    A := B;
    UniqueString(A.Pixels);
    A.Info.Sequence := 3;
    A.Pixels[64 * 3 + 1] := #124;
    Require(Cache.Update(A, E, H, Snapshot), 'Stale hint');
    Check(Snapshot.Tiles[1].Version = 3, 'Stale hint falls back to compare');
    S := Default(TLdCaptureSample);
    S.Frame := B;
    S.Layout := SurfaceLayout(128, 64);
    S.Damage := Default(TLdFrameDamage);
    Require((Feed as ILdSampleSink).ConsumeSample(S), 'Feed baseline');
    Reader := Feed.NewReader;
    Require(AcquireSample(Reader, R), 'First read');
    S.Frame := A;
    H.BaseSequence := 2;
    S.Damage := H;
    Require((Feed as ILdSampleSink).ConsumeSample(S), 'Second sample');
    S.Frame.Info.Sequence := 4;
    S.Damage := Default(TLdFrameDamage);
    Require((Feed as ILdSampleSink).ConsumeSample(S), 'Third sample');
    Require(AcquireSample(Reader, R), 'Skipped read');
    Check(R.Damage.Kind = dkUnknown, 'Skipped predecessor cannot use native hint');
  finally
    Cache.Free;
    Source.Close;
  end;
end;

procedure TestDemand;
var
  Source, A, B: ILdCapture;
  Control: ILdPreviewControl;
  Share: TLdSharing;
  Options: TLdShareOptions;
  Sample: TLdCaptureSample;
  Metrics: ILdCaptureFeedMetrics;
  Before: QWord;
  Deadline: QWord;
begin
  Source := CreateSyntheticCapture(64, 48);
  Share := TLdSharing.Create(Source, 60);
  try
    Check(Share.Step = lsAgain, 'Idle');
    Check(Share.Acquisitions = 0, 'No idle acquisition');
    Share.RequestCapture;
    Require(Share.Step, 'One-shot');
    Check(Share.Acquisitions = 1, 'One-shot count');
    Options := Default(TLdShareOptions);
    Options.MaxWidth := 32;
    Options.MaxHeight := 24;
    A := CreateSelectedCapture(Share.Feed, Options);
    B := CreateSelectedCapture(Share.Feed, Options);
    Require(AcquireSample(A, Sample), 'First transformation');
    Require(AcquireSample(B, Sample), 'Second transformation');
    Metrics := Share.Feed as ILdCaptureFeedMetrics;
    Check(Metrics.Stats.TransformHits = 1, 'Shared derived frame');
    A := Share.NewPreview(10);
    Control := A as ILdPreviewControl;
    Deadline := GetTickCount64 + 1000;
    repeat
      Share.Step;
      if Share.Acquisitions > 1 then
        Break;
      Sleep(2);
    until GetTickCount64 >= Deadline;
    Check(Share.Acquisitions > 1, 'Preview triggers acquisition');
    Control.SetEnabled(False);
    Before := Share.Acquisitions;
    Deadline := GetTickCount64 + 150;
    repeat
      Share.Step;
      Sleep(2);
    until GetTickCount64 >= Deadline;
    Check(Share.Acquisitions = Before, 'Disabled preview stops acquisition');
  finally
    Share.Free;
    Source.Close;
  end;
end;

procedure TestQueueBudget;
var
  Budget: ILdQueueBudget;
  A, B: ILdMailbox;
  D: RawByteString;
begin
  Budget := CreateQueueBudget(10);
  A := CreateMailbox(4, 10, Budget);
  B := CreateMailbox(4, 10, Budget);
  Require(A.Push('123456'), 'Budget reserve');
  Check(B.Push('12345') = lsFull, 'Aggregate budget');
  Require(A.Pop(D), 'Budget release on pop');
  Require(B.Push('12345'), 'Budget reserve after release');
  B.Close;
  Check((Budget.Stats.Used = 0) and (Budget.Stats.Peak = 6), 'Budget accounting');
end;

procedure TestBufferedConnection;
var
  A, B, T: ILdTransport;
  C: ILdConnection;
  D: RawByteString;
  Deadline: QWord;
begin
  CreateMemoryPair(A, B, 32);
  C := BufferConnection(OwnTransport(A));
  T := C.Transport;
  Require(T.Send('message'), 'Buffer send');
  Deadline := GetTickCount64 + 2000;
  repeat
    if B.Receive(D) = lsOk then
      Break;
    Sleep(2);
  until GetTickCount64 >= Deadline;
  Check(D = 'message', 'Worker delivered ordered send');
  Require(B.Send('reply'), 'Buffer reply');
  Deadline := GetTickCount64 + 2000;
  repeat
    if T.Receive(D) = lsOk then
      Break;
    Sleep(2);
  until GetTickCount64 >= Deadline;
  Check(D = 'reply', 'Worker received reply');
  C.Close;
  T := nil;
  C := nil;
  Check(not A.Connected, 'Worker closed underlying endpoint');
end;

procedure TestConnection;
const
  Token = '01234567890123456789012345678901';
var
  Share: TLdSharing;
  Viewer: TLdViewer;
  Options: TLdSharingOptions;
  VO: TLdViewerOptions;
  A, B: ILdTransport;
  Sink: ILdFrameSink;
  Latest: TLdLatestFrame;
  ID, Deadline: QWord;
  Frame: TLdFrame;
  Info: TLdPeerInfo;
  S: TLdStatus;
begin
  Options := DefaultSharingOptions;
  Options.Capture.Backend := 'synthetic';
  Options.Codec := lcRaw;
  Options.Stream.Quality := 0;
  Options.AsyncEncoding := False;
  Options.Stream.EnableTileCache := False;
  Share := TLdSharing.Create(Options);
  Viewer := nil;
  try
    Require(Share.Step, 'Initial acquisition');
    Share.StartSharing(CreateTokenAuthenticator(Token, [lpView]),
      CreateFixedAuthorization([lpView]));
    CreateMemoryPair(A, B, 32);
    Require(Share.TryAddConnection(OwnTransport(A), ID), 'Attach owned connection');
    Latest := TLdLatestFrame.Create;
    Sink := Latest;
    VO := DefaultViewerOptions;
    VO.Codec := lcRaw;
    VO.AsyncDecoding := False;
    VO.PresentMaxFPS := 30;
    Viewer := TLdViewer.Create(Sink, VO);
    Viewer.Connect(OwnTransport(B), Token);
    Deadline := GetTickCount64 + 5000;
    repeat
      S := Share.Step;
      Check(S in [lsOk, lsAgain, lsFull], 'Share step');
      Require(Viewer.Step, 'Viewer step');
      if Latest.Snapshot(Frame) then
        Break;
      Sleep(2);
    until GetTickCount64 >= Deadline;
    Check(ValidFrame(Frame), 'Viewer received frame');
    Check(Share.Server.GetPeerInfo(ID, Info) and (Info.State = ssActive), 'Active peer');
    Require(Share.RemovePeer(ID), 'Remove owned connection');
    Check(not A.Connected, 'Owned transport closed');
  finally
    Viewer.Free;
    Share.Free;
  end;
end;

begin
  try
    TestTransform;
    TestSurface;
    TestDamage;
    TestDemand;
    TestQueueBudget;
    TestBufferedConnection;
    TestConnection;
    WriteLn('PASS: SDK demand, transform equivalence, cache and connection ownership');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      ExitCode := 1;
    end;
  end;
end.

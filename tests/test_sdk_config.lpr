program test_sdk_config;
{$mode objfpc}{$H+}{$B-}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.capture, lazdesk.capture.feed,
  lazdesk.capture.selection, lazdesk.sharing, lazdesk.settings, lazdesk.codec,
  lazdesk.security, lazdesk.desktop, lazdesk.session, lazdesk.transport, lazdesk.transport.memory;

procedure Check(Value: Boolean; const Msg: string);
begin
  if not Value then
    raise ELazDesk.Create(Msg);
end;

procedure TestPreparedSelection;
var
  Source, Selected: ILdCapture;
  Feed: ILdCaptureFeed;
  Preparation: ILdSelectionPreparation;
  First, Second: ILdPreparedSelection;
  A, B: TLdShareOptions;
  Sample: TLdCaptureSample;
begin
  Source := CreateSyntheticCapture(64, 48);
  Feed := CreateCaptureFeed(Source);
  try
    Require(Feed.Pump, 'Initial sample');
    Selected := CreateSelectedCapture(Feed, Default(TLdShareOptions));
    Preparation := Selected as ILdSelectionPreparation;
    A := Default(TLdShareOptions);
    A.Kind := skRegion;
    A.Region.W := 32;
    A.Region.H := 24;
    B := A;
    B.MaxWidth := 16;
    Require(Preparation.PrepareOptions(A, First), 'Prepare first');
    Require(Preparation.PrepareOptions(B, Second), 'Prepare second');
    Require(Second.Commit, 'Commit second');
    Check(First.Commit = lsAgain, 'Stale prepared selection');
    Check(First.Commit = lsClosed, 'Single-use selection');
    Require(AcquireSample(Selected, Sample), 'Read selected frame');
    Check((Sample.Frame.Info.Width = 16) and (Sample.Frame.Info.Height = 12), 'Committed geometry');
    A.Region.X := 64;
    Check(Preparation.PrepareOptions(A, First) = lsInvalid, 'Outside source');
    Check(First = nil, 'No token for invalid geometry');
  finally
    Feed.Close;
    Source.Close;
  end;
end;

procedure TestLive;
const
  Token = '01234567890123456789012345678901';
var
  Source: ILdCapture;
  Sharing: TLdSharing;
  Options: TLdSharingOptions;
  Live, Before: TLdLiveSharingOptions;
  Epochs, ID1, ID2: QWord;
  A, B, C, D: ILdTransport;
  Info: TLdPeerInfo;
begin
  Source := CreateSyntheticCapture(64, 48);
  Options := DefaultSharingOptions;
  Options.Capture.Backend := 'synthetic';
  Options.Codec := lcRaw;
  Options.Stream.Quality := 0;
  Options.AsyncEncoding := False;
  Options.Stream.EnableTileCache := False;
  Options.MaxPeers := 2;
  Sharing := TLdSharing.Create(Source, Options);
  try
    Require(Sharing.Step, 'Initial layout');
    Sharing.StartSharing(CreateTokenAuthenticator(Token, [lpView]),
      CreateFixedAuthorization([lpView]));
    Before := Sharing.LiveOptions;
    Live := Before;
    Live.Selection.Kind := skRegion;
    Live.Selection.Region.X := 64;
    Live.Selection.Region.W := 1;
    Live.Selection.Region.H := 1;
    Live.Stream.FPS := 5;
    Check(Sharing.ConfigureLive(Live) = lsInvalid, 'Invalid transaction');
    Check(Sharing.LiveOptions.Stream.FPS = Before.Stream.FPS, 'Invalid config leaves cadence');
    Check(SameShareOptions(Sharing.LiveOptions.Selection, Before.Selection), 'Invalid config leaves selection');
    Live := Before;
    Live.Stream.FPS := 10;
    Live.CaptureMaxFPS := 12;
    Epochs := Sharing.Server.Stats.DesktopEpochs;
    Require(Sharing.ConfigureLive(Live), 'Cadence transaction');
    Check(Sharing.Server.Stats.DesktopEpochs = Epochs, 'Cadence-only does not invalidate video');
    CreateMemoryPair(A, B, 32);
    CreateMemoryPair(C, D, 32);
    Require(Sharing.TryAddPeer(A, ID1), 'First peer');
    Require(Sharing.TryAddPeer(C, ID2), 'Second peer');
    Live := Sharing.LiveOptions;
    Live.MaxPeers := 1;
    Check(Sharing.ConfigureLive(Live) = lsInvalid, 'Cannot evict peers by limit');
    Live.MaxPeers := 2;
    Live.Selection := Default(TLdShareOptions);
    Live.Selection.Kind := skRegion;
    Live.Selection.Region.W := 32;
    Live.Selection.Region.H := 24;
    Require(Sharing.ConfigureLive(Live), 'Geometry transaction');
    Check(Sharing.LiveOptions.CaptureMaxFPS = 12, 'Capture cadence');
    Check(Sharing.Server.GetPeerInfo(ID1, Info) and Sharing.Server.GetPeerInfo(ID2, Info), 'Peer IDs retained');
    Check(Sharing.Server.ClientCount = 2, 'Peers retained');
  finally
    Sharing.Free;
    Source.Close;
  end;
end;

procedure TestFeedBudget;
var
  Source: ILdCapture;
  Feed: ILdCaptureFeed;
  Budget: ILdQueueBudget;
  Metrics: ILdCaptureFeedMetrics;
  Cache: ILdDerivedFrameCache;
  Sample: TLdCaptureSample;
  Frame: TLdFrame;
  Area: TLdRect;
  Details: ILdDesktopAccessDetails;
  Access: TLdDesktopAccessInfo;
  Checks: QWord;
begin
  Source := CreateSyntheticCapture(64, 48);
  Budget := CreateQueueBudget(64 * 48 * 3);
  Feed := CreateCaptureFeed(Source, False, 1000, Budget);
  try
    Require(Feed.Pump, 'Budgeted sample');
    Metrics := Feed as ILdCaptureFeedMetrics;
    Cache := Feed as ILdDerivedFrameCache;
    Require(Feed.Snapshot(Sample), 'Snapshot');
    Check(Budget.Stats.Used = QWord(Length(Sample.Frame.Pixels)), 'Raw retained bytes');
    Details := Feed as ILdDesktopAccessDetails;
    Checks := Metrics.Stats.AccessChecks;
    Access := Details.AccessDetails;
    Check((Access.Status = lsOk) and not Access.NativeCheckKnown, 'Synthetic access details');
    Check(Metrics.Stats.AccessChecks = Checks, 'Details do not recheck guard');
    Details := nil;
    Area := Default(TLdRect);
    Area.W := 32;
    Area.H := 24;
    Require(Cache.Transform(Sample, Area, 32, 24, Sample.Frame.Info.Format, Frame), 'Uncached transform');
    Check(Metrics.Stats.UncachedTransforms = 1, 'Budget prevents derived retention');
    Feed.Close;
    Check(Budget.Stats.Used = 0, 'Close releases retention');
    Cache := nil;
    Metrics := nil;
    Feed := nil;
    Budget := CreateQueueBudget(1);
    Feed := CreateCaptureFeed(Source, False, 1000, Budget);
    Check(Feed.Pump = lsFull, 'Raw retention over budget');
    Check(Feed.Snapshot(Sample) = lsAgain, 'No stale sample published');
    Check(Budget.Stats.Used = 0, 'No leaked reservation');
  finally
    Feed.Close;
    Source.Close;
  end;
end;

procedure TestProbes;
var
  Options: TLdCaptureOptions;
  Capture: TLdCaptureProbe;
  Codec: TLdCodecProbe;
begin
  Options := DefaultCaptureOptions;
  Options.Backend := 'synthetic';
  Capture := ProbeCapture(Options, True);
  Require(Capture.Status, 'Synthetic active probe');
  Check(Capture.FrameTested and (Capture.FrameStatus = lsOk), 'Probe frame');
  Codec := ProbeCodec(lcRaw, 0);
  Require(Codec.Status, 'Raw codec roundtrip probe');
  Check(Codec.EncodedBytes > 0, 'Encoded bytes');
end;

begin
  try
    TestPreparedSelection;
    TestLive;
    TestFeedBudget;
    TestProbes;
    WriteLn('PASS: prepared selection, live options, feed budget and probes');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      ExitCode := 1;
    end;
  end;
end.

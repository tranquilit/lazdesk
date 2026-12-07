program test_display_sets;
{$mode objfpc}{$H+}{$B-}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.capture, lazdesk.capture.displays, lazdesk.desktop,
  lazdesk.sharing, lazdesk.settings, lazdesk.capture.selection, lazdesk.processing,
  lazdesk.scheduler, lazdesk.security, lazdesk.capture.feed, lazdesk.transport,
  lazdesk.pipeline, lazdesk.presentation;

type
  TCounts = array[1..3] of Integer;
  TFlags = array[1..3] of Boolean;
  TState = record
    Opens, Reads, Closes, Colors: TCounts;
    Denied, WrongID, NotReady: TFlags;
    SignalOnRead: ILdDesktopRevocation;
  end;
  PState = ^TState;
  TDisplay = class(TInterfacedObject, ILdCapture, ILdCaptureSample, ILdDesktopGuard,
    ILdDesktopRevision)
  private
    FState: PState;
    FID: Integer;
    FClosed: Boolean;
    FSequence: QWord;
    FLastColor: Integer;
  public
    constructor Create(State: PState; ID: Integer);
    destructor Destroy; override;
    function Backend: string;
    function Capabilities: TLdCapabilities;
    function Next(out Frame: TLdFrame): TLdStatus;
    function NextSample(out Sample: TLdCaptureSample): TLdStatus;
    function CheckAccess: TLdStatus;
    function Revision: QWord;
    procedure Close;
  end;
  TPreviewSink = class(TInterfacedObject, ILdFrameSink, ILdFrameUpdateSink)
  public
    Count: Integer;
    LastSequence, LastBase: QWord;
    function Consume(const Frame: TLdFrame): TLdStatus;
    function ConsumeUpdate(const Frame: TLdFrame; BaseSequence: QWord;
      const Areas: TLdRects): TLdStatus;
  end;
  TFactory = class(TInterfacedObject, ILdDisplayCaptureFactory)
  private
    FState: PState;
  public
    constructor Create(State: PState);
    function OpenDisplay(ID: QWord; out Source: ILdCapture): TLdStatus;
  end;

procedure Check(Value: Boolean; const Msg: string);
begin
  if not Value then
    raise ELazDesk.Create(Msg);
end;

function TPreviewSink.Consume(const Frame: TLdFrame): TLdStatus;
begin
  Result := ConsumeUpdate(Frame, 0, nil);
end;

function TPreviewSink.ConsumeUpdate(const Frame: TLdFrame; BaseSequence: QWord;
  const Areas: TLdRects): TLdStatus;
begin
  if not ValidFrame(Frame) then
    Exit(lsInvalid);
  if (BaseSequence <> 0) and (BaseSequence <> LastSequence) then
    Exit(lsInvalid);
  Inc(Count);
  LastBase := BaseSequence;
  LastSequence := Frame.Info.Sequence;
  Result := lsOk;
end;

constructor TDisplay.Create(State: PState; ID: Integer);
begin
  inherited Create;
  FState := State;
  FID := ID;
  Inc(FState^.Opens[FID]);
end;

destructor TDisplay.Destroy;
begin
  Close;
  inherited Destroy;
end;

function TDisplay.Backend: string;
begin
  Result := 'test-display';
end;

function TDisplay.Capabilities: TLdCapabilities;
begin
  Result := [];
  if not FClosed then
    Result := [capCapture];
end;

function TDisplay.CheckAccess: TLdStatus;
begin
  if FClosed then
    Exit(lsClosed);
  if FState^.Denied[FID] then
    Exit(lsDenied);
  Result := lsOk;
end;

function TDisplay.Revision: QWord;
begin
  Result := 1;
end;

procedure TDisplay.Close;
begin
  if not FClosed then
  begin
    FClosed := True;
    Inc(FState^.Closes[FID]);
  end;
end;

function TDisplay.NextSample(out Sample: TLdCaptureSample): TLdStatus;
var
  W, X, Color: Integer;
begin
  Sample := Default(TLdCaptureSample);
  Result := CheckAccess;
  if Result <> lsOk then
    Exit;
  Inc(FState^.Reads[FID]);
  if FState^.NotReady[FID] then
    Exit(lsAgain);
  Inc(FSequence);
  W := 4;
  if FID = 2 then
    W := 8;  // 2x horizontal pixel density
  Sample.Frame := NewFrame(W, 2, pfRGB24, FSequence, GetTickCount64);
  FillChar(Sample.Frame.Pixels[1], Length(Sample.Frame.Pixels), Byte(FID));
  X := 0;
  if FID = 2 then
    X := 2;
  Color := FState^.Colors[FID];
  if Color <> 0 then
    Sample.Frame.Pixels[1 + X * 3] := AnsiChar(Color);
  if FSequence > 1 then
  begin
    Sample.Damage.BaseSequence := FSequence - 1;
    if FLastColor = Color then
      Sample.Damage.Kind := dkUnchanged
    else
    begin
      Sample.Damage.Kind := dkRegions;
      SetLength(Sample.Damage.Areas, 1);
      Sample.Damage.Areas[0].X := X;
      Sample.Damage.Areas[0].W := 1;
      Sample.Damage.Areas[0].H := 1;
    end;
  end;
  FLastColor := Color;
  Sample.Layout := SurfaceLayout(W, 2);
  Sample.Layout.Bounds.X := (FID - 2) * 6;
  Sample.Layout.Bounds.W := 4;
  SetLength(Sample.Layout.Items, 1);
  Sample.Layout.Items[0].Id := FID;
  if FState^.WrongID[FID] then
    Sample.Layout.Items[0].Id := 99;
  Sample.Layout.Items[0].Name := 'Test display ' + IntToStr(FID);
  Sample.Layout.Items[0].Bounds := Sample.Layout.Bounds;
  Sample.Layout.Items[0].PixelWidth := W;
  Sample.Layout.Items[0].PixelHeight := 2;
  Sample.DesktopRevision := 1;
  Sample.SourceGeneration := FSequence;
  if FState^.SignalOnRead <> nil then
    FState^.SignalOnRead.Revoke('Access lost during acquisition');
end;

function TDisplay.Next(out Frame: TLdFrame): TLdStatus;
var
  S: TLdCaptureSample;
begin
  Frame := Default(TLdFrame);
  Result := NextSample(S);
  if Result = lsOk then
    Frame := S.Frame;
end;

constructor TFactory.Create(State: PState);
begin
  inherited Create;
  FState := State;
end;

function TFactory.OpenDisplay(ID: QWord; out Source: ILdCapture): TLdStatus;
begin
  Source := nil;
  if (ID < 1) or (ID > 3) then
    Exit(lsAgain);
  Source := TDisplay.Create(FState, Integer(ID));
  Result := lsOk;
end;

procedure TestSet;
var
  State: TState;
  Factory: ILdDisplayCaptureFactory;
  Source: ILdCapture;
  Control: ILdDisplayCaptureSet;
  Guard: ILdDesktopGuard;
  Revision: ILdDesktopRevision;
  IDs: TLdDisplayIDs;
  S, Old: TLdCaptureSample;
  R: QWord;
begin
  State := Default(TState);
  Factory := TFactory.Create(@State);
  SetLength(IDs, 1);
  IDs[0] := 2;
  Source := CreateDisplayCaptureSet(Factory, IDs);
  Control := Source as ILdDisplayCaptureSet;
  Revision := Source as ILdDesktopRevision;
  Guard := Source as ILdDesktopGuard;
  Require(AcquireSample(Source, S), 'Single display');
  Check((S.Frame.Info.Width = 8) and (S.Layout.Items[0].Id = 2), 'Native single geometry');
  Check((State.Reads[1] = 0) and (State.Reads[2] = 1), 'No unrequested capture');
  Old := S;
  R := Revision.Revision;
  SetLength(IDs, 2);
  IDs[0] := 2;
  IDs[1] := 99;
  Check(Control.SetDisplays(IDs) = lsAgain, 'Missing display');
  Check(Revision.Revision = R, 'Failed change leaves revision');
  Check(Length(Control.ActiveDisplays) = 1, 'Failed change leaves source');
  IDs[1] := 1;
  Require(Control.SetDisplays(IDs), 'Add independent monitor');
  Check(State.Opens[2] = 1, 'Existing source reused');
  Check(Revision.Revision > R, 'New desktop revision');
  Require(AcquireSample(Source, S), 'Compose signed desktop');
  Check((S.Layout.Bounds.X = -6) and (S.Frame.Info.Width = 10) and (S.Frame.Info.Height = 2), 'Union geometry');
  Check((Ord(S.Frame.Pixels[1]) = 1) and (Ord(S.Frame.Pixels[13]) = 0) and
    (Ord(S.Frame.Pixels[19]) = 2), 'Gap black, left and right correctly placed');
  Check(Ord(Old.Frame.Pixels[1]) = 2, 'Retained sample immutable');
  State.NotReady[1] := True;
  Check(AcquireSample(Source, S) = lsAgain, 'No incomplete publication');
  Check(S.Frame.Pixels = '', 'No stale sample');
  State.NotReady[1] := False;
  SetLength(IDs, 1);
  IDs[0] := 1;
  Require(Control.SetDisplays(IDs), 'Drop monitor');
  Check(State.Closes[2] = 1, 'Unused source closed');
  State.WrongID[1] := True;
  Check(AcquireSample(Source, S) = lsDenied, 'Wrong display fails closed');
  Check(Guard.CheckAccess = lsDenied, 'Revocation terminal');
  Check(Control.SetDisplays(IDs) = lsDenied, 'No reopen after revocation');
  Source.Close;
  Check(State.Closes[1] = 1, 'Remaining source closed');
end;

procedure TestRebasedDamage;
var
  State: TState;
  Factory: ILdDisplayCaptureFactory;
  Source: ILdCapture;
  IDs: TLdDisplayIDs;
  S, Old: TLdCaptureSample;
  A: TLdRect;
begin
  State := Default(TState);
  Factory := TFactory.Create(@State);
  SetLength(IDs, 2);
  IDs[0] := 1;
  IDs[1] := 2;
  Source := CreateDisplayCaptureSet(Factory, IDs);
  try
    Require(AcquireSample(Source, Old), 'Damage baseline');
    Check(Old.Damage.Kind = dkUnknown, 'No damage base on first group');
    Require(AcquireSample(Source, S), 'Static group');
    Check((S.Damage.Kind = dkUnchanged) and (S.Damage.BaseSequence = Old.Frame.Info.Sequence),
      'Unchanged group rebased');
    Old := S;
    State.Colors[2] := 90;
    Require(AcquireSample(Source, S), 'Mixed density damage');
    Check((S.Damage.Kind = dkRegions) and (Length(S.Damage.Areas) = 1), 'One projected region');
    A := S.Damage.Areas[0];
    Check((A.X = 7) and (A.Y = 0) and (A.W = 1) and (A.H = 1), 'Mixed DPI projected interval');
    Check((S.Damage.BaseSequence = Old.Frame.Info.Sequence) and
      (Ord(S.Frame.Pixels[1 + 7 * 3]) = 90) and (Ord(Old.Frame.Pixels[1 + 7 * 3]) = 2),
      'Rebase exact previous group; pixels remain immutable');
    Old := S;
    State.NotReady[2] := True;
    State.Colors[1] := 91;
    Check(AcquireSample(Source, S) = lsAgain, 'Drop incomplete group');
    State.NotReady[2] := False;
    Require(AcquireSample(Source, S), 'Resume group');
    Check((S.Damage.Kind = dkRegions) and (Length(S.Damage.Areas) = 1), 'Stale child hint becomes full child');
    A := S.Damage.Areas[0];
    Check((A.X = 0) and (A.Y = 0) and (A.W = 4) and (A.H = 2) and
      (S.Damage.BaseSequence = Old.Frame.Info.Sequence), 'Stale reference never underestimates damage');
    Check(ValidDamage(S.Damage, S.Frame.Info), 'Valid rebased damage');
  finally
    Source.Close;
  end;
end;

procedure TestTransformInto;
var
  F, Dest, Retained: TLdFrame;
  R, A: TLdRect;
begin
  F := NewFrame(4, 2, pfBGR24, 1, 1);
  F.Pixels[1] := #10;
  F.Pixels[2] := #20;
  F.Pixels[3] := #30;
  F.Pixels[7] := #40;
  F.Pixels[8] := #50;
  F.Pixels[9] := #60;
  Dest := NewFrame(8, 4, pfRGB24, 9, 10);
  FillChar(Dest.Pixels[1], Length(Dest.Pixels), $AA);
  Retained := Dest;
  R := Default(TLdRect);
  R.W := 4;
  R.H := 2;
  A := Default(TLdRect);
  A.X := 2;
  A.Y := 1;
  A.W := 2;
  A.H := 2;
  Require(TransformFrameInto(F, R, Dest, A), 'Direct transformed write');
  Check((Ord(Dest.Pixels[31]) = 30) and (Ord(Dest.Pixels[32]) = 20) and
    (Ord(Dest.Pixels[33]) = 10) and (Ord(Dest.Pixels[34]) = 60), 'RGB mapping into offset');
  Check((Ord(Dest.Pixels[30]) = $AA) and (Ord(Dest.Pixels[37]) = $AA) and
    (Ord(Retained.Pixels[31]) = $AA), 'Unchanged borders and shared destination detached');
  Check((Dest.Info.Sequence = 9) and (Dest.Info.TimeMs = 10), 'Destination metadata preserved');
  Retained := Dest;
  A.X := 8;
  Check(TransformFrameInto(F, R, Dest, A) = lsInvalid, 'Invalid rectangle rejected');
  Check(Dest.Pixels = Retained.Pixels, 'Validation failure does not mutate');
  // In-place overlapping source/destination: snapshot before copy-on-write.
  F := NewFrame(4, 1, pfRGB24, 1, 1);
  F.Pixels[1] := #1;
  F.Pixels[4] := #2;
  F.Pixels[7] := #3;
  R := Default(TLdRect);
  R.W := 3;
  R.H := 1;
  A := R;
  A.X := 1;
  Require(TransformFrameInto(F, R, F, A), 'Aliased transform');
  Check((Ord(F.Pixels[4]) = 1) and (Ord(F.Pixels[7]) = 2) and (Ord(F.Pixels[10]) = 3),
    'Aliased transform reads original pixels');
end;

procedure TestDemandPlanner;
var
  Scheduler: ILdCaptureScheduler;
  Planner: ILdDisplayDemandPlanner;
  A, B: ILdCaptureDemand;
  DA, DB: ILdDisplayDemand;
  IDs, Extra, Plan: TLdDisplayIDs;
  Layout: TLdDisplayLayout;
begin
  Scheduler := CreateCaptureScheduler;
  Planner := Scheduler as ILdDisplayDemandPlanner;
  A := Scheduler.NewDemand(5);
  B := Scheduler.NewDemand(15);
  DA := A as ILdDisplayDemand;
  DB := B as ILdDisplayDemand;
  DA.SetDisplayID(2);
  DB.SetDisplayID(1);
  SetLength(IDs, 3);
  IDs[0] := 1;
  IDs[1] := 2;
  IDs[2] := 3;
  Require(Planner.SetCatalogue(IDs), 'Approve catalogue');
  Require(Planner.Plan(nil, Plan), 'Union plan');
  Check((Length(Plan) = 2) and (Plan[0] = 1) and (Plan[1] = 2), 'Catalogue order and union');
  B.SetEnabled(False);
  Require(Planner.Plan(nil, Plan), 'Disabled demand');
  Check((Length(Plan) = 1) and (Plan[0] = 2), 'Disabled demand removed');
  SetLength(Extra, 1);
  Extra[0] := 99;
  Check(Planner.Plan(Extra, Plan) = lsInvalid, 'Outside approved catalogue rejected');
  Extra[0] := 0;
  Require(Planner.Plan(Extra, Plan), 'Full desktop demand');
  Check(Length(Plan) = 3, 'Full desktop pins catalogue');
  Layout := SurfaceLayout(4, 2);
  SetLength(Layout.Items, 1);
  Layout.Items[0].Id := 2;
  Check(Planner.ValidateLayout(0, Layout) = lsAgain, 'Region requires whole catalogue');
  Require(Planner.ValidateLayout(2, Layout), 'Explicit display allowed');
  Check(Planner.ValidateLayout(3, Layout) = lsAgain, 'Unopened approved display');
  Layout.Items[0].Id := 99;
  Check(Planner.ValidateLayout(2, Layout) = lsDenied, 'Unexpected display rejected');
  DA := nil;
  A := nil;
  DB := nil;
  B := nil;
  Require(Planner.Plan(nil, Plan), 'Released demands');
  Check(Length(Plan) = 0, 'No demand');
  Scheduler.Close;
end;

procedure TestAutomaticRouting;
const
  Token = '01234567890123456789012345678901';
var
  State: TState;
  Factory: ILdDisplayCaptureFactory;
  Source, Preview: ILdCapture;
  IDs, Active: TLdDisplayIDs;
  Sharing: TLdSharing;
  Options: TLdSharingOptions;
  Selection: ILdCaptureSelection;
  Value: TLdShareOptions;
  SetControl: ILdDisplayCaptureSet;
  procedure CaptureNext;
  var
    Before, Deadline: QWord;
    S: TLdStatus;
  begin
    Before := Sharing.Acquisitions;
    Deadline := GetTickCount64 + 2000;
    repeat
      S := Sharing.Step;
      Check(S in [lsOk, lsAgain, lsFull], 'Routing step: ' + StatusText(S));
      if Sharing.Acquisitions > Before then
        Exit;
      Sleep(2);
    until GetTickCount64 >= Deadline;
    raise ELazDesk.Create('Timed out waiting for routed sample');
  end;
begin
  State := Default(TState);
  Factory := TFactory.Create(@State);
  SetLength(IDs, 3);
  IDs[0] := 1;
  IDs[1] := 2;
  IDs[2] := 3;
  Source := CreateDisplayCaptureSet(Factory, IDs);
  SetControl := Source as ILdDisplayCaptureSet;
  Options := DefaultSharingOptions;
  Options.Capture.Backend := 'test-display';
  Options.Codec := lcRaw;
  Options.Stream.Quality := 0;
  Options.AsyncEncoding := False;
  Options.Stream.EnableTileCache := False;
  Options.CaptureMaxFPS := 60;
  Options.PreviewMaxFPS := 60;
  Options.Selection.Kind := skDisplay;
  Options.Selection.DisplayID := 1;
  Options.Preview := Options.Selection;
  Sharing := TLdSharing.Create(Source, Options, True);
  try
    Require(Sharing.EnableAutomaticDisplays, 'Enable approved routing');
    Preview := Sharing.NewPreview;
    Selection := Preview as ILdCaptureSelection;
    CaptureNext;  // initial full catalogue request
    CaptureNext;  // only preview 1 is needed
    Active := SetControl.ActiveDisplays;
    Check((Length(Active) = 1) and (Active[0] = 1), 'Only demanded display remains');
    Check((State.Closes[2] = 1) and (State.Closes[3] = 1), 'Unused sources closed');
    Check(Sharing.RequestDisplay(99) = lsInvalid, 'No unauthorized physical opens');
    Require(Sharing.RequestDisplay(2), 'Open approved display for preview change');
    CaptureNext;
    Value := Selection.Options;
    Value.DisplayID := 2;
    Require(Selection.ApplyOptions(Value), 'Apply preview from acquired layout');
    Sharing.StartSharing(CreateTokenAuthenticator(Token, [lpView]), CreateFixedAuthorization([lpView]));
    CaptureNext;
    Active := SetControl.ActiveDisplays;
    Check((Length(Active) = 2) and (Active[0] = 1) and (Active[1] = 2), 'Share and preview union');
    Sharing.PauseSharing;
    Value := Default(TLdShareOptions);
    Value.Kind := skRegion;
    Value.Region.W := 1;
    Value.Region.H := 1;
    Check(Selection.ApplyOptions(Value) = lsAgain, 'Cannot validate region against partial desktop');
    Require(Sharing.RequestDisplay(0), 'Request full authorized layout');
    CaptureNext;
    Require(Selection.ApplyOptions(Value), 'Region in full layout');
    CaptureNext;
    Active := SetControl.ActiveDisplays;
    Check(Length(Active) = 3, 'Region pins all displays');
    Sharing.StopSharing;
    Preview.Close;
    Selection := nil;
    Preview := nil;
    // With no consumer, keep an authorized context but perform no capture.
    Check(Sharing.Step = lsAgain, 'Idle routed capture');
  finally
    Sharing.Free;
  end;
end;

procedure TestUnchangedPreview;
var
  State: TState;
  Factory: ILdDisplayCaptureFactory;
  Source, Preview: ILdCapture;
  IDs: TLdDisplayIDs;
  Sharing: TLdSharing;
  Sink: ILdFrameSink;
  View: TPreviewSink;
  Metrics: ILdCaptureFeedMetrics;
  FirstSequence: QWord;
  I: Integer;
  procedure CaptureNext;
  var
    Before, Deadline: QWord;
    S: TLdStatus;
  begin
    Sleep(25);  // let both capture and delivery deadlines expire
    Before := Sharing.Acquisitions;
    Deadline := GetTickCount64 + 2000;
    repeat
      S := Sharing.Step;
      Check(S in [lsOk, lsAgain, lsFull], 'Preview step: ' + StatusText(S));
      if Sharing.Acquisitions > Before then
        Exit;
      Sleep(2);
    until GetTickCount64 >= Deadline;
    raise ELazDesk.Create('Timed out waiting for preview');
  end;
begin
  State := Default(TState);
  Factory := TFactory.Create(@State);
  SetLength(IDs, 1);
  IDs[0] := 1;
  Source := CreateDisplayCaptureSet(Factory, IDs);
  Sharing := TLdSharing.Create(Source, 60);
  View := TPreviewSink.Create;
  Sink := View;
  try
    Preview := Sharing.CreatePreview(Sink);
    Metrics := Sharing.Feed as ILdCaptureFeedMetrics;
    CaptureNext;
    Check(View.Count = 1, 'Initial preview');
    FirstSequence := View.LastSequence;
    for I := 1 to 4 do
      CaptureNext;
    Check(View.Count = 1, 'Unchanged chain does not repaint every second frame');
    Check(Metrics.Stats.UnchangedReuses >= 4, 'Unchanged buffers reused');
    State.Colors[1] := 95;
    CaptureNext;
    Check((View.Count = 2) and (View.LastBase = FirstSequence), 'Real damage rebased to rendered frame');
  finally
    Sharing.Free;
    Preview := nil;
    Metrics := nil;
    Sink := nil;
    Source.Close;
  end;
end;

procedure TestRevocation;
var
  Source, Preview: ILdCapture;
  Feed: ILdCaptureFeed;
  Signal: ILdDesktopRevocation;
  Budget: ILdQueueBudget;
  S: TLdCaptureSample;
  Reason: string;
  State: TState;
  Factory: ILdDisplayCaptureFactory;
  IDs: TLdDisplayIDs;
  Sharing: TLdSharing;
begin
  Source := CreateSyntheticCapture(8, 8);
  Signal := CreateDesktopRevocation;
  Budget := CreateQueueBudget(4096);
  Feed := CreateCaptureFeed(Source, False, 1000, Budget, Signal);
  try
    Require(Feed.Pump, 'Revocable feed sample');
    Check(Budget.Stats.Used > 0, 'Feed reservation');
    Signal.Revoke('Host session locked');
    Signal.Revoke('Second notification');
    Check(Signal.Revoked(Reason) and (Reason = 'Host session locked'), 'First reason latched');
    Check(Feed.Snapshot(S) = lsDenied, 'Revoked cached sample denied');
    Check((S.Frame.Pixels = '') and (Budget.Stats.Used = 0), 'Revocation drops retained sample');
    Check(Feed.Pump = lsDenied, 'Revoked feed cannot restart');
  finally
    Feed.Close;
    Source.Close;
  end;
  State := Default(TState);
  Factory := TFactory.Create(@State);
  SetLength(IDs, 1);
  IDs[0] := 1;
  Source := CreateDisplayCaptureSet(Factory, IDs);
  Sharing := TLdSharing.Create(Source, 60);
  try
    Preview := Sharing.NewPreview;
    Signal := Sharing.Revocation;
    State.SignalOnRead := Signal;
    Check(Sharing.Step = lsDenied, 'Host event during acquisition prevents publication');
    Check(Sharing.State = shRevoked, 'SDK revocation state');
    Check(AcquireSample(Preview, S) = lsDenied, 'Outstanding preview cannot read old data');
    Check(S.Frame.Pixels = '', 'No pixels after host event');
  finally
    Sharing.Free;
    Source.Close;
  end;
end;

procedure TestSDK;
var
  State: TState;
  Factory: ILdDisplayCaptureFactory;
  Source: ILdCapture;
  IDs: TLdDisplayIDs;
  Sharing: TLdSharing;
  Options: TLdSharingOptions;
  Preview: ILdCapture;
  Sample: TLdCaptureSample;
begin
  State := Default(TState);
  Factory := TFactory.Create(@State);
  SetLength(IDs, 1);
  IDs[0] := 1;
  Source := CreateDisplayCaptureSet(Factory, IDs);
  Options := DefaultSharingOptions;
  Options.Capture.Backend := 'test-display';
  Sharing := TLdSharing.Create(Source, Options, True);
  try
    Preview := Sharing.NewPreview;
    Require(Sharing.Step, 'Initial source set');
    Require(AcquireSample(Preview, Sample), 'SDK preview');
    State.Denied[1] := True;
    Check(Sharing.Step = lsDenied, 'Child denial stops SDK');
    Check(Sharing.State = shRevoked, 'SDK revocation state');
  finally
    Sharing.Free;
  end;
  Check(State.Closes[1] = 1, 'SDK owns source');
end;

begin
  try
    TestSet;
    TestRebasedDamage;
    TestTransformInto;
    TestDemandPlanner;
    TestAutomaticRouting;
    TestUnchangedPreview;
    TestRevocation;
    TestSDK;
    WriteLn('Display set regression tests passed');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.

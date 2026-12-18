program test_multiscreen_delta;

{$mode objfpc}{$H+}
{$pointermath on}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.codec, lazdesk.tiles, lazdesk.compositor,
  lazdesk.delta, lazdesk.serialization, lazdesk.capture, lazdesk.options,
  lazdesk.sharing, lazdesk.viewer, lazdesk.render, lazdesk.transport,
  lazdesk.transport.memory;

procedure Check(OK: Boolean; const Reason: string);
begin
  if not OK then raise Exception.Create(Reason);
end;

function Rect(X,Y,W,H: Integer): TLdRect;
begin
  Result.X := X; Result.Y := Y; Result.W := W; Result.H := H;
end;

procedure SetDisplay(var L: TLdDisplayLayout; I: Integer; const R: TLdRect);
begin
  L.Items[I].Id := I+1;
  L.Items[I].Name := 'Display '+IntToStr(I+1);
  L.Items[I].Bounds := R;
  L.Items[I].PixelWidth := R.W;
  L.Items[I].PixelHeight := R.H;
end;

function Triple(W,H: Integer): TLdDisplayLayout;
var I: Integer;
begin
  Result := SurfaceLayout(3*W,H);
  SetLength(Result.Items,3);
  for I := 0 to 2 do SetDisplay(Result,I,Rect(I*W,0,W,H));
end;

procedure Paint(var F: TLdFrame; const R: TLdRect; Value: Byte);
var Y: Integer;
begin
  UniqueString(F.Pixels);
  for Y := R.Y to R.Y+R.H-1 do
    FillChar(F.Pixels[1+Y*F.Info.Stride+R.X*BytesPerPixel(F.Info.Format)],
      R.W*BytesPerPixel(F.Info.Format),Value);
end;

procedure VerifyDelta(const D: TLdEncodedUpdate; const Old, Current: TLdFrame;
  const Decoder: ILdDecoder);
var
  Comp: ILdCompositor;
  F: TLdFrame;
  Wire: RawByteString;
  Decoded: TLdEncodedUpdate;
  I,J: Integer;
  Intersection: TLdRect;
begin
  Check((D.BaseSequence=Old.Info.Sequence) and (D.Sequence=Current.Info.Sequence),
    'Wrong base or sequence');
  Check((Length(D.Patches)>0) and (Length(D.Patches)<=LDMaxPatches),'Patch bound');
  for I := 0 to High(D.Patches) do
    for J := 0 to I-1 do
      Check(not IntersectArea(D.Patches[I].Area,D.Patches[J].Area,Intersection),
        'Overlapping patches');
  Wire := PackDelta(D);
  Check((Wire<>'') and UnpackDelta(Wire,Decoded),'Existing protocol round trip');
  Comp := CreateCompositor;
  Require(Comp.Reset(Old),'Base');
  Require(ApplyEncodedDelta(Decoded,Decoder,Comp),'Apply delta');
  Check(Comp.Snapshot(F) and (F.Pixels=Current.Pixels) and
    (F.Info.Sequence=Current.Info.Sequence),'Incorrect composed pixels');
end;

procedure TestTriple;
var
  Cache: TLdTileCache;
  Encoder: ILdEncoder;
  Decoder: ILdDecoder;
  L: TLdDisplayLayout;
  A,B,C,D,E: TLdFrame;
  U,Previous: TLdEncodedUpdate;
  Hint: TLdFrameDamage;
  I,G: Integer;
begin
  Encoder := CreateEncoder(lcRle);
  Decoder := CreateDecoder(lcRle);
  Cache := TLdTileCache.Create(128);
  try
    L := Triple(1920,1080);
    A := NewFrame(L.Width,L.Height,pfRGB24,1,1);
    Paint(A,L.Items[0].Bounds,23);
    Paint(A,L.Items[1].Bounds,57);
    Paint(A,L.Items[2].Bounds,89);
    Hint := Default(TLdFrameDamage);
    Require(Cache.UpdateLayout(A,Encoder,Hint,L),'Initial layout');
    Check((Cache.Stats.GridTiles=405) and (Cache.Stats.PartitionGroups=3),
      'Three monitor-aligned grids expected');
    B := A;
    B.Info.Sequence := 2;
    B.Info.TimeMs := 2;
    Paint(B,L.Items[1].Bounds,144);
    Hint.Kind := dkRegions;
    Hint.BaseSequence := 1;
    SetLength(Hint.Areas,1);
    Hint.Areas[0] := L.Items[1].Bounds;
    Require(Cache.UpdateLayout(B,Encoder,Hint,L),'135 dirty tiles');
    Require(Cache.BuildDelta(Encoder,1,LDMaxPayload-8,U),'Dense monitor delta');
    Check((Length(U.Patches)=1) and (U.Patches[0].Area.X=1920) and
      (U.Patches[0].Area.W=1920) and (U.Patches[0].Area.H=1080),
      'One dense monitor must not reset the desktop baseline');
    Check(Cache.Stats.SkippedByDamage>=270,'Unchanged monitor damage not skipped');
    VerifyDelta(U,A,B,Decoder);
    Previous := U;
    C := B;
    C.Info.Sequence := 3;
    C.Info.TimeMs := 3;
    Paint(C,Rect(20,20,1,1),77);
    // Deliberately stale hint: exact pixels still have to be compared.
    Require(Cache.UpdateLayout(C,Encoder,Hint,L),'Sparse after dense');
    Require(Cache.BuildDelta(Encoder,2,LDMaxPayload-8,U),'Fast peer');
    Check((Length(U.Patches)=1) and (U.Patches[0].Area.W=128),'Sparse tile');
    VerifyDelta(U,B,C,Decoder);
    Require(Cache.BuildDelta(Encoder,1,LDMaxPayload-8,U),'Lagging peer');
    Check((Length(U.Patches)=2) and (Cache.Stats.GroupedRegionsReused>0),
      'Dense patch not reused for older base');
    VerifyDelta(U,A,C,Decoder);
    VerifyDelta(Previous,A,B,Decoder); // published snapshot is immutable
    Check(Cache.BuildDelta(Encoder,3,LDMaxPayload-8,U)=lsAgain,'Unchanged base');

    // 50 dirty tiles per monitor, less than half of each screen. The
    // cumulative 150 patches must be compacted to fit the wire limit.
    D := C;
    D.Info.Sequence := 4;
    D.Info.TimeMs := 4;
    for G := 0 to 2 do
      for I := 0 to 49 do
        Paint(D,Rect(G*1920+((I*7 mod 135) mod 15)*128,((I*7 mod 135) div 15)*128,1,1),199);
    Hint := Default(TLdFrameDamage);
    Require(Cache.UpdateLayout(D,Encoder,Hint,L),'Sparse patch pressure');
    Require(Cache.BuildDelta(Encoder,3,LDMaxPayload-8,U),'Compact to wire bound');
    Check((Length(U.Patches)<=128) and (Length(U.Patches)>1),'Patch coalescing');
    VerifyDelta(U,C,D,Decoder);

    E := D;
    E.Info.Sequence := 5;
    E.Info.TimeMs := 5;
    Paint(E,Rect(0,0,L.Width,L.Height),33);
    Require(Cache.UpdateLayout(E,Encoder,Hint,L),'All displays changed');
    Check(Cache.BuildDelta(Encoder,4,LDMaxPayload-8,U)=lsFull,'Full extent fallback');
    B := E;
    B.Info.Sequence := 6;
    B.Info.TimeMs := 6;
    Paint(B,Rect(5000,100,1,1),41);
    Require(Cache.UpdateLayout(B,Encoder,Hint,L),'Recovery after full');
    Require(Cache.BuildDelta(Encoder,5,LDMaxPayload-8,U),'Sparse after full');
    VerifyDelta(U,E,B,Decoder);
    Check(Cache.BuildDelta(Encoder,5,64,U)=lsFull,'Byte bound');
    Cache.Reset;
    Check((Cache.Stats.RetainedBytes=0) and (Cache.Stats.PartitionGroups=0),
      'Reset retained desktop data');
  finally
    Cache.Free;
  end;
end;

procedure TestGaps;
var
  Cache: TLdTileCache;
  Encoder: ILdEncoder;
  Decoder: ILdDecoder;
  L: TLdDisplayLayout;
  A,B,C: TLdFrame;
  U: TLdEncodedUpdate;
  Hint: TLdFrameDamage;
  Bytes: QWord;
begin
  Encoder := CreateEncoder(lcRaw);
  Decoder := CreateDecoder(lcRaw);
  Cache := TLdTileCache.Create(64);
  try
    L := SurfaceLayout(320,192);
    SetLength(L.Items,2);
    SetDisplay(L,0,Rect(0,0,130,192));
    SetDisplay(L,1,Rect(130,64,190,128));
    A := NewFrame(L.Width,L.Height,pfRGB24,1,1);
    Hint := Default(TLdFrameDamage);
    Require(Cache.UpdateLayout(A,Encoder,Hint,L),'Staggered layout');
    Check(Cache.Stats.PartitionGroups=3,'Uncovered area not tracked');
    B := A;
    B.Info.Sequence := 2;
    B.Info.TimeMs := 2;
    Paint(B,Rect(129,70,2,1),55); // crosses a non-tile-aligned display seam
    Paint(B,Rect(150,10,1,1),66); // gap pixels must also be compared
    Require(Cache.UpdateLayout(B,Encoder,Hint,L),'Seam and gap change');
    Require(Cache.BuildDelta(Encoder,1,LDMaxPayload-8,U),'Seam/gap delta');
    VerifyDelta(U,A,B,Decoder);
    // An adjacent pair of tiles in one display becomes one rectangle;
    // a lagging peer may need a different rectangle in the same partition.
    A := B;
    A.Info.Sequence := 3;
    Paint(A,Rect(135,80,65,1),88);
    Require(Cache.UpdateLayout(A,Encoder,Hint,L),'Adjacent tile changes');
    Require(Cache.BuildDelta(Encoder,2,LDMaxPayload-8,U),'Merged window');
    Check((Length(U.Patches)=1) and (U.Patches[0].Area.W=128),
      'Adjacent tiles were not merged');
    VerifyDelta(U,B,A,Decoder);
    C := A;
    C.Info.Sequence := 4;
    Paint(C,Rect(200,80,65,1),123);
    Require(Cache.UpdateLayout(C,Encoder,Hint,L),'Different bounding region');
    Require(Cache.BuildDelta(Encoder,3,LDMaxPayload-8,U),'Recent peer bounding region');
    VerifyDelta(U,A,C,Decoder);
    Bytes := Cache.Stats.RetainedBytes;
    Require(Cache.BuildDelta(Encoder,2,LDMaxPayload-8,U),'Lagging bounding region');
    VerifyDelta(U,B,C,Decoder);
    Require(Cache.BuildDelta(Encoder,3,LDMaxPayload-8,U),'Recent peer again');
    VerifyDelta(U,A,C,Decoder);
    Check(Cache.Stats.RetainedBytes=Bytes,'Replacing a grouped patch leaked cache bytes');
    // A mirrored/overlapping layout must use the safe global path.
    L.Items[1].Bounds := Rect(100,64,190,128);
    A := C;
    A.Info.Sequence := 5;
    Require(Cache.UpdateLayout(A,Encoder,Hint,L),'Overlapping topology');
    Check((Cache.Stats.PartitionGroups=0) and
      (Cache.BuildDelta(Encoder,4,LDMaxPayload-8,U)=lsFull),'Topology baseline');
    B := A;
    B.Info.Sequence := 6;
    Paint(B,Rect(5,5,1,1),27);
    Require(Cache.UpdateLayout(B,Encoder,Hint,L),'Global fallback update');
    Require(Cache.BuildDelta(Encoder,5,LDMaxPayload-8,U),'Global fallback delta');
    VerifyDelta(U,A,B,Decoder);
  finally
    Cache.Free;
  end;
end;

procedure TestBudget;
var
  Cache: TLdTileCache;
  Budget: ILdQueueBudget;
  Encoder: ILdEncoder;
  Decoder: ILdDecoder;
  L: TLdDisplayLayout;
  A,B: TLdFrame;
  U: TLdEncodedUpdate;
  Hint: TLdFrameDamage;
begin
  L := Triple(128,128);
  A := NewFrame(L.Width,L.Height,pfRGB24,1,1);
  Encoder := CreateEncoder(lcRaw);
  Decoder := CreateDecoder(lcRaw);
  Budget := CreateQueueBudget(Length(A.Pixels)); // only raw base fits
  Cache := TLdTileCache.Create(64,Budget);
  try
    Hint := Default(TLdFrameDamage);
    Require(Cache.UpdateLayout(A,Encoder,Hint,L),'Budgeted base');
    B := A;
    B.Info.Sequence := 2;
    Paint(B,L.Items[1].Bounds,50);
    Require(Cache.UpdateLayout(B,Encoder,Hint,L),'Budgeted change');
    Require(Cache.BuildDelta(Encoder,1,LDMaxPayload-8,U),'Uncached candidate');
    VerifyDelta(U,A,B,Decoder);
    Check((Cache.Stats.BudgetDrops>0) and (Budget.Stats.Used=QWord(Length(B.Pixels))),
      'Cache budget exceeded');
    Cache.Reset;
    Check(Budget.Stats.Used=0,'Budget leaked');
  finally
    Cache.Free;
  end;
end;

type
  TTripleSource = class(TInterfacedObject,ILdCapture,ILdCaptureLayout)
    Image: TLdFrame;
    L: TLdDisplayLayout;
    function Next(out Frame: TLdFrame): TLdStatus;
    function DescribeLayout(const Info: TLdFrameInfo; out Layout: TLdDisplayLayout): TLdStatus;
    function Backend: string;
    function Capabilities: TLdCapabilities;
    procedure Close;
  end;

function TTripleSource.Next(out Frame: TLdFrame): TLdStatus;
begin
  Inc(Image.Info.Sequence);
  Frame := Image;
  Result := lsOk;
end;

function TTripleSource.DescribeLayout(const Info: TLdFrameInfo; out Layout: TLdDisplayLayout): TLdStatus;
begin
  Layout := L;
  Result := lsOk;
end;

function TTripleSource.Backend: string;
begin
  Result := 'triple-test';
end;

function TTripleSource.Capabilities: TLdCapabilities;
begin
  Result := [capCapture];
end;

procedure TTripleSource.Close;
begin
end;

procedure TestSharing(Policy: TLdDeltaPolicy);
const Token = 'multiscreen-test-only-credential-0123456789-abcdefgh';
var
  S: TLdSharing;
  V: TLdViewer;
  Source: TTripleSource;
  Sink: TLdLatestFrame;
  O: TLdOptions;
  A,B: ILdTransport;
  Seq, Deadline, FullBytes: QWord;
  I: Integer;
  procedure WaitFrame;
  begin
    Deadline := GetTickCount64+10000;
    repeat
      Require(S.Step,'sharing');
      Require(V.Step,'viewer');
      Sleep(2);
      if (V.DisplayedSequence>Seq) and (S.Peers[0].LastAckSequence=V.DisplayedSequence)
        then Break;
    until GetTickCount64>=Deadline;
    Check(V.DisplayedSequence>Seq,'No viewer presentation');
    Seq := V.DisplayedSequence;
  end;
begin
  Source := TTripleSource.Create;
  Source.L := Triple(320,192);
  Source.Image := NewFrame(Source.L.Width,Source.L.Height,pfRGB24,1,1);
  for I := 1 to Length(Source.Image.Pixels) do
    Source.Image.Pixels[I] := AnsiChar((I div 11) mod 256);
  O := DefaultOptions;
  O.DeltaPolicy := Policy;
  O.Monitor := -1;
  O.MaxWidth := 0;
  O.MaxHeight := 0;
  O.FPS := 20;
  O.TileSize := 64;
  O.Adaptive := False;
  S := TLdSharing.Create(Source,O);
  Sink := TLdLatestFrame.Create;
  V := TLdViewer.Create(Sink);
  try
    S.AuditDirectory := ParamStr(1);
    S.Start;
    CreateMemoryPair(A,B);
    S.AddPeer(A,Token,'three screens');
    V.Connect(B,Token);
    Seq := 0;
    WaitFrame;
    FullBytes := V.NetworkMetrics.VideoReceivedBytes;
    Paint(Source.Image,Source.L.Items[1].Bounds,200);
    WaitFrame;
    Check((Length(V.Layout.Items)=3) and (S.Metrics.MultiScreenDeltaFrames=1) and
      (((Policy=ldpExact) and (S.Metrics.DeltaBytesSaved>0)) or
       ((Policy=ldpEstimated) and (S.Metrics.EstimatedDeltaBytesSaved>0) and
         (S.Metrics.AvoidedFullEncodes>0) and (S.Metrics.EncodeTime.Count=1))) and
      (V.Metrics.DeltaFrames=1) and
      (V.NetworkMetrics.VideoReceivedBytes-FullBytes<FullBytes),
      'Grouped JPEG not selected or delivered');
    WriteLn('Three-screen JPEG: first full ',FullBytes,' bytes; dense monitor delta ',
      V.NetworkMetrics.VideoReceivedBytes-FullBytes,' bytes');
  finally
    V.Free;
    S.Free;
  end;
end;

procedure TestIndependent;
const Token = 'independent-test-only-credential-0123456789-abcdefgh';
var
  Source: TTripleSource;
  S: TLdSharing;
  V: TLdViewer;
  Sink: TLdLatestFrame;
  O: TLdOptions;
  A,B: ILdTransport;
  F: TLdFrame;
  Before,Deadline: QWord;
  procedure Pump(Ms: Integer);
  var UntilAt: QWord;
  begin
    UntilAt := GetTickCount64+QWord(Ms);
    repeat
      Require(S.Step,'Independent sharing');
      Require(V.Step,'Independent viewer');
      Sleep(2);
    until GetTickCount64>=UntilAt;
  end;
  function Pixel(I: Integer): Byte;
  begin
    Result := Ord(F.Pixels[1+I*320*3]);
  end;
begin
  Source := TTripleSource.Create;
  Source.L := Triple(320,192);
  Source.Image := NewFrame(Source.L.Width,Source.L.Height,pfRGB24,1,1);
  Paint(Source.Image,Source.L.Items[0].Bounds,20);
  Paint(Source.Image,Source.L.Items[1].Bounds,60);
  Paint(Source.Image,Source.L.Items[2].Bounds,100);
  O := DefaultOptions;
  O.IndependentDisplays := True;
  O.Monitor := -1;
  O.MaxWidth := 0;
  O.MaxHeight := 0;
  O.FPS := 30;
  O.DisplayFPS[2] := 2;
  S := TLdSharing.Create(Source,O);
  Sink := TLdLatestFrame.Create;
  V := TLdViewer.Create(Sink);
  try
    S.AuditDirectory := ParamStr(1);
    S.Start;
    CreateMemoryPair(A,B,64);
    S.AddPeer(A,Token,'independent displays');
    V.Connect(B,Token);
    Deadline := GetTickCount64+4000;
    repeat Pump(20) until (V.DisplayedSequence<>0) or (GetTickCount64>=Deadline);
    Check(V.StreamInfo.IndependentDisplays and Sink.Snapshot(F) and
      (Abs(Integer(Pixel(0))-20)<5) and (Abs(Integer(Pixel(1))-60)<5) and
      (Abs(Integer(Pixel(2))-100)<5),'Initial display JPEGs');
    Require(V.SubscribeDisplays([QWord(2)]),'Subscribe second display');
    Pump(150); // retire the previous subscription's admitted packets
    Check(S.Peers[0].SubscribedDisplays and (S.Peers[0].SubscriptionMask=2),'Subscription missing');
    Paint(Source.Image,Source.L.Items[0].Bounds,180);
    Paint(Source.Image,Source.L.Items[1].Bounds,200);
    Paint(Source.Image,Source.L.Items[2].Bounds,220);
    Pump(800);
    Check(Sink.Snapshot(F) and (Abs(Integer(Pixel(0))-20)<5) and
      (Abs(Integer(Pixel(1))-200)<5) and (Abs(Integer(Pixel(2))-100)<5),
      'Unsubscribed display changed or selected display did not update');
    Require(V.SubscribeDisplays([]),'Unsubscribe all');
    Pump(150);
    Before := V.Metrics.DisplayFrames;
    Pump(300);
    Check(V.Metrics.DisplayFrames=Before,'Video continued without subscription');
    Require(V.SubscribeAllDisplays,'Subscribe all');
    Pump(800);
    Check(Sink.Snapshot(F) and (Abs(Integer(Pixel(0))-180)<5) and
      (Abs(Integer(Pixel(2))-220)<5) and (V.Metrics.NackedFrames=0),
      'Display subscription recovery');
    Check(S.Metrics.DisplayFrames>0,'Missing display metrics');
  finally
    V.Free;
    S.Free;
  end;
end;

procedure TestParallel;
const Token = 'parallel-full-test-only-credential-0123456789-abcdefgh';
var
  S: TLdSharing;
  V: TLdViewer;
  Sink: TLdLatestFrame;
  O: TLdOptions;
  A,B: ILdTransport;
  F: TLdFrame;
  Deadline: QWord;
begin
  O := DefaultOptions;
  O.ParallelFullFrames := True;
  O.EnableDelta := False;
  O.FPS := 20;
  O.JpegThreads := 3;
  S := TLdSharing.Create(CreateSyntheticCapture(320,193),O);
  Sink := TLdLatestFrame.Create;
  V := TLdViewer.Create(Sink);
  try
    S.AuditDirectory := ParamStr(1);
    S.Start;
    CreateMemoryPair(A,B,64);
    S.AddPeer(A,Token,'parallel complete frames');
    V.Connect(B,Token);
    Deadline := GetTickCount64+4000;
    repeat
      Require(S.Step,'Parallel full sharing');
      Require(V.Step,'Parallel full viewer');
      Sleep(2);
    until (V.Metrics.ParallelFullFrames>0) or (GetTickCount64>=Deadline);
    Check((S.Metrics.ParallelFullFrames>0) and (V.Metrics.ParallelFullFrames>0) and
      (V.Metrics.NackedFrames=0) and Sink.Snapshot(F) and
      (F.Info.Width=320) and (F.Info.Height=193),'Parallel full JPEG strips');
  finally
    V.Free;
    S.Free;
  end;
end;


begin
  TestTriple;
  TestGaps;
  TestBudget;
  TestSharing(ldpExact);
  TestSharing(ldpEstimated);
  TestIndependent;
  TestParallel;
  WriteLn('PASS: monitor-aligned deltas, slow base, patch/byte bounds, gaps, layout reset and viewer');
end.

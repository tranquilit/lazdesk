unit lazdesk.video.planner;

{$mode objfpc}{$H+}{$B-}

interface

uses
  Classes, SyncObjs, SysUtils,
  lazdesk.core, lazdesk.metrics, lazdesk.options, lazdesk.codec,
  lazdesk.tiles, lazdesk.protocol;

type
  TLdPlanTarget = record
    ID, Reference, DisplayMask, SubscriptionRevision: QWord;
    FirstDisplay: Integer;
    ForceFull: Boolean;
  end;
  TLdPlanJob = record
    Generation, Epoch, CaptureAt, SubmittedAt: QWord;
    Frame: TLdFrame;
    Damage: TLdFrameDamage;
    Layout: TLdDisplayLayout;
    Options: TLdOptions;
    Targets: array of TLdPlanTarget;
  end;
  TLdPlanCandidate = record
    Target: TLdPlanTarget;
    Kind: TLdMessageKind;
    Data: RawByteString;
    Saved, DisplayMask: QWord;
    Estimated, Rejected: Boolean;
  end;
  TLdPlanResult = record
    Generation, Epoch, Seq, CaptureAt, FullEstimate: QWord;
    Candidates: array of TLdPlanCandidate;
    TileStats: TLdTileCacheStats;
    TileMs, EncodeMs, PlanMs, QueueMs, WorkMs: QWord;
    UpdatedTiles, EncodedFull, EncodedDisplays, AvoidedFull, Failed: Boolean;
  end;

  TLdPlanWorkStats = record
    TileTime, EncodeTime, PlanTime, QueueTime, WorkTime: TLdTiming;
    Jobs, Avoided, Cancelled: QWord;
  end;

  // Codec and cache are never shared concurrently. This engine is used either
  // synchronously or exclusively by the dedicated planning worker.
  TLdPlanEngine = class
  private
    Encoder: ILdEncoder;
    Cache: TLdTileCache;
    ActiveGeneration, FullEstimate: QWord;
    Quality, Threads: Integer;
    // Area (percent) of the last delta as large as a full image, and number of
    // images for which such an area goes directly to a full image.
    HeavyArea, HeavyLeft: Integer;
    function DeltaAreaLimit(const O: TLdOptions): Integer;
    procedure NoteHeavy(const F: TLdFrameInfo; const D: TLdEncodedUpdate);
  public
    constructor Create(const O: TLdOptions);
    destructor Destroy; override;
    function Backend: string;
    procedure Reset;
    procedure Run(const J: TLdPlanJob; out R: TLdPlanResult);
  end;

  TLdPlanWorker = class(TThread)
  private
    Lock: TRTLCriticalSection;
    Wake: TEvent;
    Engine: TLdPlanEngine;
    Pending: TLdPlanJob;
    Completed: TLdPlanResult;
    Generation, Dropped: QWord;
    WorkStats: TLdPlanWorkStats;
    HasPending, HasResult, ResetRequested: Boolean;
  protected
    procedure Execute; override;
  public
    constructor Create(AEngine: TLdPlanEngine);
    destructor Destroy; override;
    procedure Submit(const J: TLdPlanJob);
    procedure Cancel(NewGeneration: QWord);
    function Collect(out R: TLdPlanResult; out Superseded: QWord; out Stats: TLdPlanWorkStats): Boolean;
    procedure ResetStatistics;
  end;


function IndependentLayout(const Layout: TLdDisplayLayout): Boolean;
procedure AccountPlan(var Stats: TLdPlanWorkStats; const R: TLdPlanResult);

implementation

uses
  Math, lazdesk.codec.jpeg, lazdesk.serialization, lazdesk.video.fragments;

const
  HeavyMinArea = 25; // percent; smaller regions are cheap to encode
  HeavyImages = 8;

// Mirrored/overlapping outputs are not independent pixel surfaces.
function IndependentLayout(const Layout: TLdDisplayLayout): Boolean;
var
  I,J: Integer;
  A,B,Hit: TLdRect;
begin
  if not ValidDisplayLayout(Layout) or (Length(Layout.Items)=0) then Exit(False);
  for I := 0 to High(Layout.Items) do
  begin
    if not DisplayArea(Layout,I,A) then Exit(False);
    for J := 0 to I-1 do
      if not DisplayArea(Layout,J,B) or IntersectArea(A,B,Hit) then Exit(False);
  end;
  Result := True;
end;

constructor TLdPlanEngine.Create(const O: TLdOptions);
begin
  inherited Create;
  Cache := TLdTileCache.Create(O.TileSize);
  Quality := O.Quality;
  Threads := Max(1,O.JpegThreads);
  Encoder := CreateJpegEncoder(Quality,Threads);
end;

destructor TLdPlanEngine.Destroy;
begin
  Cache.Free;
  Encoder := nil;
  inherited Destroy;
end;

function TLdPlanEngine.Backend: string;
var Info: ILdJpegEncoderInfo;
begin
  Result := '';
  if Supports(Encoder,ILdJpegEncoderInfo,Info) then Result := Info.ImplementationName;
end;

procedure TLdPlanEngine.Reset;
begin
  Cache.Reset;
  if Encoder<>nil then Encoder.Reset;
  FullEstimate := 0;
  ActiveGeneration := 0;
  HeavyLeft := 0;
end;

function TLdPlanEngine.DeltaAreaLimit(const O: TLdOptions): Integer;
begin
  Result := 100;
  if O.DeltaPolicy = ldpEstimated then Result := O.DeltaEstimatePercent;
  if HeavyLeft = 0 then Exit;
  Dec(HeavyLeft);
  Result := Min(Result,HeavyArea);
end;

// Scrolling a page changes three quarters of the surface but nearly all of its
// content. Encoding that region first, then the full image, doubles the work
// of every image: remember such an area for a while, then try again.
procedure TLdPlanEngine.NoteHeavy(const F: TLdFrameInfo; const D: TLdEncodedUpdate);
var
  P: TLdEncodedPatch;
  Area: Int64;
begin
  Area := 0;
  for P in D.Patches do Inc(Area,Int64(P.Area.W)*P.Area.H);
  Area := Area*100 div (Int64(F.Width)*F.Height);
  if Area < HeavyMinArea then Exit;
  HeavyArea := Area*9 div 10;
  HeavyLeft := HeavyImages;
end;

procedure TLdPlanEngine.Run(const J: TLdPlanJob; out R: TLdPlanResult);
var
  I, K, N, Rows, Y, NextY, Offset, Chosen, MaxArea: Integer;
  T, Estimate, Mask, Bit: QWord;
  S: TLdStatus;
  FullKind, DeltaKind: TLdMessageKind;
  Regions: TLdRects;
  RegionIndex: array of Integer;
  EncodedRegions: TLdEncodedPatches;
  D: TLdEncodedUpdate;
  E: TLdEncoded;
  Full: RawByteString;
  HasDelta: Boolean;
  procedure EnsureFull;
  var Started: QWord;
    Strip: Integer;
  begin
    if Full <> '' then Exit;
    Started := GetTickCount64;
    FullKind := mkFrame;
    if J.Options.ParallelFullFrames and (Threads > 1) and (J.Frame.Info.Height >= 32) then
    begin
      // MCU-aligned horizontal JPEG strips cover every pixel. Independent
      // native handles encode them in parallel, including monitor gaps.
      Rows := Min(Threads, J.Frame.Info.Height div 16);
      SetLength(Regions,Rows);
      Y := 0;
      for Strip := 0 to Rows-1 do
      begin
        NextY := (Int64(Strip+1)*J.Frame.Info.Height div Rows) div 16*16;
        if Strip=Rows-1 then NextY := J.Frame.Info.Height;
        Regions[Strip].X := 0;
        Regions[Strip].Y := Y;
        Regions[Strip].W := J.Frame.Info.Width;
        Regions[Strip].H := NextY-Y;
        Y := NextY;
      end;
      D := Default(TLdEncodedUpdate);
      D.Sequence := J.Frame.Info.Sequence;
      D.TimeMs := J.Frame.Info.TimeMs;
      if EncodeFrameRegions(Encoder,J.Frame,Regions,D.Patches) = lsOk then
      begin
        Full := PackDelta(D,True);
        if Full <> '' then FullKind := mkFrameSet;
      end;
    end;
    if Full = '' then
    begin
      Require(Encoder.Encode(J.Frame,E),'JPEG encoding');
      Full := PackEncoded(E);
    end;
    if (Full = '') or (Length(Full) > LDMaxVideoBody) then
      raise ELazDesk.Create('Encoded video exceeds bounded transfer size');
    R.EncodeMs := GetTickCount64-Started;
    R.EncodedFull := True;
    FullEstimate := Length(Full);
  end;
begin
  R := Default(TLdPlanResult);
  R.Generation := J.Generation;
  R.Epoch := J.Epoch;
  R.Seq := J.Frame.Info.Sequence;
  R.CaptureAt := J.CaptureAt;
  if ActiveGeneration <> J.Generation then
  begin
    Reset;
    ActiveGeneration := J.Generation;
  end;
  if (Quality <> J.Options.Quality) or (Threads <> Max(1,J.Options.JpegThreads)) then
  begin
    Quality := J.Options.Quality;
    Threads := Max(1,J.Options.JpegThreads);
    Encoder := CreateJpegEncoder(Quality,Threads);
    Reset;
    ActiveGeneration := J.Generation;
  end;
  FullKind := mkFrame;
  if J.Options.IndependentDisplays and IndependentLayout(J.Layout) then
  begin
    // Encode the union of due subscriptions once. Each patch is an
    // absolute JPEG of a display; no previous image is required for it.
    T := GetTickCount64;
    Mask := 0;
    for I := 0 to High(J.Targets) do Mask := Mask or J.Targets[I].DisplayMask;
    for I := 0 to High(J.Layout.Items) do
      if Mask and (QWord(1) shl I) <> 0 then
      begin
        N := Length(Regions);
        SetLength(Regions,N+1);
        SetLength(RegionIndex,N+1);
        DisplayArea(J.Layout,I,Regions[N]);
        RegionIndex[N] := I;
      end;
    if Length(Regions) > 0 then
      Require(EncodeFrameRegions(Encoder,J.Frame,Regions,EncodedRegions),'display JPEGs');
    R.EncodeMs := GetTickCount64-T;
    R.EncodedDisplays := Length(Regions) > 0;
    SetLength(R.Candidates,Length(J.Targets));
    for I := 0 to High(J.Targets) do
      with R.Candidates[I] do
      begin
        Target := J.Targets[I];
        Kind := mkDisplayFrame;
        D := Default(TLdEncodedUpdate);
        D.Sequence := J.Frame.Info.Sequence;
        D.TimeMs := J.Frame.Info.TimeMs;
        Chosen := 0;
        for K := 0 to High(RegionIndex) do
          if RegionIndex[K]=Target.FirstDisplay then Chosen := K;
        for Offset := 0 to High(EncodedRegions) do
        begin
          K := (Chosen+Offset) mod Length(EncodedRegions);
          Bit := QWord(1) shl RegionIndex[K];
          if (Target.DisplayMask and Bit) = 0 then Continue;
          N := Length(D.Patches);
          SetLength(D.Patches,N+1);
          D.Patches[N] := EncodedRegions[K];
          DisplayMask := DisplayMask or Bit;
        end;
        // Bound each logical body. When a batch is too large, retain a
        // fitting prefix; the unsent screens remain due next capture.
        while Length(D.Patches) > 0 do
        begin
          Data := PackDelta(D,True);
          if Data <> '' then Break;
          N := High(D.Patches);
          // find and remove the bit corresponding to the last patch.
          for K := 0 to High(Regions) do
            if (Regions[K].X=D.Patches[N].Area.X) and
              (Regions[K].Y=D.Patches[N].Area.Y) and
              (Regions[K].W=D.Patches[N].Area.W) and
              (Regions[K].H=D.Patches[N].Area.H) then
              DisplayMask := DisplayMask and not (QWord(1) shl RegionIndex[K]);
          SetLength(D.Patches,N);
        end;
        if (Target.DisplayMask <> 0) and (Data = '') then
          raise ELazDesk.Create('Display JPEG exceeds bounded transfer size');
      end;
    Exit;
  end;
  HasDelta := J.Options.EnableDelta and (J.Options.DeltaPolicy <> ldpFullOnly);
  if HasDelta then
  begin
    T := GetTickCount64;
    Cache.Scrolling := J.Options.ScrollCopy;
    Require(Cache.Update(J.Frame,Encoder,J.Damage,J.Layout),'tile cache');
    R.TileMs := GetTickCount64-T;
    R.UpdatedTiles := True;
  end;
  T := GetTickCount64;
  SetLength(R.Candidates,Length(J.Targets));
  // Force JPEGs first. One real JPEG serves every peer that needs it and
  // gives the comparison an exact size at no additional encoding cost.
  for I := 0 to High(J.Targets) do
    if J.Targets[I].ForceFull or not HasDelta then EnsureFull;
  Estimate := FullEstimate;
  MaxArea := DeltaAreaLimit(J.Options);
  for I := 0 to High(J.Targets) do
    with R.Candidates[I] do
    begin
      Target := J.Targets[I];
      Kind := mkFrame;
      S := lsFull;
      if HasDelta and not Target.ForceFull and (Target.Reference <> 0) then
        S := Cache.BuildDelta(Encoder,Target.Reference,LDMaxPayload-8,D,MaxArea);
      if S = lsAgain then Continue;
      if S = lsOk then
      begin
        DeltaKind := mkDelta;
        if Length(D.Moves) > 0 then DeltaKind := mkMoveDelta;
        if DeltaKind = mkDelta then Data := PackDelta(D) else Data := PackMoveDelta(D);
        Estimated := (Full = '') and (J.Options.DeltaPolicy = ldpEstimated) and (Estimate <> 0);
        if Estimated and (Data <> '') and
          (QWord(Length(Data))*100 < Estimate*QWord(J.Options.DeltaEstimatePercent)) then
        begin
          Saved := Estimate-Length(Data);
          Kind := DeltaKind;
          Continue;
        end;
        // Not clearly smaller than the last full image: encode this one. The
        // content may have changed, so compare again with its actual size.
        Estimated := False;
        EnsureFull;
        if (J.Options.DeltaPolicy = ldpEstimated) and
          (QWord(Length(Data))*100 >= QWord(Length(Full))*QWord(J.Options.DeltaEstimatePercent)) then
          NoteHeavy(J.Frame.Info,D);
        if (Data <> '') and (Length(Data) < Length(Full)) then
        begin
          Saved := Length(Full)-Length(Data);
          Kind := DeltaKind;
          Continue;
        end;
        Rejected := True;
      end;
      EnsureFull;
      Data := Full;
      Kind := FullKind;
      Estimate := FullEstimate;
    end;
  R.PlanMs := GetTickCount64-T;
  if R.EncodedFull and (R.PlanMs >= R.EncodeMs) then Dec(R.PlanMs,R.EncodeMs);
  R.FullEstimate := FullEstimate;
  if not R.EncodedFull then
    for I := 0 to High(R.Candidates) do
      if (R.Candidates[I].Kind in [mkDelta,mkMoveDelta]) and (R.Candidates[I].Data <> '') then
        R.AvoidedFull := True;
  R.TileStats := Cache.Stats;
end;

procedure AccountPlan(var Stats: TLdPlanWorkStats; const R: TLdPlanResult);
begin
  Inc(Stats.Jobs);
  if R.UpdatedTiles then ObserveTiming(Stats.TileTime,R.TileMs);
  if R.EncodedFull or R.EncodedDisplays then ObserveTiming(Stats.EncodeTime,R.EncodeMs);
  if R.UpdatedTiles then ObserveTiming(Stats.PlanTime,R.PlanMs);
  ObserveTiming(Stats.QueueTime,R.QueueMs);
  ObserveTiming(Stats.WorkTime,R.WorkMs);
  if R.AvoidedFull then Inc(Stats.Avoided);
end;

constructor TLdPlanWorker.Create(AEngine: TLdPlanEngine);
begin
  inherited Create(True);
  InitCriticalSection(Lock);
  Engine := AEngine;
  Wake := TEvent.Create(nil,False,False,'');
  Start;
end;

destructor TLdPlanWorker.Destroy;
begin
  Terminate;
  Wake.SetEvent;
  WaitFor;
  Wake.Free;
  DoneCriticalSection(Lock);
  inherited Destroy;
end;

procedure TLdPlanWorker.Cancel(NewGeneration: QWord);
begin
  EnterCriticalSection(Lock);
  try
    Generation := NewGeneration;
    Pending := Default(TLdPlanJob);
    Completed := Default(TLdPlanResult);
    HasPending := False;
    HasResult := False;
    ResetRequested := True;
    Wake.SetEvent;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

procedure TLdPlanWorker.Submit(const J: TLdPlanJob);
begin
  EnterCriticalSection(Lock);
  try
    if HasPending then Inc(Dropped);
    Generation := J.Generation;
    Pending := J;
    HasPending := True;
    Wake.SetEvent;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

function TLdPlanWorker.Collect(out R: TLdPlanResult; out Superseded: QWord; out Stats: TLdPlanWorkStats): Boolean;
begin
  EnterCriticalSection(Lock);
  try
    Superseded := Dropped;
    Dropped := 0;
    Stats := WorkStats;
    WorkStats := Default(TLdPlanWorkStats);
    Result := HasResult;
    R := Completed;
    Completed := Default(TLdPlanResult);
    HasResult := False;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

procedure TLdPlanWorker.ResetStatistics;
begin
  EnterCriticalSection(Lock);
  try
    Dropped := 0;
    WorkStats := Default(TLdPlanWorkStats);
  finally
    LeaveCriticalSection(Lock);
  end;
end;

procedure TLdPlanWorker.Execute;
var
  J: TLdPlanJob;
  R: TLdPlanResult;
  NeedReset: Boolean;
  Started: QWord;
begin
  try
    while not Terminated do
    begin
      J := Default(TLdPlanJob);
      EnterCriticalSection(Lock);
      try
        NeedReset := ResetRequested;
        ResetRequested := False;
        if HasPending then J := Pending;
        Pending := Default(TLdPlanJob);
        HasPending := False;
      finally
        LeaveCriticalSection(Lock);
      end;
      if NeedReset then Engine.Reset;
      if J.Frame.Pixels = '' then
      begin
        Wake.WaitFor(High(Cardinal));
        Continue;
      end;
      Started := GetTickCount64;
      try
        Engine.Run(J,R);
      except
        R := Default(TLdPlanResult);
        R.Generation := J.Generation;
        R.Epoch := J.Epoch;
        R.Failed := True;
      end;
      R.QueueMs := Started-J.SubmittedAt;
      R.WorkMs := GetTickCount64-Started;
      EnterCriticalSection(Lock);
      try
        AccountPlan(WorkStats,R);
        if J.Generation<>Generation then Inc(WorkStats.Cancelled);
        if J.Generation = Generation then
        begin
          if HasResult then Inc(Dropped);
          // A fatal encoding error is not hidden by a later successful result.
          if not HasResult or not Completed.Failed then Completed := R;
          HasResult := True;
        end;
      finally
        LeaveCriticalSection(Lock);
      end;
      J := Default(TLdPlanJob);
      R := Default(TLdPlanResult);
    end;
  finally
    Engine.Free;
  end;
end;

end.

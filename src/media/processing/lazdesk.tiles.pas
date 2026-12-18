unit lazdesk.tiles;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  lazdesk.core,
  lazdesk.codec,
  lazdesk.transport;

type
  /// Retained encoded/cache bytes, peak retention and budget-related drops.
  TLdTileCacheStats = record
    RetainedBytes, PeakBytes, BudgetDrops: QWord;
    ScannedTiles, SkippedByDamage, EncodedTiles, DenseFallbacks: QWord;
    GroupedRegionsEncoded, GroupedRegionsReused, MultiScreenDeltaCandidates,
      MultiScreenFullFallbacks: QWord;
    PartitionGroups, GridTiles: Integer; // current gauges; groups include gaps
  end;

  /// Encoded patch together with the sequence at which its pixels last changed.
  TLdVersionedTile = record
    Version: QWord;
    Patch: TLdEncodedPatch;
  end;

  /// Collection of versioned tile encodings.
  TLdVersionedTiles = array of TLdVersionedTile;

  /// Immutable snapshot. Baseline is the first sequence in this generation.
  // A consumer acknowledges a complete image, not individual tiles.
  TLdTileSnapshot = record
    Baseline, Sequence, TimeMs: QWord;
    Tiles: TLdVersionedTiles;
  end;

  TLdTileGroup = record
    Area: TLdRect;
    First, Count: Integer;
    Encoded: TLdEncodedPatch;
  end;

  /// Owner-thread only, one cache per source/codec/quality. Call Reset after
  // changing encoder parameters. No transport, client or protocol dependency.
  TLdTileCache = class
  private
    fTileSize, fRequestedSize: Integer;
    fPrevious: TLdFrame;
    fCodec: TLdCodec;
    fRects: TLdRects;
    fSnapshot: TLdTileSnapshot;
    fBudget: ILdQueueBudget;
    fStats: TLdTileCacheStats;
    fGroups: array of TLdTileGroup;
    fMultiLayout: TLdDisplayLayout;
    function BeginMulti(const Frame: TLdFrame; const Layout: TLdDisplayLayout): Boolean;
    function UpdateMulti(const Frame: TLdFrame; const Damage: TLdFrameDamage): TLdStatus;
    function MultiDelta(const Encoder: ILdEncoder; BaseSequence: QWord;
      MaxBytes: Integer; out Delta: TLdEncodedUpdate): TLdStatus;
    function Retain(Bytes: QWord): Boolean;
    procedure NewBaseline(const Frame: TLdFrame);
  public
    /// Create a tile cache with a requested 64..1024 pixel tile size and optional budget.
    constructor Create(TileSize: Integer = 256; const Budget: ILdQueueBudget = nil);
    /// Release the cached frame, encodings and budget reservations.
    destructor Destroy; override;
    /// Invalidate the current tile base and release retained data.
    procedure Reset;
    /// Update the tile cache for a source frame, using damage metadata only when its base matches.
    function Update(const Frame: TLdFrame; const Encoder: ILdEncoder;
      out Snapshot: TLdTileSnapshot): TLdStatus; overload;
    /// Update the tile cache for a source frame, using damage metadata only when its base matches.
    function Update(const Frame: TLdFrame; const Encoder: ILdEncoder;
      const Damage: TLdFrameDamage; out Snapshot: TLdTileSnapshot): TLdStatus; overload;
    /// Layout-aware update. Use BuildDelta for this path; the legacy snapshot
    // API above continues to use the original single-surface tile strategy.
    function UpdateLayout(const Frame: TLdFrame; const Encoder: ILdEncoder;
      const Damage: TLdFrameDamage; const Layout: TLdDisplayLayout): TLdStatus;
    /// Build a bounded delta against any base in the current generation.
    function BuildDelta(const Encoder: ILdEncoder; BaseSequence: QWord;
      MaxBytes: Integer; out Delta: TLdEncodedUpdate): TLdStatus;
    /// Fixed tile edge; dense display changes may be encoded as one region.
    property TileSize: Integer read fTileSize;
    /// Return cache retention and budget statistics.
    property Stats: TLdTileCacheStats read fStats;
  end;

/// Reuse the newest encoding of each tile changed after BaseSequence. All
// patches describe Snapshot.Sequence, even if their pixels were encoded earlier.
// lsAgain: the consumer is up to date; lsFull: a complete image is required.
function TileDelta(const Snapshot: TLdTileSnapshot; BaseSequence: QWord;
  MaxBytes: Integer; out Delta: TLdEncodedUpdate): TLdStatus;

implementation

uses
  SysUtils,
  Math;

constructor TLdTileCache.Create(TileSize: Integer; const Budget: ILdQueueBudget);
begin
  inherited Create;
  if (TileSize < 64) or (TileSize > 1024) then
    raise ELazDesk.Create('Tile size must be between 64 and 1024');
  fRequestedSize := TileSize;
  fBudget := Budget;
end;

destructor TLdTileCache.Destroy;
begin
  Reset;
  inherited Destroy;
end;

function TLdTileCache.Retain(Bytes: QWord): Boolean;
begin
  if fBudget <> nil then
    if Bytes > fStats.RetainedBytes then
    begin
      if not fBudget.Reserve(Bytes - fStats.RetainedBytes) then
      begin
        Inc(fStats.BudgetDrops);
        Exit(False);
      end;
    end
    else if Bytes < fStats.RetainedBytes then
      fBudget.Release(fStats.RetainedBytes - Bytes);
  fStats.RetainedBytes := Bytes;
  if Bytes > fStats.PeakBytes then
    fStats.PeakBytes := Bytes;
  Result := True;
end;

procedure TLdTileCache.Reset;
begin
  fPrevious := Default(TLdFrame);
  fSnapshot := Default(TLdTileSnapshot);
  fRects := nil;
  fGroups := nil;
  fMultiLayout := Default(TLdDisplayLayout);
  fTileSize := 0;
  fStats.PartitionGroups := 0;
  fStats.GridTiles := 0;
  Retain(0);
end;

procedure TLdTileCache.NewBaseline(const Frame: TLdFrame);
var
  X, Y, I, NX, NY: Integer;
begin
  Reset;
  fSnapshot.Baseline := Frame.Info.Sequence;
  fSnapshot.Sequence := Frame.Info.Sequence;
  fSnapshot.TimeMs := Frame.Info.TimeMs;
  // With no budget for a base, every older consumer needs a full image.
  // Never claim that missing tiles mean unchanged pixels.
  if not Retain(Length(Frame.Pixels)) then
    Exit;
  fTileSize := fRequestedSize;
  NX := (Frame.Info.Width + fTileSize - 1) div fTileSize;
  NY := (Frame.Info.Height + fTileSize - 1) div fTileSize;
  SetLength(fRects, NX * NY);
  SetLength(fSnapshot.Tiles, Length(fRects));
  fStats.GridTiles := Length(fRects);
  I := 0;
  for Y := 0 to NY - 1 do
    for X := 0 to NX - 1 do
    begin
      fRects[I].X := X * fTileSize;
      fRects[I].Y := Y * fTileSize;
      fRects[I].W := Min(fTileSize, Frame.Info.Width - fRects[I].X);
      fRects[I].H := Min(fTileSize, Frame.Info.Height - fRects[I].Y);
      Inc(I);
    end;
  fPrevious := Frame;
end;

function TLdTileCache.Update(const Frame: TLdFrame; const Encoder: ILdEncoder;
  out Snapshot: TLdTileSnapshot): TLdStatus;
begin
  Result := Update(Frame, Encoder, Default(TLdFrameDamage), Snapshot);
end;

function TLdTileCache.Update(const Frame: TLdFrame; const Encoder: ILdEncoder;
  const Damage: TLdFrameDamage; out Snapshot: TLdTileSnapshot): TLdStatus;
var
  I, Y, N, B, Offset: Integer;
  Changed: TLdRects;
  Indices: array of Integer;
  Encoded: TLdEncodedPatches;
  Work: TLdVersionedTiles;
  R: TLdRect;
  Total: Int64;
  Hint: Boolean;
begin
  Snapshot := Default(TLdTileSnapshot);
  if Length(fGroups) <> 0 then Reset;
  if (Encoder = nil) or (Encoder.Codec = lcH264) or
     not ValidFrame(Frame) or (Frame.Info.Sequence = 0) or
     (Frame.Info.Sequence <= fSnapshot.Sequence) then
    Exit(lsInvalid);
  if not ValidFrame(fPrevious) or (fCodec <> Encoder.Codec) or
     (Frame.Info.Width <> fPrevious.Info.Width) or
     (Frame.Info.Height <> fPrevious.Info.Height) or
     (Frame.Info.Stride <> fPrevious.Info.Stride) or
     (Frame.Info.Format <> fPrevious.Info.Format) then
  begin
    NewBaseline(Frame);
    fCodec := Encoder.Codec;
    Snapshot := fSnapshot;
    Exit(lsOk);
  end;

  // Same immutable allocation and geometry: no pixel scan or tile encoding.
  if Pointer(Frame.Pixels) = Pointer(fPrevious.Pixels) then
  begin
    fSnapshot.Sequence := Frame.Info.Sequence;
    fSnapshot.TimeMs := Frame.Info.TimeMs;
    fPrevious := Frame;
    Snapshot := fSnapshot;
    Exit(lsOk);
  end;
  Hint := ValidDamage(Damage, Frame.Info) and (Damage.BaseSequence = fPrevious.Info.Sequence);
  B := BytesPerPixel(Frame.Info.Format);
  N := 0;
  if Hint and (Damage.Kind = dkUnchanged) then
  begin
    Inc(fStats.SkippedByDamage,Length(fRects));
    fPrevious := Frame;
    fSnapshot.Sequence := Frame.Info.Sequence;
    fSnapshot.TimeMs := Frame.Info.TimeMs;
    Snapshot := fSnapshot;
    Exit(lsOk);
  end;
  SetLength(Changed, Min(Length(fRects), LDMaxPatches+1));
  SetLength(Indices, Length(Changed));
  for I := 0 to High(fRects) do
  begin
    R := fRects[I];
    if Hint and not DamageTouches(Damage, R) then
    begin
      Inc(fStats.SkippedByDamage);
      Continue;
    end;
    Inc(fStats.ScannedTiles);
    for Y := 0 to R.H - 1 do
    begin
      Offset := 1 + (R.Y + Y) * Frame.Info.Stride + R.X * B;
      if not CompareMem(@Frame.Pixels[Offset], @fPrevious.Pixels[Offset], R.W * B) then
      begin
        Changed[N] := R;
        Indices[N] := I;
        Inc(N);
        Break;
      end;
    end;
    if (N > LDMaxPatches) or (N * 2 >= Length(fRects)) then Break;
  end;
  if N <> 0 then
  begin
    // Keep the wire bound separate from the grid. An expensive all-screen
    // change or too many patches starts a new common baseline.
    if (N > LDMaxPatches) or (N * 2 >= Length(fRects)) then
    begin
      Inc(fStats.DenseFallbacks);
      NewBaseline(Frame);
      fCodec := Encoder.Codec;
      Snapshot := fSnapshot;
      Exit(lsOk);
    end;
    SetLength(Changed, N);
    Result := EncodeFrameRegions(Encoder, Frame, Changed, Encoded);
    if Result <> lsOk then
      Exit;
    Inc(fStats.EncodedTiles,N);
    // Dynamic arrays are shared by assignment. Copy before writing so older
    // snapshots retained by a consumer cannot be silently modified.
    Work := Copy(fSnapshot.Tiles, 0, Length(fSnapshot.Tiles));
    for I := 0 to N - 1 do
    begin
      Work[Indices[I]].Version := Frame.Info.Sequence;
      Work[Indices[I]].Patch := Encoded[I];
    end;
    Total := 0;
    for I := 0 to High(Work) do
      Inc(Total, Length(Work[I].Patch.Encoded.Data));
    if (Total > LDMaxEncodedBytes) or not Retain(QWord(Total) + QWord(Length(Frame.Pixels))) then
    begin
      NewBaseline(Frame);
      fCodec := Encoder.Codec;
      Snapshot := fSnapshot;
      Exit(lsOk);
    end;
    fSnapshot.Tiles := Work;
  end;
  fSnapshot.Sequence := Frame.Info.Sequence;
  fSnapshot.TimeMs := Frame.Info.TimeMs;
  fPrevious := Frame;
  Snapshot := fSnapshot;
  Result := lsOk;
end;

// Split the transmitted surface into disjoint monitor rectangles and, for
// staggered layouts, the uncovered rectangles too. Never ignore gap pixels.
// Cloned/overlapping outputs, opaque layouts or pathological partitions use
// the original global grid instead. No protocol or viewer change is needed.
function TLdTileCache.BeginMulti(const Frame: TLdFrame;
  const Layout: TLdDisplayLayout): Boolean;
var
  Areas, Gaps, Remain: TLdRects;
  I, J, X, Y, N, Count: Integer;
  A, R, Hit: TLdRect;
  procedure AddGap(AX, AY, AW, AH: Integer);
  var K: Integer;
  begin
    if (AW <= 0) or (AH <= 0) then Exit;
    K := Length(Remain);
    SetLength(Remain,K+1);
    Remain[K].X := AX;
    Remain[K].Y := AY;
    Remain[K].W := AW;
    Remain[K].H := AH;
  end;
begin
  Result := False;
  if (Length(Layout.Items) < 2) or not ValidDisplayLayout(Layout) or
    (Layout.Width <> Frame.Info.Width) or (Layout.Height <> Frame.Info.Height) then Exit;
  SetLength(Areas,Length(Layout.Items));
  SetLength(Gaps,1);
  Gaps[0].W := Frame.Info.Width;
  Gaps[0].H := Frame.Info.Height;
  for I := 0 to High(Areas) do
  begin
    if not DisplayArea(Layout,I,A) then Exit;
    for J := 0 to I-1 do
      if IntersectArea(A,Areas[J],Hit) then Exit;
    Areas[I] := A;
    Remain := nil;
    for J := 0 to High(Gaps) do
    begin
      R := Gaps[J];
      if not IntersectArea(A,R,Hit) then
        AddGap(R.X,R.Y,R.W,R.H)
      else
      begin
        AddGap(R.X,R.Y,R.W,Hit.Y-R.Y);
        AddGap(R.X,Hit.Y+Hit.H,R.W,R.Y+R.H-Hit.Y-Hit.H);
        AddGap(R.X,Hit.Y,Hit.X-R.X,Hit.H);
        AddGap(Hit.X+Hit.W,Hit.Y,R.X+R.W-Hit.X-Hit.W,Hit.H);
      end;
    end;
    if Length(Remain)+Length(Areas)>LDMaxPatches then Exit;
    Gaps := Remain;
  end;
  N := Length(Areas);
  SetLength(Areas,N+Length(Gaps));
  for I := 0 to High(Gaps) do Areas[N+I] := Gaps[I];
  Count := 0;
  for A in Areas do
  begin
    Inc(Count,((A.W+fRequestedSize-1) div fRequestedSize)*
      ((A.H+fRequestedSize-1) div fRequestedSize));
    if Count>32768 then Exit; // bound metadata even for narrow/irregular outputs
  end;

  Reset;
  if not Retain(Length(Frame.Pixels)) then Exit;
  fTileSize := fRequestedSize;
  fMultiLayout := Layout;
  fMultiLayout.Items := Copy(Layout.Items);
  SetLength(fGroups,Length(Areas));
  SetLength(fRects,Count);
  SetLength(fSnapshot.Tiles,Count);
  fStats.PartitionGroups := Length(Areas);
  fStats.GridTiles := Count;
  N := 0;
  for I := 0 to High(Areas) do
  begin
    A := Areas[I];
    fGroups[I].Area := A;
    fGroups[I].First := N;
    Y := A.Y;
    while Y < A.Y+A.H do
    begin
      X := A.X;
      while X < A.X+A.W do
      begin
        fRects[N].X := X;
        fRects[N].Y := Y;
        fRects[N].W := Min(fTileSize,A.X+A.W-X);
        fRects[N].H := Min(fTileSize,A.Y+A.H-Y);
        Inc(N);
        Inc(X,fTileSize);
      end;
      Inc(Y,fTileSize);
    end;
    fGroups[I].Count := N-fGroups[I].First;
  end;
  fSnapshot.Baseline := Frame.Info.Sequence;
  fSnapshot.Sequence := Frame.Info.Sequence;
  fSnapshot.TimeMs := Frame.Info.TimeMs;
  fPrevious := Frame;
  Result := True;
end;

function TLdTileCache.UpdateMulti(const Frame: TLdFrame;
  const Damage: TLdFrameDamage): TLdStatus;
var
  G, I, Y, Offset, B: Integer;
  R: TLdRect;
  Hint, Changed, GroupChanged: Boolean;
  Bytes: QWord;
begin
  // Only versions and invalidated encoded entries change here. A dense
  // display does NOT invalidate other displays or any peer's reference.
  Hint := ValidDamage(Damage,Frame.Info) and
    (Damage.BaseSequence = fPrevious.Info.Sequence);
  if Pointer(Frame.Pixels) <> Pointer(fPrevious.Pixels) then
  begin
    if Hint and (Damage.Kind=dkUnchanged) then
      Inc(fStats.SkippedByDamage,Length(fRects))
    else
    begin
      B := BytesPerPixel(Frame.Info.Format);
      Bytes := fStats.RetainedBytes;
      for G := 0 to High(fGroups) do
      begin
        if Hint and not DamageTouches(Damage,fGroups[G].Area) then
        begin
          Inc(fStats.SkippedByDamage,fGroups[G].Count);
          Continue;
        end;
        GroupChanged := False;
        for I := fGroups[G].First to fGroups[G].First+fGroups[G].Count-1 do
        begin
          R := fRects[I];
          if Hint and not DamageTouches(Damage,R) then
          begin
            Inc(fStats.SkippedByDamage);
            Continue;
          end;
          Inc(fStats.ScannedTiles);
          Changed := False;
          for Y := 0 to R.H-1 do
          begin
            Offset := 1+(R.Y+Y)*Frame.Info.Stride+R.X*B;
            if not CompareMem(@Frame.Pixels[Offset],@fPrevious.Pixels[Offset],R.W*B) then
            begin
              Changed := True;
              Break;
            end;
          end;
          if not Changed then Continue;
          GroupChanged := True;
          fSnapshot.Tiles[I].Version := Frame.Info.Sequence;
          Dec(Bytes,Length(fSnapshot.Tiles[I].Patch.Encoded.Data));
          fSnapshot.Tiles[I].Patch := Default(TLdEncodedPatch);
        end;
        if GroupChanged then
        begin
          Dec(Bytes,Length(fGroups[G].Encoded.Encoded.Data));
          fGroups[G].Encoded := Default(TLdEncodedPatch);
        end;
      end;
      Retain(Bytes);
    end;
  end;
  fPrevious := Frame;
  fSnapshot.Sequence := Frame.Info.Sequence;
  fSnapshot.TimeMs := Frame.Info.TimeMs;
  Result := lsOk;
end;

function TLdTileCache.UpdateLayout(const Frame: TLdFrame;
  const Encoder: ILdEncoder; const Damage: TLdFrameDamage;
  const Layout: TLdDisplayLayout): TLdStatus;
var Dummy: TLdTileSnapshot;
begin
  if (Encoder=nil) or (Encoder.Codec=lcH264) or not ValidFrame(Frame) or
    (Frame.Info.Sequence=0) or (Frame.Info.Sequence<=fSnapshot.Sequence) then Exit(lsInvalid);
  if Length(fGroups)<>0 then
    if SameDisplayLayout(fMultiLayout,Layout) and (fCodec=Encoder.Codec) and
      (Frame.Info.Stride=fPrevious.Info.Stride) and (Frame.Info.Format=fPrevious.Info.Format) and
      (Frame.Info.Width=fPrevious.Info.Width) and (Frame.Info.Height=fPrevious.Info.Height) then
      Exit(UpdateMulti(Frame,Damage))
    else Reset;
  if BeginMulti(Frame,Layout) then
  begin
    fCodec := Encoder.Codec;
    Exit(lsOk);
  end;
  Result := Update(Frame,Encoder,Damage,Dummy);
end;

function TLdTileCache.BuildDelta(const Encoder: ILdEncoder; BaseSequence: QWord;
  MaxBytes: Integer; out Delta: TLdEncodedUpdate): TLdStatus;
begin
  if Length(fGroups)=0 then Exit(TileDelta(fSnapshot,BaseSequence,MaxBytes,Delta));
  Result := MultiDelta(Encoder,BaseSequence,MaxBytes,Delta);
end;

function TLdTileCache.MultiDelta(const Encoder: ILdEncoder; BaseSequence: QWord;
  MaxBytes: Integer; out Delta: TLdEncodedUpdate): TLdStatus;
type
  TPlan = record
    Count: Integer;
    Area: Int64;
    Bounds: TLdRect;
    Grouped: Boolean;
  end;
var
  Plan: array of TPlan;
  Keys, Missing: array of Integer;
  Regions: TLdRects;
  Encoded: TLdEncodedPatches;
  Work: TLdEncodedUpdate;
  G,I,J,K,N,M,Best,Count: Integer;
  Area, GroupArea, Extra, BestExtra, Total: Int64;
  Bytes: QWord;
  Patch: TLdEncodedPatch;
  R: TLdRect;
  procedure IncludeTile(var P: TPlan; const Tile: TLdRect);
  var Right, Bottom: Integer;
  begin
    if P.Count=0 then P.Bounds := Tile
    else
    begin
      Right := Max(P.Bounds.X+P.Bounds.W,Tile.X+Tile.W);
      Bottom := Max(P.Bounds.Y+P.Bounds.H,Tile.Y+Tile.H);
      P.Bounds.X := Min(P.Bounds.X,Tile.X);
      P.Bounds.Y := Min(P.Bounds.Y,Tile.Y);
      P.Bounds.W := Right-P.Bounds.X;
      P.Bounds.H := Bottom-P.Bounds.Y;
    end;
    Inc(P.Count);
    Inc(P.Area,Int64(Tile.W)*Tile.H);
  end;
  function RectArea(const Value: TLdRect): Int64;
  begin
    Result := Int64(Value.W)*Value.H;
  end;
  function SameRect(const A,B: TLdRect): Boolean;
  begin
    Result := (A.X=B.X) and (A.Y=B.Y) and (A.W=B.W) and (A.H=B.H);
  end;
  procedure Add(Key: Integer; const R: TLdRect; const Cached: TLdEncodedPatch);
  begin
    Keys[N] := Key;
    Work.Patches[N] := Cached;
    if Cached.Encoded.Data='' then
    begin
      Missing[M] := N;
      Regions[M] := R;
      Inc(M);
    end
    else if Key<0 then Inc(fStats.GroupedRegionsReused);
    Inc(N);
  end;
begin
  Delta := Default(TLdEncodedUpdate);
  if (Encoder=nil) or (Encoder.Codec<>fCodec) or (BaseSequence=0) or
    (BaseSequence>fSnapshot.Sequence) or (MaxBytes<64) then Exit(lsInvalid);
  if BaseSequence<fSnapshot.Baseline then Exit(lsFull);
  SetLength(Plan,Length(fGroups));
  Count := 0;
  Area := 0;
  for G := 0 to High(fGroups) do
  begin
    for I := fGroups[G].First to fGroups[G].First+fGroups[G].Count-1 do
      if fSnapshot.Tiles[I].Version>BaseSequence then
        IncludeTile(Plan[G],fRects[I]);
    GroupArea := RectArea(fGroups[G].Area);
    // Dense on THIS display, or a nearly solid rectangle (e.g. a moving
    // window). A bounding patch never encodes outside the partition.
    Plan[G].Grouped := (Plan[G].Count>1) and
      ((Plan[G].Area*2>=GroupArea) or
       (RectArea(Plan[G].Bounds)*4<=Plan[G].Area*5));
    if Plan[G].Grouped then
    begin
      Inc(Count);
      Inc(Area,RectArea(Plan[G].Bounds));
    end
    else
    begin
      Inc(Count,Plan[G].Count);
      Inc(Area,Plan[G].Area);
    end;
  end;
  if Count=0 then Exit(lsAgain);
  // Coalesce more groups if sparse updates accumulated while a slow peer
  // was behind. Choose the fewest additional pixels per patch eliminated.
  while Count>LDMaxPatches do
  begin
    Best := -1;
    BestExtra := 0;
    for G := 0 to High(Plan) do
      if not Plan[G].Grouped and (Plan[G].Count>1) then
      begin
        Extra := RectArea(Plan[G].Bounds)-Plan[G].Area;
        if Best<0 then
        begin
          Best := G;
          BestExtra := Extra;
        end
        else if Extra*(Plan[Best].Count-1)<BestExtra*(Plan[G].Count-1) then
        begin
          Best := G;
          BestExtra := Extra;
        end;
      end;
    if Best<0 then Break;
    Plan[Best].Grouped := True;
    Dec(Count,Plan[Best].Count-1);
    Inc(Area,BestExtra);
  end;
  if (Count>LDMaxPatches) or (Area>=Int64(fPrevious.Info.Width)*fPrevious.Info.Height) then
  begin
    Inc(fStats.MultiScreenFullFallbacks);
    Exit(lsFull);
  end;
  SetLength(Keys,Count);
  SetLength(Missing,Count);
  SetLength(Regions,Count);
  SetLength(Work.Patches,Count);
  N := 0;
  M := 0;
  for G := 0 to High(fGroups) do
    if Plan[G].Grouped then
    begin
      R := Plan[G].Bounds;
      Patch := fGroups[G].Encoded;
      if not SameRect(R,Patch.Area) then Patch := Default(TLdEncodedPatch);
      Add(-1-G,R,Patch);
    end
    else
      for I := fGroups[G].First to fGroups[G].First+fGroups[G].Count-1 do
        if fSnapshot.Tiles[I].Version>BaseSequence then
          Add(I,fRects[I],fSnapshot.Tiles[I].Patch);
  if M<>0 then
  begin
    SetLength(Regions,M);
    Result := EncodeFrameRegions(Encoder,fPrevious,Regions,Encoded);
    if Result<>lsOk then Exit;
    // Cache lazily, by exact region; subsequent peers and newer sequences
    // can reuse these encodings until any of their pixels changes.
    for J := 0 to M-1 do
    begin
      I := Missing[J];
      K := Keys[I];
      Patch := Encoded[J];
      Work.Patches[I] := Patch;
      if K<0 then Inc(fStats.GroupedRegionsEncoded) else Inc(fStats.EncodedTiles);
      Bytes := fStats.RetainedBytes+QWord(Length(Patch.Encoded.Data));
      // One grouped rectangle per partition, even if peers request
      // different bounding boxes. Replace, never accumulate old regions.
      if K<0 then Dec(Bytes,Length(fGroups[-1-K].Encoded.Encoded.Data));
      if (Bytes<=QWord(Length(fPrevious.Pixels))+LDMaxEncodedBytes) and Retain(Bytes) then
        if K<0 then fGroups[-1-K].Encoded := Patch
        else fSnapshot.Tiles[K].Patch := Patch;
    end;
  end;
  Total := 28;
  for I := 0 to High(Work.Patches) do
  begin
    Inc(Total,55+Int64(Length(Work.Patches[I].Encoded.Data)));
    if Total>MaxBytes then
    begin
      Inc(fStats.MultiScreenFullFallbacks);
      Exit(lsFull);
    end;
    Work.Patches[I].Encoded.Info.Sequence := fSnapshot.Sequence;
    Work.Patches[I].Encoded.Info.TimeMs := fSnapshot.TimeMs;
  end;
  Work.BaseSequence := BaseSequence;
  Work.Sequence := fSnapshot.Sequence;
  Work.TimeMs := fSnapshot.TimeMs;
  Inc(fStats.MultiScreenDeltaCandidates);
  Delta := Work;
  Result := lsOk;
end;

function TileDelta(const Snapshot: TLdTileSnapshot; BaseSequence: QWord;
  MaxBytes: Integer; out Delta: TLdEncodedUpdate): TLdStatus;
var
  I, N: Integer;
  Total: Int64;
  Work: TLdEncodedUpdate;
begin
  Delta := Default(TLdEncodedUpdate);
  if (Snapshot.Baseline = 0) or (Snapshot.Sequence < Snapshot.Baseline) or
     (BaseSequence > Snapshot.Sequence) or (MaxBytes < 64) then
    Exit(lsInvalid);
  if BaseSequence < Snapshot.Baseline then
    Exit(lsFull);
  Total := 28;
  N := 0;
  SetLength(Work.Patches, Min(LDMaxPatches,Length(Snapshot.Tiles)));
  for I := 0 to High(Snapshot.Tiles) do
    if Snapshot.Tiles[I].Version > BaseSequence then
    begin
      Inc(Total, 55 + Int64(Length(Snapshot.Tiles[I].Patch.Encoded.Data)));
      if (Total > MaxBytes) or (N >= LDMaxPatches) then
        Exit(lsFull);
      Work.Patches[N] := Snapshot.Tiles[I].Patch;
      Work.Patches[N].Encoded.Info.Sequence := Snapshot.Sequence;
      Work.Patches[N].Encoded.Info.TimeMs := Snapshot.TimeMs;
      Inc(N);
    end;
  if N = 0 then
    Exit(lsAgain);
  SetLength(Work.Patches, N);
  Work.BaseSequence := BaseSequence;
  Work.Sequence := Snapshot.Sequence;
  Work.TimeMs := Snapshot.TimeMs;
  Delta := Work;
  Result := lsOk;
end;

end.

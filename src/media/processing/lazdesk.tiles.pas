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
    GroupedRegionsEncoded, GroupedRegionsReused, DeltaCandidates,
      FullFallbacks, ScrolledImages: QWord;
    PartitionGroups, GridTiles: Integer; // current gauges; groups include gaps
  end;

  /// One tile of the grid and the sequence at which its pixels last changed.
  TLdVersionedTile = record
    Area: TLdRect;
    Version: QWord;
    Encoded: TLdEncodedPatch; // empty until a viewer needs it
  end;

  /// Disjoint part of the surface: a display, or an area outside all of them.
  TLdTileGroup = record
    Area: TLdRect;
    First, Count: Integer;
    Encoded: TLdEncodedPatch;
  end;

  /// The latest change, when most of it is a copy of the image before it.
  TLdTileScroll = record
    Since, Sequence: QWord; // usable from any image in [Since, Sequence)
    Moves: TLdMoves;
    Rest: TLdRects;
    Encoded: TLdEncodedPatches; // empty until a viewer needs it
    Bytes: QWord;
  end;

  /// Owner-thread only, one cache per source/codec/quality. Call Reset after
  // changing encoder parameters. No transport, client or protocol dependency.
  // Update only records what changed; BuildDelta encodes what a viewer lacks.
  TLdTileCache = class
  private
    fTileSize, fRequestedSize: Integer;
    fPrevious: TLdFrame;
    fCodec: TLdCodec;
    fBaseline: QWord; // first sequence of this generation
    fTiles: array of TLdVersionedTile;
    fGroups: array of TLdTileGroup;
    fLayout: TLdDisplayLayout;
    fChangedAt: QWord; // last image different from the one before it
    fScroll: TLdTileScroll;
    fScrolling: Boolean;
    fScrollFailures: Integer; // in a row
    fBudget: ILdQueueBudget;
    fStats: TLdTileCacheStats;
    procedure Rebase(const Frame: TLdFrame; const Layout: TLdDisplayLayout);
    procedure Compare(const Frame: TLdFrame; const Damage: TLdFrameDamage);
    procedure DetectScroll(const Frame: TLdFrame; Since: QWord);
    function ScrollDelta(const Encoder: ILdEncoder; MaxBytes: Integer;
      out Delta: TLdEncodedUpdate): TLdStatus;
    function Retain(Bytes: QWord): Boolean;
  public
    /// Create a tile cache with a requested 64..1024 pixel tile size and optional budget.
    constructor Create(TileSize: Integer = 256; const Budget: ILdQueueBudget = nil);
    /// Release the cached frame, encodings and budget reservations.
    destructor Destroy; override;
    /// Invalidate the current tile base and release retained data.
    procedure Reset;
    /// Record the changes of a source frame. Damage metadata is used only when
    // its base matches. A new geometry, layout or codec starts a new baseline.
    function Update(const Frame: TLdFrame; const Encoder: ILdEncoder;
      const Damage: TLdFrameDamage; const Layout: TLdDisplayLayout): TLdStatus;
    /// Build a bounded delta against any base in the current generation.
    // lsAgain: the viewer is up to date; lsFull: send a complete image. Changes
    // covering MaxAreaPercent of the surface are refused before any encoding.
    function BuildDelta(const Encoder: ILdEncoder; BaseSequence: QWord;
      MaxBytes: Integer; out Delta: TLdEncodedUpdate;
      MaxAreaPercent: Integer = 100): TLdStatus;
    /// Fixed tile edge; dense display changes may be encoded as one region.
    property TileSize: Integer read fTileSize;
    /// Describe vertical scrolling as moves in the deltas (False by default).
    property Scrolling: Boolean read fScrolling write fScrolling;
    /// Return cache retention and budget statistics.
    property Stats: TLdTileCacheStats read fStats;
  end;

implementation

uses
  SysUtils,
  Math,
  lazdesk.scroll;

const
  MaxGridTiles = 32768; // bound of the metadata
  MinScrollTiles = 4;   // smaller changes are cheap to encode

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
  fBaseline := 0;
  fChangedAt := 0;
  fScroll := Default(TLdTileScroll);
  fTiles := nil;
  fGroups := nil;
  fLayout := Default(TLdDisplayLayout);
  fTileSize := 0;
  fStats.PartitionGroups := 0;
  fStats.GridTiles := 0;
  Retain(0);
end;

// Split the transmitted surface into disjoint monitor rectangles and, for
// staggered layouts, the uncovered rectangles too. Never ignore gap pixels.
// Cloned/overlapping outputs, opaque layouts and pathological partitions are
// one single area.
function PartitionSurface(const Layout: TLdDisplayLayout; W, H: Integer): TLdRects;
var
  Areas, Gaps, Remain: TLdRects;
  I, J, N: Integer;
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
  SetLength(Result,1);
  Result[0].X := 0;
  Result[0].Y := 0;
  Result[0].W := W;
  Result[0].H := H;
  if (Length(Layout.Items) < 2) or not ValidDisplayLayout(Layout) or
    (Layout.Width <> W) or (Layout.Height <> H) then Exit;
  SetLength(Areas,Length(Layout.Items));
  Gaps := Copy(Result);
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
  Result := Areas;
end;

function GridCount(const Areas: TLdRects; TileSize: Integer): Integer;
var A: TLdRect;
begin
  Result := 0;
  for A in Areas do
    Inc(Result,((A.W+TileSize-1) div TileSize)*((A.H+TileSize-1) div TileSize));
end;

procedure TLdTileCache.Rebase(const Frame: TLdFrame; const Layout: TLdDisplayLayout);
var
  Areas: TLdRects;
  A: TLdRect;
  I, N, X, Y: Integer;
begin
  Reset;
  fBaseline := Frame.Info.Sequence;
  fChangedAt := fBaseline;
  // With no budget for a base, every older consumer needs a full image.
  // Never claim that missing tiles mean unchanged pixels.
  if not Retain(Length(Frame.Pixels)) then Exit;
  fTileSize := fRequestedSize;
  fLayout := Layout;
  fLayout.Items := Copy(Layout.Items);
  Areas := PartitionSurface(Layout,Frame.Info.Width,Frame.Info.Height);
  if GridCount(Areas,fTileSize) > MaxGridTiles then // narrow/irregular outputs
    Areas := PartitionSurface(Default(TLdDisplayLayout),Frame.Info.Width,Frame.Info.Height);
  SetLength(fGroups,Length(Areas));
  SetLength(fTiles,GridCount(Areas,fTileSize));
  fStats.PartitionGroups := Length(fGroups);
  fStats.GridTiles := Length(fTiles);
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
        fTiles[N].Area.X := X;
        fTiles[N].Area.Y := Y;
        fTiles[N].Area.W := Min(fTileSize,A.X+A.W-X);
        fTiles[N].Area.H := Min(fTileSize,A.Y+A.H-Y);
        Inc(N);
        Inc(X,fTileSize);
      end;
      Inc(Y,fTileSize);
    end;
    fGroups[I].Count := N-fGroups[I].First;
  end;
  fPrevious := Frame;
end;

procedure TLdTileCache.Compare(const Frame: TLdFrame; const Damage: TLdFrameDamage);
var
  G, I, Count: Integer;
  Hint, GroupChanged: Boolean;
  Bytes, Since: QWord;
  function Changed(const R: TLdRect): Boolean;
  var Y, Offset, RowBytes: Integer;
  begin
    RowBytes := R.W*BytesPerPixel(Frame.Info.Format);
    Offset := 1+R.Y*Frame.Info.Stride+R.X*BytesPerPixel(Frame.Info.Format);
    for Y := 1 to R.H do
    begin
      if not SamePixels(@Frame.Pixels[Offset],@fPrevious.Pixels[Offset],RowBytes) then
        Exit(True);
      Inc(Offset,Frame.Info.Stride);
    end;
    Result := False;
  end;
begin
  // Same immutable allocation: no pixel scan.
  if Pointer(Frame.Pixels) = Pointer(fPrevious.Pixels) then Exit;
  Hint := ValidDamage(Damage,Frame.Info) and
    (Damage.BaseSequence = fPrevious.Info.Sequence);
  if Hint and (Damage.Kind=dkUnchanged) then
  begin
    Inc(fStats.SkippedByDamage,Length(fTiles));
    Exit;
  end;
  // Only versions and invalidated encoded entries change here. A dense
  // display does NOT invalidate other displays or any viewer's reference.
  Bytes := fStats.RetainedBytes;
  Count := 0;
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
      if Hint and not DamageTouches(Damage,fTiles[I].Area) then
      begin
        Inc(fStats.SkippedByDamage);
        Continue;
      end;
      Inc(fStats.ScannedTiles);
      if not Changed(fTiles[I].Area) then Continue;
      GroupChanged := True;
      Inc(Count);
      fTiles[I].Version := Frame.Info.Sequence;
      Dec(Bytes,Length(fTiles[I].Encoded.Encoded.Data));
      fTiles[I].Encoded := Default(TLdEncodedPatch);
    end;
    if GroupChanged then
    begin
      Dec(Bytes,Length(fGroups[G].Encoded.Encoded.Data));
      fGroups[G].Encoded := Default(TLdEncodedPatch);
    end;
  end;
  if Count > 0 then
  begin
    Since := fChangedAt;
    fChangedAt := Frame.Info.Sequence;
    Dec(Bytes,fScroll.Bytes);
    fScroll := Default(TLdTileScroll);
    if fScrolling and (Count >= MinScrollTiles) then DetectScroll(Frame,Since);
  end;
  Retain(Bytes);
end;

procedure TLdTileCache.DetectScroll(const Frame: TLdFrame; Since: QWord);
var
  Columns: TLdRects;
  G, I, J, N, Across, First: Integer;
begin
  // One rectangle per tile column of each display, around its changed tiles.
  N := 0;
  for G := 0 to High(fGroups) do
    Inc(N,(fGroups[G].Area.W+fTileSize-1) div fTileSize);
  SetLength(Columns,N);
  First := 0;
  for G := 0 to High(fGroups) do
  begin
    Across := (fGroups[G].Area.W+fTileSize-1) div fTileSize;
    for I := 0 to fGroups[G].Count-1 do
      with fTiles[fGroups[G].First+I] do
      begin
        if Version <> Frame.Info.Sequence then Continue;
        J := First+I mod Across;
        if Columns[J].H = 0 then Columns[J] := Area
        else Columns[J].H := Area.Y+Area.H-Columns[J].Y;
      end;
    Inc(First,Across);
  end;
  N := 0;
  for J := 0 to High(Columns) do
    if Columns[J].H > 0 then
    begin
      Columns[N] := Columns[J];
      Inc(N);
    end;
  SetLength(Columns,N);
  if not FindScroll(fPrevious,Frame,Columns,fScrollFailures,fScroll.Moves,fScroll.Rest) then
  begin
    fScrollFailures := (fScrollFailures+1) and $FFFF;
    Exit;
  end;
  fScrollFailures := 0;
  fScroll.Since := Since;
  fScroll.Sequence := Frame.Info.Sequence;
  Inc(fStats.ScrolledImages);
end;

function TLdTileCache.ScrollDelta(const Encoder: ILdEncoder; MaxBytes: Integer;
  out Delta: TLdEncodedUpdate): TLdStatus;
var
  Work: TLdEncodedUpdate;
  I: Integer;
  Bytes: QWord;
begin
  Delta := Default(TLdEncodedUpdate);
  Work := Default(TLdEncodedUpdate);
  Work.Moves := fScroll.Moves;
  Work.Patches := Copy(fScroll.Encoded);
  if Length(Work.Patches) <> Length(fScroll.Rest) then
  begin
    Result := EncodeFrameRegions(Encoder,fPrevious,fScroll.Rest,Work.Patches);
    if Result <> lsOk then Exit;
    Inc(fStats.GroupedRegionsEncoded,Length(Work.Patches));
    Bytes := 0;
    for I := 0 to High(Work.Patches) do
      Inc(Bytes,Length(Work.Patches[I].Encoded.Data));
    if Retain(fStats.RetainedBytes+Bytes) then
    begin
      fScroll.Encoded := Copy(Work.Patches);
      fScroll.Bytes := Bytes;
    end;
  end;
  Bytes := 32+24*Length(Work.Moves);
  for I := 0 to High(Work.Patches) do
  begin
    Inc(Bytes,55+Length(Work.Patches[I].Encoded.Data));
    Work.Patches[I].Encoded.Info.Sequence := fPrevious.Info.Sequence;
    Work.Patches[I].Encoded.Info.TimeMs := fPrevious.Info.TimeMs;
  end;
  if Bytes > QWord(MaxBytes) then Exit(lsFull);
  Work.Sequence := fPrevious.Info.Sequence;
  Work.TimeMs := fPrevious.Info.TimeMs;
  Inc(fStats.DeltaCandidates);
  Delta := Work;
  Result := lsOk;
end;

function TLdTileCache.Update(const Frame: TLdFrame; const Encoder: ILdEncoder;
  const Damage: TLdFrameDamage; const Layout: TLdDisplayLayout): TLdStatus;
begin
  if (Encoder = nil) or (Encoder.Codec = lcH264) or not ValidFrame(Frame) or
    (Frame.Info.Sequence = 0) or (Frame.Info.Sequence <= fBaseline) or
    (Frame.Info.Sequence <= fPrevious.Info.Sequence) then
    Exit(lsInvalid);
  if (Length(fGroups) = 0) or not SameDisplayLayout(fLayout,Layout) or
    (fCodec <> Encoder.Codec) or
    (Frame.Info.Width <> fPrevious.Info.Width) or
    (Frame.Info.Height <> fPrevious.Info.Height) or
    (Frame.Info.Stride <> fPrevious.Info.Stride) or
    (Frame.Info.Format <> fPrevious.Info.Format) then
    Rebase(Frame,Layout)
  else
  begin
    Compare(Frame,Damage);
    fPrevious := Frame;
  end;
  fCodec := Encoder.Codec;
  Result := lsOk;
end;

function TLdTileCache.BuildDelta(const Encoder: ILdEncoder; BaseSequence: QWord;
  MaxBytes: Integer; out Delta: TLdEncodedUpdate; MaxAreaPercent: Integer): TLdStatus;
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
  if (Encoder=nil) or (Encoder.Codec<>fCodec) or (fBaseline=0) or (BaseSequence=0) or
    (BaseSequence>Max(fBaseline,fPrevious.Info.Sequence)) or (MaxBytes<64) then Exit(lsInvalid);
  if BaseSequence<fBaseline then Exit(lsFull);
  // A viewer showing the image before the scroll only needs what it revealed.
  if (Length(fScroll.Moves)>0) and (BaseSequence>=fScroll.Since) and
    (BaseSequence<fScroll.Sequence) then
    if ScrollDelta(Encoder,MaxBytes,Delta)=lsOk then
    begin
      Delta.BaseSequence := BaseSequence;
      Exit(lsOk);
    end;
  SetLength(Plan,Length(fGroups));
  Count := 0;
  Area := 0;
  for G := 0 to High(fGroups) do
  begin
    for I := fGroups[G].First to fGroups[G].First+fGroups[G].Count-1 do
      if fTiles[I].Version>BaseSequence then
        IncludeTile(Plan[G],fTiles[I].Area);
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
  // JPEG size follows the encoded area. Nearly the whole surface costs as
  // much as a full image: do not encode it twice to find out.
  if (Count>LDMaxPatches) or
    (Area*100>=Int64(fPrevious.Info.Width)*fPrevious.Info.Height*MaxAreaPercent) then
  begin
    Inc(fStats.DenseFallbacks);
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
        if fTiles[I].Version>BaseSequence then
          Add(I,fTiles[I].Area,fTiles[I].Encoded);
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
        else fTiles[K].Encoded := Patch;
    end;
  end;
  Total := 28;
  for I := 0 to High(Work.Patches) do
  begin
    Inc(Total,55+Int64(Length(Work.Patches[I].Encoded.Data)));
    if Total>MaxBytes then
    begin
      Inc(fStats.FullFallbacks);
      Exit(lsFull);
    end;
    Work.Patches[I].Encoded.Info.Sequence := fPrevious.Info.Sequence;
    Work.Patches[I].Encoded.Info.TimeMs := fPrevious.Info.TimeMs;
  end;
  Work.BaseSequence := BaseSequence;
  Work.Sequence := fPrevious.Info.Sequence;
  Work.TimeMs := fPrevious.Info.TimeMs;
  Inc(fStats.DeltaCandidates);
  Delta := Work;
  Result := lsOk;
end;

end.

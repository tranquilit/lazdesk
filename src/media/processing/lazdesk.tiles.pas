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
    /// Fixed tile edge. Too many modified patches require a fresh baseline.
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
  fTileSize := 0;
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

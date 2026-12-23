unit lazdesk.processing;

{$mode objfpc}
{$H+}
{$pointermath on}

interface

uses
  SysUtils,
  lazdesk.core;

type
  /// Portable frame transformation interface.
  ILdProcessor = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A13}']
    /// Transform the input frame into the output frame without mutating shared source pixels.
    function Process(const Source: TLdFrame;
      out Dest: TLdFrame): TLdStatus;
  end;

  /// Service comparing two frames and identifying changed regions.
  ILdDamageDetector = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A14}']
    /// Compare frames and return changed regions or a status indicating a full frame is needed.
    function Compare(const Current, Previous: TLdFrame;
      out Regions: TLdRects): TLdStatus;
  end;

/// Convert a frame to the requested packed pixel format.
function ConvertFrame(const F: TLdFrame; Fmt: TLdPixelFormat; out Dest: TLdFrame): TLdStatus;
/// Copy a bounded rectangle into a separate frame.
function CropFrame(const F: TLdFrame; const R: TLdRect; out Dest: TLdFrame): TLdStatus;
/// Crop, nearest-neighbour resize and optional format conversion, one output allocation.
function TransformFrame(const F: TLdFrame; const R: TLdRect; W, H: Integer;
  Fmt: TLdPixelFormat; out Dest: TLdFrame): TLdStatus;
/// Write a transformed source rectangle into an existing destination rectangle.
// Nearest-neighbour mapping matches TransformFrame. Preserves other pixels and
// destination metadata; performs copy-on-write if the destination is shared.
function TransformFrameInto(const F: TLdFrame; const R: TLdRect;
  var Dest: TLdFrame; const Area: TLdRect): TLdStatus;
/// Create a processor which resizes frames to the configured target dimensions.
function CreateResize(W, H: Integer): ILdProcessor;
/// Create a software frame-damage detector with the requested tile size.
function CreateDamageDetector(TileSize: Integer = 128): ILdDamageDetector;
/// Transactional application of a patch. Base is unchanged on validation failure.
function ApplyPatch(var Base: TLdFrame; const R: TLdRect; const Patch: TLdFrame): TLdStatus;
/// Copy a rectangle inside a frame; both may overlap. Copy-on-write if shared.
function ApplyMove(var Base: TLdFrame; const M: TLdMove): TLdStatus;

implementation

type
  TLdResize = class(TInterfacedObject, ILdProcessor)
  private
    FW, FH: Integer;
  public
    constructor Create(W, H: Integer);
    function Process(const Source: TLdFrame; out Dest: TLdFrame): TLdStatus;
  end;

  TLdDamage = class(TInterfacedObject, ILdDamageDetector)
  private
    FTile: Integer;
  public
    constructor Create(N: Integer);
    function Compare(const Current, Previous: TLdFrame; out Regions: TLdRects): TLdStatus;
  end;

function ConvertFrame(const F: TLdFrame; Fmt: TLdPixelFormat; out Dest: TLdFrame): TLdStatus;
var
  S, D: PByte;
  I, N, SB, DB: Integer;
  R, G, B, A: Byte;
begin
  Dest := Default(TLdFrame);
  if not ValidFrame(F) then
    Exit(lsInvalid);
  if F.Info.Format = Fmt then
  begin
    Dest := F;
    Exit(lsOk);
  end;
  Dest := NewFrame(F.Info.Width, F.Info.Height, Fmt, F.Info.Sequence, F.Info.TimeMs);
  SB := BytesPerPixel(F.Info.Format);
  DB := BytesPerPixel(Fmt);
  S := Pointer(F.Pixels);
  D := Pointer(Dest.Pixels);
  N := F.Info.Width * F.Info.Height;
  for I := 1 to N do
  begin
    if F.Info.Format = pfRGB24 then
    begin
      R := S[0];
      G := S[1];
      B := S[2];
    end
    else
    begin
      B := S[0];
      G := S[1];
      R := S[2];
    end;
    A := 255;
    if F.Info.Format = pfBGRA32 then
      A := S[3];
    if Fmt = pfRGB24 then
    begin
      D[0] := R;
      D[1] := G;
      D[2] := B;
    end
    else
    begin
      D[0] := B;
      D[1] := G;
      D[2] := R;
    end;
    if DB = 4 then
    begin
      if Fmt = pfBGRA32 then
        D[3] := A
      else
        D[3] := 0;
    end;
    Inc(S, SB);
    Inc(D, DB);
  end;
  Result := lsOk;
end;

function CropFrame(const F: TLdFrame; const R: TLdRect; out Dest: TLdFrame): TLdStatus;
var
  Y, B: Integer;
begin
  Dest := Default(TLdFrame);
  if not ValidFrame(F) or not ValidRect(R, F.Info.Width, F.Info.Height) then
    Exit(lsInvalid);
  B := BytesPerPixel(F.Info.Format);
  Dest := NewFrame(R.W, R.H, F.Info.Format, F.Info.Sequence, F.Info.TimeMs);
  for Y := 0 to R.H - 1 do
    Move(F.Pixels[1 + (R.Y + Y) * F.Info.Stride + R.X * B], Dest.Pixels[1 + Y * Dest.Info.Stride],
      Dest.Info.Stride);
  Result := lsOk;
end;

function TransformFrameInto(const F: TLdFrame; const R: TLdRect;
  var Dest: TLdFrame; const Area: TLdRect): TLdStatus;
var
  X, Y, SY, SB, DB: Integer;
  Offsets: array of Integer;
  Row, S, D: PByte;
  Red, Green, Blue, Alpha: Byte;
  Source: TLdFrame;
begin
  if not ValidFrame(F) or not ValidFrame(Dest) or
    not ValidRect(R, F.Info.Width, F.Info.Height) or
    not ValidRect(Area, Dest.Info.Width, Dest.Info.Height) then
      Exit(lsInvalid);
  // Hold a source reference before detaching the destination. Also works when
  // the input and output are the same record or share the same pixel string.
  Source := F;
  SB := BytesPerPixel(Source.Info.Format);
  DB := BytesPerPixel(Dest.Info.Format);
  if (R.W = Area.W) and (R.H = Area.H) and (Source.Info.Format = Dest.Info.Format) then
  begin
    UniqueString(Dest.Pixels);
    for Y := 0 to Area.H - 1 do
      Move(Source.Pixels[1 + (R.Y + Y) * Source.Info.Stride + R.X * SB],
        Dest.Pixels[1 + (Area.Y + Y) * Dest.Info.Stride + Area.X * DB], Area.W * DB);
    Exit(lsOk);
  end;
  SetLength(Offsets, Area.W);
  for X := 0 to Area.W - 1 do
    Offsets[X] := (R.X + Int64(X) * R.W div Area.W) * SB;
  UniqueString(Dest.Pixels);
  for Y := 0 to Area.H - 1 do
  begin
    SY := R.Y + Int64(Y) * R.H div Area.H;
    Row := PByte(Pointer(Source.Pixels)) + SY * Source.Info.Stride;
    D := PByte(Pointer(Dest.Pixels)) + (Area.Y + Y) * Dest.Info.Stride + Area.X * DB;
    for X := 0 to Area.W - 1 do
    begin
      S := Row + Offsets[X];
      if Dest.Info.Format = Source.Info.Format then
        Move(S^, D^, SB)
      else
      begin
        if Source.Info.Format = pfRGB24 then
        begin
          Red := S[0];
          Green := S[1];
          Blue := S[2];
        end
        else
        begin
          Blue := S[0];
          Green := S[1];
          Red := S[2];
        end;
        Alpha := 255;
        if Source.Info.Format = pfBGRA32 then
          Alpha := S[3];
        if Dest.Info.Format = pfRGB24 then
        begin
          D[0] := Red;
          D[1] := Green;
          D[2] := Blue;
        end
        else
        begin
          D[0] := Blue;
          D[1] := Green;
          D[2] := Red;
        end;
        if DB = 4 then
          if Dest.Info.Format = pfBGRA32 then
            D[3] := Alpha
          else
            D[3] := 0;
      end;
      Inc(D, DB);
    end;
  end;
  Result := lsOk;
end;

function TransformFrame(const F: TLdFrame; const R: TLdRect; W, H: Integer;
  Fmt: TLdPixelFormat; out Dest: TLdFrame): TLdStatus;
var
  A: TLdRect;
begin
  Dest := Default(TLdFrame);
  if not ValidFrame(F) or not ValidRect(R, F.Info.Width, F.Info.Height) or
    (W < 1) or (H < 1) or (W > LDMaxSide) or (H > LDMaxSide) or
    (Int64(W) * H > LDMaxPixels) then
      Exit(lsInvalid);
  if (W = R.W) and (H = R.H) and (Fmt = F.Info.Format) then
  begin
    if (R.X = 0) and (R.Y = 0) and (W = F.Info.Width) and (H = F.Info.Height) then
    begin
      Dest := F;
      Exit(lsOk);
    end;
    Exit(CropFrame(F, R, Dest));
  end;
  Dest := NewFrame(W, H, Fmt, F.Info.Sequence, F.Info.TimeMs);
  A := Default(TLdRect);
  A.W := W;
  A.H := H;
  Result := TransformFrameInto(F, R, Dest, A);
end;

function ApplyPatch(var Base: TLdFrame; const R: TLdRect; const Patch: TLdFrame): TLdStatus;
var
  Y, B: Integer;
begin
  if not ValidFrame(Base) or not ValidFrame(Patch) or not ValidRect(R, Base.Info.Width,
    Base.Info.Height) or (Patch.Info.Width <> R.W) or (Patch.Info.Height <> R.H) or
    (Patch.Info.Format <> Base.Info.Format) then
    Exit(lsInvalid);
  UniqueString(Base.Pixels);
  B := BytesPerPixel(Base.Info.Format);
  for Y := 0 to R.H - 1 do
    Move(Patch.Pixels[1 + Y * Patch.Info.Stride], Base.Pixels[1 + (R.Y + Y) * Base.Info.Stride +
      R.X * B], Patch.Info.Stride);
  Base.Info.Sequence := Patch.Info.Sequence;
  Base.Info.TimeMs := Patch.Info.TimeMs;
  Result := lsOk;
end;

constructor TLdResize.Create(W, H: Integer);
begin
  inherited Create;
  if (W < 1) or (H < 1) or (W > LDMaxSide) or (H > LDMaxSide) or (Int64(W) * H > LDMaxPixels) then
    raise ELazDesk.Create('Resize dimensions');
  FW := W;
  FH := H;
end;

function TLdResize.Process(const Source: TLdFrame; out Dest: TLdFrame): TLdStatus;
var
  X, Y, SX, SY, B: Integer;
begin
  Dest := Default(TLdFrame);
  if not ValidFrame(Source) then
    Exit(lsInvalid);
  if (FW = Source.Info.Width) and (FH = Source.Info.Height) then
  begin
    Dest := Source;
    Exit(lsOk);
  end;
  Dest := NewFrame(FW, FH, Source.Info.Format, Source.Info.Sequence, Source.Info.TimeMs);
  B := BytesPerPixel(Source.Info.Format);
  for Y := 0 to FH - 1 do
  begin
    SY := Int64(Y) * Source.Info.Height div FH;
    for X := 0 to FW - 1 do
    begin
      SX := Int64(X) * Source.Info.Width div FW;
      Move(Source.Pixels[1 + SY * Source.Info.Stride + SX * B], Dest.Pixels[1 +
        Y * Dest.Info.Stride + X * B], B);
    end;
  end;
  Result := lsOk;
end;

constructor TLdDamage.Create(N: Integer);
begin
  inherited Create;
  if (N < 16) or (N > 1024) then
    raise ELazDesk.Create('Tile size');
  FTile := N;
end;

function TLdDamage.Compare(const Current, Previous: TLdFrame; out Regions: TLdRects): TLdStatus;
var
  X, Y, K, B, N, Off, PrevOff, RowStart: Integer;
  R: TLdRect;
  Changed: Boolean;
begin
  Regions := nil;
  if not ValidFrame(Current) then
    Exit(lsInvalid);
  if not ValidFrame(Previous) or (Current.Info.Width <> Previous.Info.Width) or
    (Current.Info.Height <> Previous.Info.Height) or (Current.Info.Format <>
    Previous.Info.Format) then
  begin
    SetLength(Regions, 1);
    Regions[0].X := 0;
    Regions[0].Y := 0;
    Regions[0].W := Current.Info.Width;
    Regions[0].H := Current.Info.Height;
    Exit(lsOk);
  end;
  if Pointer(Current.Pixels) = Pointer(Previous.Pixels) then
    Exit(lsOk);
  B := BytesPerPixel(Current.Info.Format);
  N := 0;
  SetLength(Regions, ((Current.Info.Width + FTile - 1) div FTile) * ((Current.Info.Height +
    FTile - 1) div FTile));
  Y := 0;
  while Y < Current.Info.Height do
  begin
    X := 0;
    RowStart := N;
    while X < Current.Info.Width do
    begin
      R.X := X;
      R.Y := Y;
      R.W := FTile;
      R.H := FTile;
      if X + R.W > Current.Info.Width then
        R.W := Current.Info.Width - X;
      if Y + R.H > Current.Info.Height then
        R.H := Current.Info.Height - Y;
      Changed := False;
      for K := 0 to R.H - 1 do
      begin
        Off := 1 + (Y + K) * Current.Info.Stride + X * B;
        PrevOff := 1 + (Y + K) * Previous.Info.Stride + X * B;
        if not SamePixels(@Current.Pixels[Off], @Previous.Pixels[PrevOff], R.W * B) then
        begin
          Changed := True;
          Break;
        end;
      end;
      if Changed then
      begin
        // Merge horizontally adjacent changed tiles only. No unchanged gap,
        // no overlap, no increased decoded area. Tile-cache snapshots remain
        // independent and are not affected by this detector optimization.
        if (N > RowStart) and (Regions[N - 1].X + Regions[N - 1].W = R.X) then
          Inc(Regions[N - 1].W, R.W)
        else
        begin
          Regions[N] := R;
          Inc(N);
        end;
      end;
      Inc(X, FTile);
    end;
    Inc(Y, FTile);
  end;
  SetLength(Regions, N);
  Result := lsOk;
end;

function ApplyMove(var Base: TLdFrame; const M: TLdMove): TLdStatus;
var
  B, Y, Row: Integer;
  P: PByte;
begin
  if not ValidFrame(Base) or not ValidMove(M, Base.Info.Width, Base.Info.Height) then
    Exit(lsInvalid);
  UniqueString(Base.Pixels);
  P := Pointer(Base.Pixels);
  B := BytesPerPixel(Base.Info.Format);
  for Y := 0 to M.Area.H - 1 do
  begin
    // Downward moves start from the last row, not to read copied ones.
    Row := Y;
    if M.SourceY < M.Area.Y then
      Row := M.Area.H - 1 - Y;
    Move(P[(M.SourceY + Row) * Base.Info.Stride + M.SourceX * B],
      P[(M.Area.Y + Row) * Base.Info.Stride + M.Area.X * B], M.Area.W * B);
  end;
  Result := lsOk;
end;

function CreateResize(W, H: Integer): ILdProcessor;
begin
  Result := TLdResize.Create(W, H);
end;

function CreateDamageDetector(TileSize: Integer): ILdDamageDetector;
begin
  Result := TLdDamage.Create(TileSize);
end;

end.

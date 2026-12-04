unit lazdesk.processing;

{$mode objfpc}
{$H+}
{$pointermath on}

interface

uses
  SysUtils,
  lazdesk.core;

type
  ILdProcessor = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A13}']
    function Process(const Source: TLdFrame;
      out Dest: TLdFrame): TLdStatus;
  end;

  ILdDamageDetector = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A14}']
    function Compare(const Current, Previous: TLdFrame;
      out Regions: TLdRects): TLdStatus;
  end;

function ConvertFrame(const F: TLdFrame; Fmt: TLdPixelFormat; out Dest: TLdFrame): TLdStatus;
function CropFrame(const F: TLdFrame; const R: TLdRect; out Dest: TLdFrame): TLdStatus;
function CreateResize(W, H: Integer): ILdProcessor;
function CreateDamageDetector(TileSize: Integer = 128): ILdDamageDetector;
// Transactional application of a patch. Base is unchanged on validation failure.
function ApplyPatch(var Base: TLdFrame; const R: TLdRect; const Patch: TLdFrame): TLdStatus;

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
        if not CompareMem(@Current.Pixels[Off], @Previous.Pixels[PrevOff], R.W * B) then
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

function CreateResize(W, H: Integer): ILdProcessor;
begin
  Result := TLdResize.Create(W, H);
end;

function CreateDamageDetector(TileSize: Integer): ILdDamageDetector;
begin
  Result := TLdDamage.Create(TileSize);
end;

end.

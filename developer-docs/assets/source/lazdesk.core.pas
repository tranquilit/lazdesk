unit lazdesk.core;

{$mode objfpc}
{$H+}
{$B-}
{$pointermath on}

interface

uses
  SysUtils;

const
  LDMaxSide = 32768;
  LDMaxPixels = 16777216; // 64 MiB at 32 bpp; independently of wire limit
  LDMaxPayload = 8 * 1024 * 1024; // per transport message
  LDMaxEncodedBytes = LDMaxPixels * 8; // worst-case RLE, independent of transport
  LDMaxText = 65536;
  LDVersion = 8;
  LDMaxDisplays = 64;
  LDMaxDisplayName = 128;
  LDMaxPatches = 128;

type
  TLdStatus = (lsOk, lsAgain, lsClosed, lsUnsupported, lsDenied, lsInvalid, lsFull, lsFailed);
  ELazDesk = class(Exception);
  TLdPixelFormat = (pfRGB24, pfBGR24, pfBGRX32, pfBGRA32);
  TLdRect = record
    X, Y, W, H: Integer;
  end;
  TLdRects = array of TLdRect;
  TLdFrameInfo = record
    Width, Height, Stride: Integer;
    Format: TLdPixelFormat;
    Sequence, TimeMs: QWord;
  end;
  // Value semantics: Pixels is a reference-counted string. Never write via
  // a shared pointer. Producers publish immutable values; writers UniqueString.
  TLdFrame = record
    Info: TLdFrameInfo;
    Pixels: RawByteString;
  end;
  TLdCodec = (lcRaw, lcRle, lcJpeg, lcH264);
  TLdEncoded = record
    Info: TLdFrameInfo;
    Codec: TLdCodec;
    KeyFrame: Boolean;
    Data: RawByteString;
  end;

  TLdEncodedPatch = record
    Area: TLdRect;
    Encoded: TLdEncoded;
  end;
  TLdEncodedPatches = array of TLdEncodedPatch;
  TLdEncodedUpdate = record
    BaseSequence, Sequence, TimeMs: QWord;
    Patches: TLdEncodedPatches;
  end;
  TLdPermission = (lpView, lpKeyboard, lpMouse, lpClipboardRead, lpClipboardWrite);
  TLdPermissions = set of TLdPermission;
  TLdCapability = (capCapture, capMonitorSelection, capCursorEmbedded, capKeyboard, capMouse,
    capClipboard, capPermissionPrompt, capMultiInstance);
  TLdCapabilities = set of TLdCapability;
  TLdDisplay = record
    Id: QWord;
    Name: string;
    Bounds: TLdRect;
    PixelWidth, PixelHeight: Integer;
  end;
  TLdDisplays = array of TLdDisplay;

  // Bounds and item Bounds are desktop logical coordinates (signed origin).
  // Width/Height describe the transmitted pixel surface, not the native DPI.
  // No items means the source exposes only an opaque captured surface.
  TLdDisplayLayout = record
    Bounds: TLdRect;
    Width, Height: Integer;
    Items: TLdDisplays;
  end;

function SurfaceLayout(W, H: Integer): TLdDisplayLayout;
function ValidDisplayLayout(const L: TLdDisplayLayout): Boolean;
function DisplayArea(const L: TLdDisplayLayout; Index: Integer;
  out Area: TLdRect): Boolean;
function IntersectArea(const A, B: TLdRect; out Area: TLdRect): Boolean;
// Map a viewport-local point to the normalization of the ENTIRE capture.
function MapViewportPoint(const Area: TLdRect; FrameW, FrameH, X, Y, W, H: Integer;
  out NX, NY: Word): Boolean;

function BytesPerPixel(F: TLdPixelFormat): Integer;
function FrameSize(const I: TLdFrameInfo): SizeInt;
function ValidFrame(const F: TLdFrame): Boolean;
function ValidRect(const R: TLdRect; W, H: Integer): Boolean;
function NewFrame(W, H: Integer; Fmt: TLdPixelFormat; Seq, TimeMs: QWord): TLdFrame;
function StatusText(S: TLdStatus): string;
procedure Require(S: TLdStatus; const Where: string);
function PermissionBits(P: TLdPermissions): Byte;
function ParsePermissions(B: Byte; out P: TLdPermissions): Boolean;

implementation

function SurfaceLayout(W, H: Integer): TLdDisplayLayout;
begin
  Result := Default(TLdDisplayLayout);
  Result.Width := W;
  Result.Height := H;
  Result.Bounds.W := W;
  Result.Bounds.H := H;
end;

function IntersectArea(const A, B: TLdRect; out Area: TLdRect): Boolean;
var
  Left, Top, Right, Bottom: Int64;
begin
  Area := Default(TLdRect);
  Left := A.X;
  if B.X > Left then
    Left := B.X;
  Top := A.Y;
  if B.Y > Top then
    Top := B.Y;
  Right := Int64(A.X) + A.W;
  if Int64(B.X) + B.W < Right then
    Right := Int64(B.X) + B.W;
  Bottom := Int64(A.Y) + A.H;
  if Int64(B.Y) + B.H < Bottom then
    Bottom := Int64(B.Y) + B.H;
  Result := (Right > Left) and (Bottom > Top) and
    (Right - Left <= High(Integer)) and (Bottom - Top <= High(Integer));
  if Result then
  begin
    Area.X := Left;
    Area.Y := Top;
    Area.W := Right - Left;
    Area.H := Bottom - Top;
  end;
end;

function DisplayArea(const L: TLdDisplayLayout; Index: Integer;
  out Area: TLdRect): Boolean;
var
  R, Clipped: TLdRect;
  Right, Bottom: Int64;
begin
  Area := Default(TLdRect);
  Result := False;
  if (Index < 0) or (Index >= Length(L.Items)) or
     (L.Bounds.W <= 0) or (L.Bounds.H <= 0) or
     (L.Width <= 0) or (L.Width > LDMaxSide) or
     (L.Height <= 0) or (L.Height > LDMaxSide) then
    Exit;
  R := L.Items[Index].Bounds;
  if not IntersectArea(R, L.Bounds, Clipped) or
     (Clipped.X <> R.X) or (Clipped.Y <> R.Y) or
     (Clipped.W <> R.W) or (Clipped.H <> R.H) then
    Exit;
  // Use the same edge rounding for adjacent displays: no gaps or overlaps
  // introduced by scaling, even when the virtual desktop starts below zero.
  Area.X := (Int64(R.X) - L.Bounds.X) * L.Width div L.Bounds.W;
  Area.Y := (Int64(R.Y) - L.Bounds.Y) * L.Height div L.Bounds.H;
  Right := (Int64(R.X) - L.Bounds.X + R.W) * L.Width div L.Bounds.W;
  Bottom := (Int64(R.Y) - L.Bounds.Y + R.H) * L.Height div L.Bounds.H;
  Area.W := Right - Area.X;
  Area.H := Bottom - Area.Y;
  Result := ValidRect(Area, L.Width, L.Height);
end;

function ValidDisplayLayout(const L: TLdDisplayLayout): Boolean;
var
  I, J: Integer;
  Area: TLdRect;
begin
  Result := False;
  if (L.Width < 1) or (L.Width > LDMaxSide) or
     (L.Height < 1) or (L.Height > LDMaxSide) or
     (Int64(L.Width) * L.Height > LDMaxPixels) or
     (L.Bounds.W < 1) or (L.Bounds.H < 1) or
     (Int64(L.Bounds.X) + L.Bounds.W > High(Integer)) or
     (Int64(L.Bounds.Y) + L.Bounds.H > High(Integer)) or
     (Length(L.Items) > LDMaxDisplays) then
    Exit;
  for I := 0 to High(L.Items) do
  begin
    if (Length(L.Items[I].Name) < 1) or
       (Length(L.Items[I].Name) > LDMaxDisplayName) or
       (L.Items[I].PixelWidth < 1) or (L.Items[I].PixelWidth > LDMaxSide) or
       (L.Items[I].PixelHeight < 1) or (L.Items[I].PixelHeight > LDMaxSide) or
       not DisplayArea(L, I, Area) then
      Exit;
    for J := 1 to Length(L.Items[I].Name) do
      if (Ord(L.Items[I].Name[J]) < 32) or (Ord(L.Items[I].Name[J]) = 127) then
        Exit;
    for J := 0 to I - 1 do
      if L.Items[J].Id = L.Items[I].Id then
        Exit;
  end;
  Result := True;
end;

function MapViewportPoint(const Area: TLdRect; FrameW, FrameH, X, Y, W, H: Integer;
  out NX, NY: Word): Boolean;
var
  PX, PY: Int64;
begin
  NX := 0;
  NY := 0;
  Result := False;
  if not ValidRect(Area, FrameW, FrameH) or (W < 1) or (H < 1) or
     (X < 0) or (X >= W) or (Y < 0) or (Y >= H) then
    Exit;
  PX := Area.X;
  PY := Area.Y;
  if W > 1 then
    Inc(PX, (Int64(X) * (Area.W - 1) + (W - 1) div 2) div (W - 1));
  if H > 1 then
    Inc(PY, (Int64(Y) * (Area.H - 1) + (H - 1) div 2) div (H - 1));
  // Native injectors unnormalize with integer division. Round UP so a
  // click on the first pixel of a display cannot land on the previous one.
  if FrameW > 1 then
    NX := (PX * 65535 + FrameW - 2) div (FrameW - 1);
  if FrameH > 1 then
    NY := (PY * 65535 + FrameH - 2) div (FrameH - 1);
  Result := True;
end;

function BytesPerPixel(F: TLdPixelFormat): Integer;
begin
  if F in [pfRGB24, pfBGR24] then
    Result := 3
  else
    Result := 4;
end;

function FrameSize(const I: TLdFrameInfo): SizeInt;
var
  N: Int64;
begin
  Result := 0;
  if (I.Width < 1) or (I.Height < 1) or (I.Width > LDMaxSide) or (I.Height > LDMaxSide) or
    (Int64(I.Width) * I.Height > LDMaxPixels) then
    Exit;
  // Packed top-down buffers in v1, stride field reserved for future padding.
  if I.Stride <> I.Width * BytesPerPixel(I.Format) then
    Exit;
  N := Int64(I.Stride) * I.Height;
  if (N > 0) and (N <= LDMaxPixels * 4) then
    Result := SizeInt(N);
end;

function ValidFrame(const F: TLdFrame): Boolean;
begin
  Result := (FrameSize(F.Info) > 0) and (Length(F.Pixels) = FrameSize(F.Info));
end;

function ValidRect(const R: TLdRect; W, H: Integer): Boolean;
begin
  Result := (R.X >= 0) and (R.Y >= 0) and (R.W > 0) and (R.H > 0) and (Int64(R.X) + R.W <= W) and
    (Int64(R.Y) + R.H <= H);
end;

function NewFrame(W, H: Integer; Fmt: TLdPixelFormat; Seq, TimeMs: QWord): TLdFrame;
var
  N: SizeInt;
begin
  Result := Default(TLdFrame);
  Result.Info.Width := W;
  Result.Info.Height := H;
  Result.Info.Format := Fmt;
  Result.Info.Sequence := Seq;
  Result.Info.TimeMs := TimeMs;
  if (W < 1) or (W > LDMaxSide) then
    raise ELazDesk.Create('Invalid width');
  Result.Info.Stride := W * BytesPerPixel(Fmt);
  N := FrameSize(Result.Info);
  if N = 0 then
    raise ELazDesk.Create('Invalid frame size');
  SetLength(Result.Pixels, N);
  FillChar(Result.Pixels[1], N, 0);
end;

function StatusText(S: TLdStatus): string;
const
  Names: array[TLdStatus] of string = ('ok', 'again', 'closed', 'unsupported', 'denied', 'invalid',
    'full', 'failed');
begin
  Result := Names[S];
end;

procedure Require(S: TLdStatus; const Where: string);
begin
  if S <> lsOk then
    raise ELazDesk.Create(Where + ': ' + StatusText(S));
end;

function PermissionBits(P: TLdPermissions): Byte;
var
  V: TLdPermission;
begin
  Result := 0;
  for V := Low(V) to High(V) do
    if V in P then
      Result := Result or (1 shl Ord(V));
end;

function ParsePermissions(B: Byte; out P: TLdPermissions): Boolean;
var
  V: TLdPermission;
begin
  P := [];
  Result := (B and $e0) = 0;
  if Result then
    for V := Low(V) to High(V) do
      if (B and (1 shl Ord(V))) <> 0 then
        Include(P, V);
end;

end.

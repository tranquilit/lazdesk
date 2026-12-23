unit lazdesk.core;

{$mode objfpc}
{$H+}
{$B-}
{$pointermath on}

interface

uses
  SysUtils;

const
  /// Maximum width or height of a supported pixel surface.
  LDMaxSide = 32768;
  /// Maximum pixel count of a LazDesk frame, independently of the encoded size.
  LDMaxPixels = 16777216;  // 64 MiB at 32 bpp; independently of wire limit
  /// Maximum size of an individual transport message, in bytes.
  LDMaxPayload = 8 * 1024 * 1024;  // per transport message
  /// Upper bound for encoded frame data, including worst-case RLE expansion.
  LDMaxEncodedBytes = LDMaxPixels * 8;  // worst-case RLE, independent of transport
  /// Maximum byte length of a text payload.
  LDMaxText = 65536;
  /// Current LazDesk wire protocol version; peers must agree on this value.
  LDVersion = 16;
  /// Bound both sender and receiver queues, independently of fragment credits.
  LDMaxFramesInFlight = 16;
  LDPresentationHistory = 256;
  /// Maximum number of display entries in a layout.
  LDMaxDisplays = 64;
  /// Hard upper bound on the number of server peers.
  LDMaxPeers = 32;  // hard resource bound, default server limit remains eight
  /// Maximum length of a serialized display name.
  LDMaxDisplayName = 128;
  /// Maximum number of regions in an encoded update.
  LDMaxPatches = 128;

type
  /// Shared operation result: lsAgain is a retry, lsFull indicates capacity pressure.
  // - lsDenied represents a permission or security-policy refusal.
  TLdStatus = (lsOk, lsAgain, lsClosed, lsUnsupported, lsDenied, lsInvalid, lsFull, lsFailed, lsSuspended);

  /// Exception raised for invalid configuration or unrecoverable LazDesk operations.
  ELazDesk = class(Exception);

  /// Supported packed CPU pixel formats, including 24-bit RGB/BGR and 32-bit BGRX/BGRA.
  TLdPixelFormat = (pfRGB24, pfBGR24, pfBGRX32, pfBGRA32);

  /// Rectangle expressed as an origin and width/height, with signed coordinates.
  TLdRect = record
    X, Y, W, H: Integer;
  end;

  /// Variable-length collection of rectangles.
  TLdRects = array of TLdRect;

  /// Conservative changes relative to one EXACT frame sequence. Unknown is
  // always safe. Hints may overestimate damage, never underestimate it.
  TLdDamageKind = (dkUnknown, dkUnchanged, dkRegions, dkFull);

  /// Damage metadata for a frame, relative to BaseSequence; unknown damage is conservative.
  TLdFrameDamage = record
    Kind: TLdDamageKind;
    BaseSequence: QWord;
    Areas: TLdRects;
  end;

  /// Pixel dimensions, row stride in bytes, format, sequence and timestamp in milliseconds.
  TLdFrameInfo = record
    Width, Height, Stride: Integer;
    Format: TLdPixelFormat;
    Sequence, TimeMs: QWord;
  end;

  /// Value semantics: Pixels is a reference-counted string. Never write via
  // a shared pointer. Producers publish immutable values; writers UniqueString.
  TLdFrame = record
    Info: TLdFrameInfo;
    Pixels: RawByteString;
  end;

  /// Identifiers of the supported frame encoding formats.
  TLdCodec = (lcRaw, lcRle, lcJpeg, lcH264);

  /// Encoded frame and its original geometry, codec and independent-frame flag.
  TLdEncoded = record
    Info: TLdFrameInfo;
    Codec: TLdCodec;
    KeyFrame: Boolean;
    Data: RawByteString;
  end;

  /// Encoded region and its location in the destination frame.
  TLdEncodedPatch = record
    Area: TLdRect;
    Encoded: TLdEncoded;
  end;

  /// Collection of encoded regions in a frame update.
  TLdEncodedPatches = array of TLdEncodedPatch;

  /// Pixels already shown by the viewer, copied to Area from another position.
  TLdMove = record
    Area: TLdRect;
    SourceX, SourceY: Integer;
  end;

  /// Ordered copies: each one reads the result of those before it.
  TLdMoves = array of TLdMove;

  /// Incremental video update relative to a specific base sequence. Moves are
  // applied to the base before the patches.
  TLdEncodedUpdate = record
    BaseSequence, Sequence, TimeMs: QWord;
    Moves: TLdMoves;
    Patches: TLdEncodedPatches;
  end;

  /// Individual application-level viewing, input or clipboard grant.
  TLdPermission = (lpView, lpKeyboard, lpMouse, lpClipboardRead, lpClipboardWrite);

  /// Set of granted or requested application permissions.
  TLdPermissions = set of TLdPermission;

  /// Feature exposed by a capture or interaction backend.
  TLdCapability = (capCapture, capMonitorSelection, capCursorEmbedded, capKeyboard, capMouse,
    capClipboard, capPermissionPrompt, capMultiInstance);

  /// Set of features advertised by a backend, not an authorization grant.
  TLdCapabilities = set of TLdCapability;

  /// Display identifier, label, logical desktop bounds and native pixel dimensions.
  TLdDisplay = record
    Id: QWord;
    Name: string;
    Bounds: TLdRect;
    PixelWidth, PixelHeight: Integer;
  end;

  /// Collection of display descriptors.
  TLdDisplays = array of TLdDisplay;

  /// Bounds and item Bounds describe one coordinate space. Capture layouts
  // use OS logical coordinates (signed origin); transmitted layouts use
  // projected pixel coordinates with origin (0,0). Width/Height describe
  // the pixel surface, not the native DPI. No items means an opaque surface.
  TLdDisplayLayout = record
    Bounds: TLdRect;
    Width, Height: Integer;
    Items: TLdDisplays;
  end;

/// Build an opaque layout for a single pixel surface without display entries.
function SurfaceLayout(W, H: Integer): TLdDisplayLayout;
/// Check layout dimensions, display count, names and contained geometry.
function ValidDisplayLayout(const L: TLdDisplayLayout): Boolean;
/// Compare geometry, display identities, order and labels.
function SameDisplayLayout(const A, B: TLdDisplayLayout): Boolean;
/// Project a display's logical bounds into the layout's pixel coordinates.
function DisplayArea(const L: TLdDisplayLayout; Index: Integer;
  out Area: TLdRect): Boolean;
/// Compute the non-empty intersection of two rectangles; false if none is representable.
function IntersectArea(const A, B: TLdRect; out Area: TLdRect): Boolean;
/// Map a viewport-local point to the normalization of the ENTIRE capture.
function MapViewportPoint(const Area: TLdRect; FrameW, FrameH, X, Y, W, H: Integer;
  out NX, NY: Word): Boolean;

/// Return the number of bytes occupied by a pixel in the specified format.
function BytesPerPixel(F: TLdPixelFormat): Integer;
/// Validate damage kind, reference sequence and region bounds against frame metadata.
function ValidDamage(const D: TLdFrameDamage; const Info: TLdFrameInfo): Boolean;
/// Test whether the supplied damage can affect Area; unknown/full is conservative.
function DamageTouches(const D: TLdFrameDamage; const Area: TLdRect): Boolean;
/// Compare two pixel runs of the same length; the addresses need no alignment.
function SamePixels(A, B: Pointer; Bytes: SizeInt): Boolean;
/// Compute the checked buffer size from dimensions, stride and format; zero if invalid.
function FrameSize(const I: TLdFrameInfo): SizeInt;
/// Check frame metadata and the associated pixel buffer size.
function ValidFrame(const F: TLdFrame): Boolean;
/// Check that a non-empty rectangle fits inside the given pixel dimensions.
function ValidRect(const R: TLdRect; W, H: Integer): Boolean;
/// Check that both rectangles of a move fit inside the given pixel dimensions.
function ValidMove(const M: TLdMove; W, H: Integer): Boolean;
/// Allocate a frame with checked geometry and initialize its sequence and timestamp.
function NewFrame(W, H: Integer; Fmt: TLdPixelFormat; Seq, TimeMs: QWord): TLdFrame;
/// Return the diagnostic text for a LazDesk status value.
function StatusText(S: TLdStatus): string;
/// Raise ELazDesk with contextual information unless the operation returned lsOk.
procedure Require(S: TLdStatus; const Where: string);
/// Convert a permission set to the protocol's bit representation.
function PermissionBits(P: TLdPermissions): Byte;
/// Decode the wire permission bits, rejecting unknown bits.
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

function SameDisplayLayout(const A, B: TLdDisplayLayout): Boolean;
var
  I: Integer;
  function SameRect(const R1, R2: TLdRect): Boolean;
  begin
    Result := (R1.X = R2.X) and (R1.Y = R2.Y) and
      (R1.W = R2.W) and (R1.H = R2.H);
  end;
begin
  Result := False;
  if (A.Width <> B.Width) or (A.Height <> B.Height) or
     not SameRect(A.Bounds, B.Bounds) or
     (Length(A.Items) <> Length(B.Items)) then
    Exit;
  for I := 0 to High(A.Items) do
    if (A.Items[I].Id <> B.Items[I].Id) or
       (A.Items[I].Name <> B.Items[I].Name) or
       (A.Items[I].PixelWidth <> B.Items[I].PixelWidth) or
       (A.Items[I].PixelHeight <> B.Items[I].PixelHeight) or
       not SameRect(A.Items[I].Bounds, B.Items[I].Bounds) then
      Exit;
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

function ValidDamage(const D: TLdFrameDamage; const Info: TLdFrameInfo): Boolean;
var
  I: Integer;
begin
  if D.Kind in [dkUnknown, dkFull] then
    Exit((D.BaseSequence = 0) and (Length(D.Areas) = 0));
  if (D.BaseSequence = 0) or (D.BaseSequence >= Info.Sequence) then
    Exit(False);
  if D.Kind = dkUnchanged then
    Exit(Length(D.Areas) = 0);
  if (Length(D.Areas) = 0) or (Length(D.Areas) > LDMaxPatches) then
    Exit(False);
  for I := 0 to High(D.Areas) do
    if not ValidRect(D.Areas[I], Info.Width, Info.Height) then
      Exit(False);
  Result := True;
end;

function DamageTouches(const D: TLdFrameDamage; const Area: TLdRect): Boolean;
var
  I: Integer;
  R: TLdRect;
begin
  if D.Kind in [dkUnknown, dkFull] then
    Exit(True);
  for I := 0 to High(D.Areas) do
    if IntersectArea(D.Areas[I], Area, R) then
      Exit(True);
  Result := False;
end;

function SamePixels(A, B: Pointer; Bytes: SizeInt): Boolean;
var
  P, Q: PByte;
  Last: SizeInt;
  I: SizeInt;
begin
  P := A;
  Q := B;
  // CompareMem of FPC compares byte by byte. A row spans hundreds of bytes:
  // compare 32 at a time; rows of packed 24-bit pixels are not aligned.
  Last := Bytes - 32;
  I := 0;
  while I <= Last do
  begin
    if ((Unaligned(PQWord(P + I)^) xor Unaligned(PQWord(Q + I)^)) or
        (Unaligned(PQWord(P + I + 8)^) xor Unaligned(PQWord(Q + I + 8)^)) or
        (Unaligned(PQWord(P + I + 16)^) xor Unaligned(PQWord(Q + I + 16)^)) or
        (Unaligned(PQWord(P + I + 24)^) xor Unaligned(PQWord(Q + I + 24)^))) <> 0 then
      Exit(False);
    Inc(I, 32);
  end;
  while I < Bytes do
  begin
    if P[I] <> Q[I] then
      Exit(False);
    Inc(I);
  end;
  Result := True;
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

function ValidMove(const M: TLdMove; W, H: Integer): Boolean;
var
  Source: TLdRect;
begin
  Source := M.Area;
  Source.X := M.SourceX;
  Source.Y := M.SourceY;
  Result := ValidRect(M.Area, W, H) and ValidRect(Source, W, H) and
    ((M.SourceX <> M.Area.X) or (M.SourceY <> M.Area.Y));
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
    'full', 'failed', 'suspended');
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

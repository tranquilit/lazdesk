unit lazdesk.cursor;

{$mode objfpc}
{$H+}
{$B-}
{$pointermath on}

interface

uses
  lazdesk.core;

const
  /// Maximum cursor shape width or height in pixels.
  LDMaxCursorSide = 256;
  /// Invalid premultiplied BGRA, reserved for legacy Windows XOR cursors.
  LDCursorInvertPixel = #255#255#255#0;

type
  /// Cursor visibility, normalized position, revision and optional pixel shape.
  TLdCursor = record
    X, Y: Word;  // normalized relative to current selected desktop
    PositionKnown, Visible, VisibilityKnown: Boolean;
    Width, Height, HotX, HotY: Word;
    ShapeRevision: Cardinal;
    PremultipliedBGRA: RawByteString;  // alpha pixels or LDCursorInvertPixel
  end;

  /// Portable source of native cursor state.
  ILdCursorProvider = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A27}']
    /// Acquire the current cursor position and shape.
    function ReadCursor(out Cursor: TLdCursor):
      TLdStatus;
  end;

  /// Consumer of cursor updates, separate from frame presentation.
  ILdCursorSink = interface
    ['{70D765BA-AB2E-4BB7-8713-CE32200BB9D0}']
    /// Deliver a cursor update to the sink.
    function ConsumeCursor(const Cursor: TLdCursor):
      TLdStatus;
  end;

/// Validate cursor metadata and shape-buffer geometry.
function ValidCursor(const Cursor: TLdCursor): Boolean;
/// Compute the cursor's visible footprint in the target frame.
function CursorArea(const Frame: TLdFrame; const Cursor: TLdCursor;
  out Area: TLdRect): TLdStatus;
/// Produce only the affected rectangle, without altering the base surface.
// lsAgain = hidden/unknown/outside. Source pixels remain unmodified.
function CursorPatch(const Frame: TLdFrame; const Cursor: TLdCursor; out Area: TLdRect;
  out Patch: TLdFrame): TLdStatus;

implementation

uses
  lazdesk.processing;

function ValidCursor(const Cursor: TLdCursor): Boolean;
begin
  if not Cursor.Visible then
    Exit((Cursor.Width = 0) and (Cursor.Height = 0) and (Cursor.HotX = 0) and (Cursor.HotY = 0) and
      (Cursor.PremultipliedBGRA = ''));
  Result := Cursor.PositionKnown and Cursor.VisibilityKnown and (Cursor.Width > 0) and
    (Cursor.Height > 0) and (Cursor.Width <= LDMaxCursorSide) and (Cursor.Height <=
    LDMaxCursorSide) and (Cursor.HotX < Cursor.Width) and (Cursor.HotY < Cursor.Height) and
    (Length(Cursor.PremultipliedBGRA) = Integer(Cursor.Width) * Cursor.Height * 4);
end;

function Blend(Under, Over, Alpha: Byte): Byte;
var
  V: Integer;
begin
  V := Integer(Over) + (Integer(Under) * (255 - Alpha) + 127) div 255;
  if V > 255 then
    V := 255;
  Result := V;
end;

function CursorArea(const Frame: TLdFrame; const Cursor: TLdCursor;
  out Area: TLdRect): TLdStatus;
var
  Left, Top, Right, Bottom, CX, CY: Integer;
begin
  Area := Default(TLdRect);
  if not ValidFrame(Frame) or not ValidCursor(Cursor) then
    Exit(lsInvalid);
  if not Cursor.Visible then
    Exit(lsAgain);
  // Cursor shape size is in captured pixels; normalized position works for
  // negative virtual-desktop origins and renderer scaling.
  CX := (Int64(Cursor.X) * (Frame.Info.Width - 1) + 32767) div 65535 - Cursor.HotX;
  CY := (Int64(Cursor.Y) * (Frame.Info.Height - 1) + 32767) div 65535 - Cursor.HotY;
  Left := CX;
  if Left < 0 then
    Left := 0;
  Top := CY;
  if Top < 0 then
    Top := 0;
  Right := CX + Cursor.Width;
  if Right > Frame.Info.Width then
    Right := Frame.Info.Width;
  Bottom := CY + Cursor.Height;
  if Bottom > Frame.Info.Height then
    Bottom := Frame.Info.Height;
  if (Right <= Left) or (Bottom <= Top) then
    Exit(lsAgain);
  Area.X := Left;
  Area.Y := Top;
  Area.W := Right - Left;
  Area.H := Bottom - Top;
  Result := lsOk;
end;

function CursorPatch(const Frame: TLdFrame; const Cursor: TLdCursor; out Area: TLdRect;
  out Patch: TLdFrame): TLdStatus;
var
  X, Y, CX, CY, B: Integer;
  D, S: PByte;
  A: Byte;
begin
  Patch := Default(TLdFrame);
  Result := CursorArea(Frame, Cursor, Area);
  if Result <> lsOk then
    Exit;
  CX := (Int64(Cursor.X) * (Frame.Info.Width - 1) + 32767) div 65535 - Cursor.HotX;
  CY := (Int64(Cursor.Y) * (Frame.Info.Height - 1) + 32767) div 65535 - Cursor.HotY;
  Result := CropFrame(Frame, Area, Patch);
  if Result <> lsOk then
    Exit;
  B := BytesPerPixel(Patch.Info.Format);
  for Y := 0 to Area.H - 1 do
  begin
    D := @Patch.Pixels[1 + Y * Patch.Info.Stride];
    S := @Cursor.PremultipliedBGRA[1 + ((Y + Area.Y - CY) * Integer(Cursor.Width) + Area.X - CX) * 4];
    for X := 0 to Area.W - 1 do
    begin
      A := S[3];
      if (A = 0) and (S[0] = 255) and (S[1] = 255) and (S[2] = 255) then
      begin
        D[0] := D[0] xor $ff;
        D[1] := D[1] xor $ff;
        D[2] := D[2] xor $ff;
        // Inversion is independent of the destination alpha/unused byte.
      end
      else if Patch.Info.Format = pfRGB24 then
      begin
        D[0] := Blend(D[0], S[2], A);
        D[1] := Blend(D[1], S[1], A);
        D[2] := Blend(D[2], S[0], A);
      end
      else
      begin
        D[0] := Blend(D[0], S[0], A);
        D[1] := Blend(D[1], S[1], A);
        D[2] := Blend(D[2], S[2], A);
        if Patch.Info.Format = pfBGRA32 then
          D[3] := Blend(D[3], A, A);
      end;
      Inc(D, B);
      Inc(S, 4);
    end;
  end;
end;

end.

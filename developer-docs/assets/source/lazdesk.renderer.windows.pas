unit lazdesk.renderer.windows;

{$mode objfpc}
{$H+}
{$B-}
{$pointermath on}

interface

{$IFDEF WINDOWS}
uses
  Windows,
  lazdesk.core;

type
  /// Owner-thread persistent top-down BGRX DIB. Only changed rows are copied.
  // No LCL, codec or transport dependency.
  TLdWindowsSurface = class
  private
    fDC: HDC;
    fBitmap: HBITMAP;
    fOld: HGDIOBJ;
    fBits: Pointer;
    fWidth, fHeight: Integer;
    function EnsureSize(W, H: Integer): Boolean;
    procedure CopyArea(const Frame: TLdFrame; const Area: TLdRect);
  public
    /// Initialize the Windows bitmap surface object.
    constructor Create;
    /// Release Windows bitmap and device-context resources.
    destructor Destroy; override;
    /// Release the currently allocated drawing surface.
    procedure Reset;
    /// Update the bitmap from a frame and its damage information.
    function Update(const Frame: TLdFrame; Full: Boolean;
      const Areas: TLdRects): Boolean;
    /// Paint the surface to the destination device context.
    function Paint(DC: HDC; X, Y, W, H: Integer): Boolean;
    /// Paint the specified source rectangle into the destination rectangle.
    function PaintArea(DC: HDC; X, Y, W, H: Integer;
      const Area: TLdRect): Boolean;
  end;
{$ENDIF}

implementation

{$IFDEF WINDOWS}
constructor TLdWindowsSurface.Create;
begin
  inherited Create;
  fDC := CreateCompatibleDC(0);
end;

destructor TLdWindowsSurface.Destroy;
begin
  Reset;
  if fDC <> 0 then
    DeleteDC(fDC);
  inherited Destroy;
end;

procedure TLdWindowsSurface.Reset;
begin
  // Finish any GDI batch referencing the DIB before modifying/freeing it.
  GdiFlush;
  if (fDC <> 0) and (fOld <> 0) then
    SelectObject(fDC, fOld);
  if fBitmap <> 0 then
    DeleteObject(fBitmap);
  fBitmap := 0;
  fOld := 0;
  fBits := nil;
  fWidth := 0;
  fHeight := 0;
end;

function TLdWindowsSurface.EnsureSize(W, H: Integer): Boolean;
var
  Info: TBitmapInfo;
  B: HBITMAP;
  P: Pointer;
  Old: HGDIOBJ;
begin
  Result := False;
  if (fDC = 0) or (W < 1) or (H < 1) then
    Exit;
  if (fBitmap <> 0) and (fWidth = W) and (fHeight = H) then
    Exit(True);
  Reset;
  FillChar(Info, SizeOf(Info), 0);
  Info.bmiHeader.biSize := SizeOf(TBitmapInfoHeader);
  Info.bmiHeader.biWidth := W;
  Info.bmiHeader.biHeight := -H;
  Info.bmiHeader.biPlanes := 1;
  Info.bmiHeader.biBitCount := 32;
  Info.bmiHeader.biCompression := BI_RGB;
  P := nil;
  B := CreateDIBSection(fDC, Info, DIB_RGB_COLORS, P, 0, 0);
  if (B = 0) or (P = nil) then
  begin
    if B <> 0 then
      DeleteObject(B);
    Exit;
  end;
  Old := SelectObject(fDC, B);
  if (Old = 0) or (PtrUInt(Old) = High(PtrUInt)) then
  begin
    DeleteObject(B);
    Exit;
  end;
  fBitmap := B;
  fOld := Old;
  fBits := P;
  fWidth := W;
  fHeight := H;
  Result := True;
end;

procedure TLdWindowsSurface.CopyArea(const Frame: TLdFrame; const Area: TLdRect);
var
  X, Y, B: Integer;
  Src, Dst: PByte;
begin
  B := BytesPerPixel(Frame.Info.Format);
  for Y := Area.Y to Area.Y + Area.H - 1 do
  begin
    Src := PByte(Pointer(Frame.Pixels)) + Y * Frame.Info.Stride + Area.X * B;
    Dst := PByte(fBits) + (Y * fWidth + Area.X) * 4;
    if B = 4 then
      Move(Src^, Dst^, Area.W * 4)
    else
      for X := 0 to Area.W - 1 do
      begin
        if Frame.Info.Format = pfRGB24 then
        begin
          Dst[0] := Src[2];
          Dst[1] := Src[1];
          Dst[2] := Src[0];
        end
        else
        begin
          Dst[0] := Src[0];
          Dst[1] := Src[1];
          Dst[2] := Src[2];
        end;
        Dst[3] := 0;
        Inc(Src, 3);
        Inc(Dst, 4);
      end;
  end;
end;

function TLdWindowsSurface.Update(const Frame: TLdFrame; Full: Boolean;
  const Areas: TLdRects): Boolean;
var
  I: Integer;
  R: TLdRect;
begin
  Result := False;
  if not ValidFrame(Frame) then
    Exit;
  Full := Full or (fBitmap = 0) or (fWidth <> Frame.Info.Width) or
    (fHeight <> Frame.Info.Height);
  if not Full then
    for I := 0 to High(Areas) do
      if not ValidRect(Areas[I], Frame.Info.Width, Frame.Info.Height) then
        Exit;
  if not EnsureSize(Frame.Info.Width, Frame.Info.Height) then
    Exit;
  GdiFlush;
  if Full then
  begin
    R := Default(TLdRect);
    R.W := Frame.Info.Width;
    R.H := Frame.Info.Height;
    CopyArea(Frame, R);
  end
  else
    for I := 0 to High(Areas) do
      CopyArea(Frame, Areas[I]);
  Result := True;
end;

function TLdWindowsSurface.Paint(DC: HDC; X, Y, W, H: Integer): Boolean;
var
  Area: TLdRect;
begin
  Area := Default(TLdRect);
  Area.W := fWidth;
  Area.H := fHeight;
  Result := PaintArea(DC, X, Y, W, H, Area);
end;

function TLdWindowsSurface.PaintArea(DC: HDC; X, Y, W, H: Integer;
  const Area: TLdRect): Boolean;
var
  OldMode: Integer;
  OldOrigin: TPoint;
begin
  Result := False;
  if (DC = 0) or (fBitmap = 0) or (W < 1) or (H < 1) or
     not ValidRect(Area, fWidth, fHeight) then
    Exit;
  if (W = Area.W) and (H = Area.H) then
    Result := BitBlt(DC, X, Y, W, H, fDC, Area.X, Area.Y, SRCCOPY)
  else
  begin
    FillChar(OldOrigin, SizeOf(OldOrigin), 0);
    OldMode := SetStretchBltMode(DC, HALFTONE);
    SetBrushOrgEx(DC, 0, 0, @OldOrigin);
    try
      Result := StretchBlt(DC, X, Y, W, H, fDC, Area.X, Area.Y,
        Area.W, Area.H, SRCCOPY);
    finally
      if OldMode <> 0 then
      begin
        SetStretchBltMode(DC, OldMode);
        SetBrushOrgEx(DC, OldOrigin.X, OldOrigin.Y, nil);
      end;
    end;
  end;
end;
{$ENDIF}

end.

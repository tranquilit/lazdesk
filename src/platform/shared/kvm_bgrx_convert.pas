unit kvm_bgrx_convert;

{$mode objfpc}
{$H+}
{$pointermath on}

interface

uses
  kvm_frame;

type
  /// Little-endian BGRX to packed RGB24 conversion. Scaling reuses exact rows;
  // native size converts directly, which is cheaper than comparing pixels.
  // Unchanged source rows are detected by comparing pixels, never from
  // advisory damage. Returned frames are immutable. Single owner thread.
  TKvmBgrxConverter = class
  private
    FSourceW, FSourceH, FWidth, FHeight: Integer;
    FNearest, FValid: Boolean;
    FSource, FOutput: RawByteString;
    FDirty: array of Boolean;
    FX0, FX1, FY0, FY1: array of Integer;
    FWX, FWY: array of Cardinal;
    procedure Prepare(SourceW, SourceH, W, H: Integer; Nearest: Boolean);
  public
    /// Forget all retained pixels; the next conversion is complete.
    procedure Reset;
    /// Convert a top-down surface. Nearest selects unfiltered scaling.
    function Convert(Source: PByte; Stride, SourceW, SourceH, W, H: Integer;
      Nearest: Boolean; var Frame: TRgbFrame): Boolean;
  end;

implementation

uses
  kvm_wire;

procedure MapAxis(SourceLength, Length_: Integer; Nearest: Boolean;
  var First, Second: array of Integer; var Weight: array of Cardinal);
var
  I: Integer;
  At, Last: Int64;
begin
  Last := Int64(SourceLength - 1) shl 16;
  for I := 0 to Length_ - 1 do
    if Nearest or (SourceLength = Length_) then
    begin
      First[I] := (Int64(I) * SourceLength) div Length_;
      Second[I] := First[I];
      Weight[I] := 0;
    end
    else
    begin
      // Pixel centres in 16.16 fixed point, clamped to the edge pixels.
      At := (Int64(2 * I + 1) * SourceLength * 32768) div Length_ - 32768;
      if At < 0 then At := 0;
      if At > Last then At := Last;
      First[I] := At shr 16;
      Second[I] := First[I];
      if Second[I] < SourceLength - 1 then Inc(Second[I]);
      Weight[I] := (At and 65535) shr 8;
    end;
end;

procedure TKvmBgrxConverter.Reset;
begin
  FValid := False;
  FSource := '';
  FOutput := '';
end;

procedure TKvmBgrxConverter.Prepare(SourceW, SourceH, W, H: Integer; Nearest: Boolean);
begin
  if FValid and (FSourceW = SourceW) and (FSourceH = SourceH) and (FWidth = W) and
     (FHeight = H) and (FNearest = Nearest) then
    Exit;
  Reset;
  FSourceW := SourceW;
  FSourceH := SourceH;
  FWidth := W;
  FHeight := H;
  FNearest := Nearest;
  SetLength(FSource, SourceW * SourceH * 4);
  SetLength(FDirty, SourceH);
  SetLength(FX0, W);
  SetLength(FX1, W);
  SetLength(FWX, W);
  SetLength(FY0, H);
  SetLength(FY1, H);
  SetLength(FWY, H);
  MapAxis(SourceW, W, Nearest, FX0, FX1, FWX);
  MapAxis(SourceH, H, Nearest, FY0, FY1, FWY);
end;

procedure StorePixel(Dest: PByte; Pixel: Cardinal); inline;
begin
  Dest[0] := Byte(Pixel shr 16);
  Dest[1] := Byte(Pixel shr 8);
  Dest[2] := Byte(Pixel);
end;

procedure CopyRow(Source: PCardinal; Dest: PByte; W: Integer);
var
  X: Integer;
begin
  // Four-byte stores overlap the next pixel; the last one must not.
  for X := 0 to W - 2 do
  begin
    PCardinal(Dest)^ := SwapEndian(Source[X]) shr 8;
    Inc(Dest, 3);
  end;
  StorePixel(Dest, Source[W - 1]);
end;

function TKvmBgrxConverter.Convert(Source: PByte; Stride, SourceW, SourceH, W, H: Integer;
  Nearest: Boolean; var Frame: TRgbFrame): Boolean;
var
  X, Y, RowBytes: Integer;
  AnyDirty: Boolean;
  Output: RawByteString;
  Line, Kept, Dest: PByte;
  Row0, Row1: PCardinal;
  A, B, C, D, WX, WY, WA, WB, WC, WD, Green: Cardinal;
  RedBlue: QWord;
begin
  Result := False;
  if (Source = nil) or (SourceW < 1) or (SourceH < 1) or (W < 1) or (H < 1) or
     (SourceW > KVM_MAX_FRAME_SIDE) or (SourceH > KVM_MAX_FRAME_SIDE) or
     (W > KVM_MAX_FRAME_SIDE) or (H > KVM_MAX_FRAME_SIDE) or
     (Int64(SourceW) * SourceH > KVM_MAX_FRAME_PIXELS) or
     (Int64(W) * H > KVM_MAX_FRAME_PIXELS) or (Stride < SourceW * 4) then
    Exit;
  if (W = SourceW) and (H = SourceH) then
  begin
    Reset;
    Output := '';
    SetLength(Output, W * H * 3);
    for Y := 0 to H - 1 do
      CopyRow(PCardinal(Source + PtrUInt(Y) * PtrUInt(Stride)),
        PByte(Pointer(Output)) + PtrUInt(Y) * PtrUInt(W) * 3, W);
    Frame.Width := W;
    Frame.Height := H;
    Frame.Order := kpoRGB;
    Frame.RGB := Output;
    Exit(True);
  end;
  Prepare(SourceW, SourceH, W, H, Nearest);
  RowBytes := SourceW * 4;
  AnyDirty := False;
  for Y := 0 to SourceH - 1 do
  begin
    Line := Source + PtrUInt(Y) * PtrUInt(Stride);
    Kept := PByte(Pointer(FSource)) + PtrUInt(Y) * PtrUInt(RowBytes);
    FDirty[Y] := not FValid or (CompareByte(Line^, Kept^, RowBytes) <> 0);
    if FDirty[Y] then
    begin
      Move(Line^, Kept^, RowBytes);
      AnyDirty := True;
    end;
  end;
  if AnyDirty then
  begin
    Output := '';
    SetLength(Output, W * H * 3);
    for Y := 0 to H - 1 do
    begin
      Dest := PByte(Pointer(Output)) + PtrUInt(Y) * PtrUInt(W) * 3;
      if not FDirty[FY0[Y]] and not FDirty[FY1[Y]] then
      begin
        Move((PByte(Pointer(FOutput)) + PtrUInt(Y) * PtrUInt(W) * 3)^, Dest^, W * 3);
        Continue;
      end;
      // Read the retained copy: it is exactly what later rows compare with.
      Row0 := PCardinal(PByte(Pointer(FSource)) + PtrUInt(FY0[Y]) * PtrUInt(RowBytes));
      Row1 := PCardinal(PByte(Pointer(FSource)) + PtrUInt(FY1[Y]) * PtrUInt(RowBytes));
      if W = SourceW then
        if FWY[Y] = 0 then
        begin
          CopyRow(Row0, Dest, W);
          Continue;
        end;
      if Nearest then
        for X := 0 to W - 1 do
        begin
          StorePixel(Dest, Row0[FX0[X]]);
          Inc(Dest, 3);
        end
      else
      begin
        WY := FWY[Y];
        for X := 0 to W - 1 do
        begin
          // Four weights with a sum of 65536. Red and blue use separate
          // 32-bit lanes, so no intermediate rounding or carry is possible.
          WX := FWX[X];
          WD := WX * WY;
          WB := (WX shl 8) - WD;
          WC := (WY shl 8) - WD;
          WA := 65536 - WB - WC - WD;
          A := Row0[FX0[X]];
          B := Row0[FX1[X]];
          C := Row1[FX0[X]];
          D := Row1[FX1[X]];
          RedBlue := (QWord(A and $ff) shl 32 or ((A shr 16) and $ff)) * WA +
            (QWord(B and $ff) shl 32 or ((B shr 16) and $ff)) * WB +
            (QWord(C and $ff) shl 32 or ((C shr 16) and $ff)) * WC +
            (QWord(D and $ff) shl 32 or ((D shr 16) and $ff)) * WD +
            QWord($0000800000008000);
          Green := ((A shr 8) and $ff) * WA + ((B shr 8) and $ff) * WB +
            ((C shr 8) and $ff) * WC + ((D shr 8) and $ff) * WD + 32768;
          Dest[0] := Byte(RedBlue shr 16);
          Dest[1] := Byte(Green shr 16);
          Dest[2] := Byte(RedBlue shr 48);
          Inc(Dest, 3);
        end;
      end;
    end;
    FOutput := Output;
  end;
  FValid := True;
  Frame.Width := W;
  Frame.Height := H;
  Frame.Order := kpoRGB;
  Frame.RGB := FOutput;
  Result := True;
end;

end.

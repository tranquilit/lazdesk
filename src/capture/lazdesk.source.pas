unit lazdesk.source;

{$mode objfpc}{$H+}{$B-}

interface

uses
  lazdesk.core,
  lazdesk.capture,
  lazdesk.cursor;

/// Select and resize a sample without publishing any pixels outside its crop.
// Monitor 0 selects the display containing the desktop origin, -1 selects all
// authorized pixels. Opaque portal sources support only 0 and -1.
function SelectFrame(const Sample: TLdCaptureSample; Monitor, MaxW, MaxH: Integer;
  out Frame: TLdFrame; out Area: TLdRect): TLdStatus; overload;
/// Also return the authorized display identities and their exact transmitted
// pixel rectangles; only the selected display is described for a crop.
function SelectFrame(const Sample: TLdCaptureSample; Monitor, MaxW, MaxH: Integer;
  out Frame: TLdFrame; out Area: TLdRect;
  out Layout: TLdDisplayLayout): TLdStatus; overload;
/// Map a normalized transmitted position to the native capture geometry.
// FrameW/H are the transmitted size, W/H the original source size.
procedure MapPosition(const Area: TLdRect; W, H, FrameW, FrameH: Integer;
  var X, Y: Word); overload;
/// Map a normalized position in an unscaled crop to the source geometry.
procedure MapPosition(const Area: TLdRect; W, H: Integer; var X, Y: Word); overload;
/// Cursor of the whole source as seen inside one selected area.
function ProjectCursor(const Value: TLdCursor; SourceW, SourceH: Integer;
  const Area: TLdRect; const Dest: TLdFrameInfo): TLdCursor;
/// Damage of the whole source as seen inside one selected and scaled area.
// Both cursor footprints are included when the cursor is painted in the pixels.
function ProjectDamage(const Source: TLdFrameDamage; const Crop: TLdRect;
  const Info: TLdFrameInfo; const OldCursor, NewCursor: TLdRect;
  Base: QWord): TLdFrameDamage;

implementation

uses
  Math,
  lazdesk.processing;

function SelectFrame(const Sample: TLdCaptureSample; Monitor, MaxW, MaxH: Integer;
  out Frame: TLdFrame; out Area: TLdRect): TLdStatus;
var
  Layout: TLdDisplayLayout;
begin
  Result := SelectFrame(Sample, Monitor, MaxW, MaxH, Frame, Area, Layout);
end;

function SelectFrame(const Sample: TLdCaptureSample; Monitor, MaxW, MaxH: Integer;
  out Frame: TLdFrame; out Area: TLdRect;
  out Layout: TLdDisplayLayout): TLdStatus;
var
  I, Index, W, H, N: Integer;
  R, D, Projected: TLdRect;
  Scale: Double;
begin
  Frame := Default(TLdFrame);
  Area := Default(TLdRect);
  Layout := Default(TLdDisplayLayout);
  Index := -1;
  if not ValidCaptureSample(Sample) or (Monitor < -1) then
    Exit(lsInvalid);
  R := Default(TLdRect);
  R.W := Sample.Frame.Info.Width;
  R.H := Sample.Frame.Info.Height;
  if (Monitor >= 0) and (Length(Sample.Layout.Items) <> 0) then
  begin
    Index := Monitor - 1;
    if Monitor = 0 then
    begin
      Index := 0;
      for I := 0 to High(Sample.Layout.Items) do
        with Sample.Layout.Items[I].Bounds do
          if (X <= 0) and (Y <= 0) and (Int64(X) + W > 0) and (Int64(Y) + H > 0) then
          begin
            Index := I;
            Break;
          end;
    end;
    if (Index > High(Sample.Layout.Items)) or not DisplayArea(Sample.Layout, Index, R) then
      Exit(lsUnsupported);
  end
  else if Monitor > 0 then
    Exit(lsUnsupported);
  Scale := 1;
  if MaxW > 0 then
    Scale := Min(Scale, MaxW / R.W);
  if MaxH > 0 then
    Scale := Min(Scale, MaxH / R.H);
  W := Max(1, Trunc(R.W * Scale));
  H := Max(1, Trunc(R.H * Scale));
  Layout := SurfaceLayout(W, H);
  if Index >= 0 then
  begin
    SetLength(Layout.Items, 1);
    Layout.Items[0] := Sample.Layout.Items[Index];
    Layout.Items[0].Bounds := Layout.Bounds;
  end
  else if Length(Sample.Layout.Items) <> 0 then
  begin
    SetLength(Layout.Items, Length(Sample.Layout.Items));
    N := 0;
    for I := 0 to High(Sample.Layout.Items) do
    begin
      if not DisplayArea(Sample.Layout, I, D) then
        Exit(lsUnsupported);
      // TransformFrame samples floor(dest * source / destSize). Project
      // both source edges with ceil so the viewport matches those pixels.
      Projected.X := (Int64(D.X) * W + R.W - 1) div R.W;
      Projected.Y := (Int64(D.Y) * H + R.H - 1) div R.H;
      Projected.W := (Int64(D.X + D.W) * W + R.W - 1) div R.W - Projected.X;
      Projected.H := (Int64(D.Y + D.H) * H + R.H - 1) div R.H - Projected.Y;
      if ValidRect(Projected, W, H) then
      begin
        Layout.Items[N] := Sample.Layout.Items[I];
        Layout.Items[N].Bounds := Projected;
        Inc(N);
      end;
    end;
    SetLength(Layout.Items, N);
  end;
  if not ValidDisplayLayout(Layout) then
    Exit(lsUnsupported);
  Area := R;
  if (R.X = 0) and (R.Y = 0) and (W = Sample.Frame.Info.Width) and
     (H = Sample.Frame.Info.Height) and (R.W = W) and (R.H = H) then
  begin
    Frame := Sample.Frame;
    Exit(lsOk);
  end;
  Result := TransformFrame(Sample.Frame, R, W, H, Sample.Frame.Info.Format, Frame);
end;

procedure MapPosition(const Area: TLdRect; W, H, FrameW, FrameH: Integer;
  var X, Y: Word);
  function MapAxis(Value: Word; Origin, Extent, SourceSize, FrameSize: Integer): Word;
  var
    Pixel: Int64;
  begin
    if (SourceSize <= 1) or (FrameSize < 1) then
      Exit(0);
    Pixel := Origin + (Int64(Value) * (FrameSize - 1) div 65535) * Extent div FrameSize;
    // Native injectors floor the normalized value back to a source pixel.
    Result := Word((Pixel * 65535 + SourceSize - 2) div (SourceSize - 1));
  end;
begin
  X := MapAxis(X, Area.X, Area.W, W, FrameW);
  Y := MapAxis(Y, Area.Y, Area.H, H, FrameH);
end;

procedure MapPosition(const Area: TLdRect; W, H: Integer; var X, Y: Word);
begin
  MapPosition(Area, W, H, Area.W, Area.H, X, Y);
end;

// Keep the hotspot inside the selected display. Never send the position
// or shape of a cursor that belongs to a different display.
function ProjectCursor(const Value: TLdCursor; SourceW, SourceH: Integer;
  const Area: TLdRect; const Dest: TLdFrameInfo): TLdCursor;
var
  X, Y, W, H, SX, SY: Integer;
begin
  Result := Default(TLdCursor);
  if not ValidCursor(Value) then
    Exit;
  Result.VisibilityKnown := Value.VisibilityKnown;
  if not Value.Visible then
    Exit;
  X := (Int64(Value.X) * (SourceW - 1) + 32767) div 65535 - Area.X;
  Y := (Int64(Value.Y) * (SourceH - 1) + 32767) div 65535 - Area.Y;
  if (X < 0) or (Y < 0) or (X >= Area.W) or (Y >= Area.H) then
    Exit;
  Result := Value;
  Result.X := Int64(X) * 65535 div Max(1, Area.W - 1);
  Result.Y := Int64(Y) * 65535 div Max(1, Area.H - 1);
  W := Max(1, (Value.Width * Dest.Width + Area.W div 2) div Area.W);
  H := Max(1, (Value.Height * Dest.Height + Area.H div 2) div Area.H);
  if (W = Value.Width) and (H = Value.Height) then
    Exit;
  Result.Width := W;
  Result.Height := H;
  Result.HotX := Value.HotX * W div Value.Width;
  Result.HotY := Value.HotY * H div Value.Height;
  Result.PremultipliedBGRA := '';
  SetLength(Result.PremultipliedBGRA, W * H * 4);
  for Y := 0 to H - 1 do
  begin
    SY := Y * Value.Height div H;
    for X := 0 to W - 1 do
    begin
      SX := X * Value.Width div W;
      Move(Value.PremultipliedBGRA[1 + 4 * (SY * Value.Width + SX)],
        Result.PremultipliedBGRA[1 + 4 * (Y * W + X)], 4);
    end;
  end;
end;

// TransformFrame samples floor(destination * source / size). Project both
// edges with ceil and include both footprints when the cursor is painted.
function ProjectDamage(const Source: TLdFrameDamage; const Crop: TLdRect;
  const Info: TLdFrameInfo; const OldCursor, NewCursor: TLdRect;
  Base: QWord): TLdFrameDamage;
var
  N, I: Integer;
  Areas: TLdRects;
  procedure Add(const R: TLdRect);
  var
    A, D: TLdRect;
  begin
    if (R.W = 0) or not IntersectArea(R, Crop, A) then
      Exit;
    Dec(A.X, Crop.X);
    Dec(A.Y, Crop.Y);
    D.X := (Int64(A.X) * Info.Width + Crop.W - 1) div Crop.W;
    D.Y := (Int64(A.Y) * Info.Height + Crop.H - 1) div Crop.H;
    D.W := (Int64(A.X + A.W) * Info.Width + Crop.W - 1) div Crop.W - D.X;
    D.H := (Int64(A.Y + A.H) * Info.Height + Crop.H - 1) div Crop.H - D.Y;
    if (D.W = 0) or (D.H = 0) then
      Exit;
    Areas[N] := D;
    Inc(N);
  end;
begin
  Result := Default(TLdFrameDamage);
  SetLength(Areas, Length(Source.Areas) + 2);
  N := 0;
  for I := 0 to High(Source.Areas) do
    Add(Source.Areas[I]);
  Add(OldCursor);
  Add(NewCursor);
  if N > LDMaxPatches then
    Exit;
  Result.BaseSequence := Base;
  if N = 0 then
    Result.Kind := dkUnchanged
  else
    Result.Kind := dkRegions;
  SetLength(Areas, N);
  Result.Areas := Areas;
end;

end.

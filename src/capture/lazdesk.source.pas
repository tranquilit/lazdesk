unit lazdesk.source;

{$mode objfpc}{$H+}{$B-}

interface

uses
  lazdesk.core,
  lazdesk.capture;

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

end.

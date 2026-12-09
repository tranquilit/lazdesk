program test_display_layout;

{$mode objfpc}{$H+}{$B-}

uses
  SysUtils, lazdesk.core, lazdesk.capture, lazdesk.source,
  lazdesk.serialization;

procedure Check(Value: Boolean; const Reason: string);
begin
  if not Value then
    raise ELazDesk.Create(Reason);
end;

var
  Sample: TLdCaptureSample;
  F: TLdFrame;
  Layout, Decoded: TLdDisplayLayout;
  Area, FirstArea, SecondArea: TLdRect;
  NX, NY: Word;
  I, SourceX: Integer;
  Wire: RawByteString;
begin
  Sample := Default(TLdCaptureSample);
  Sample.Frame := NewFrame(11, 6, pfRGB24, 1, 0);
  Sample.Layout := SurfaceLayout(11, 6);
  Sample.Layout.Bounds.X := -5;
  SetLength(Sample.Layout.Items, 2);
  for I := 0 to 1 do
  begin
    Sample.Layout.Items[I].Id := QWord(100 + I);
    Sample.Layout.Items[I].Name := 'Display ' + IntToStr(I + 1);
    Sample.Layout.Items[I].Bounds.Y := 0;
    Sample.Layout.Items[I].Bounds.H := 6;
    Sample.Layout.Items[I].PixelHeight := 6;
  end;
  Sample.Layout.Items[0].Bounds.X := -5;
  Sample.Layout.Items[0].Bounds.W := 5;
  Sample.Layout.Items[0].PixelWidth := 5;
  Sample.Layout.Items[1].Bounds.X := 0;
  Sample.Layout.Items[1].Bounds.W := 6;
  Sample.Layout.Items[1].PixelWidth := 6;
  Check(ValidCaptureSample(Sample), 'Valid dual source');
  Require(SelectFrame(Sample, -1, 7, 0, F, Area, Layout), 'Scaled desktop');
  Check((Layout.Width = F.Info.Width) and (Layout.Height = F.Info.Height),
    'Layout and pixel geometry differ');
  Check(Length(Layout.Items) = 2, 'Display list lost');
  Check(DisplayArea(Layout, 0, FirstArea) and DisplayArea(Layout, 1, SecondArea),
    'Invalid projected display');
  Check((FirstArea.W = 4) and (SecondArea.X = 4) and (SecondArea.W = 3),
    'Noninteger resize boundary must follow nearest-neighbour sampling');
  Check(MapViewportPoint(SecondArea, Layout.Width, Layout.Height, 0, 0, 100, 100,
    NX, NY), 'Viewport coordinate');
  MapPosition(Area, Sample.Frame.Info.Width, Sample.Frame.Info.Height,
    F.Info.Width, F.Info.Height, NX, NY);
  SourceX := Int64(NX) * (Sample.Frame.Info.Width - 1) div 65535;
  Check((SourceX = 6) and (SourceX >= 5), 'Click crossed display seam');
  Wire := PackDisplayLayout(Layout);
  Check(UnpackDisplayLayout(Wire, Decoded) and SameDisplayLayout(Layout, Decoded),
    'Layout serialization');
  Decoded.Items[0].Id := 999;
  Check(not SameDisplayLayout(Layout, Decoded), 'Identity-only change ignored');
  Require(SelectFrame(Sample, 0, 0, 0, F, Area, Layout), 'Primary selection');
  Check((Length(Layout.Items) = 1) and (Layout.Items[0].Id = 101) and
    (Layout.Width = 6) and (Area.X = 5), 'Primary leaked another display');
  Require(SelectFrame(Sample, 1, 0, 0, F, Area, Layout), 'First selection');
  Check((Length(Layout.Items) = 1) and (Layout.Items[0].Id = 100) and
    (Layout.Items[0].Bounds.X = 0), 'Selected display metadata');
  Require(SelectFrame(Sample, -1, 1, 1, F, Area, Layout), 'Tiny desktop');
  Check((Length(Layout.Items) = 1) and (Layout.Items[0].Id = 100),
    'Do not advertise displays with no sampled pixels');
  Sample.Layout := SurfaceLayout(11, 6);
  Require(SelectFrame(Sample, -1, 7, 0, F, Area, Layout), 'Opaque source');
  Check(Length(Layout.Items) = 0, 'Invented physical displays');
  Check(SelectFrame(Sample, 1, 7, 0, F, Area, Layout) = lsUnsupported,
    'Opaque source must not silently select a display');
  WriteLn('PASS: display identity, projection, coordinate mapping, opaque sources and serialization');
end.

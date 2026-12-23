program test_bgrx_convert;
{$mode objfpc}{$H+}{$pointermath on}
uses
  SysUtils, kvm_frame, kvm_bgrx_convert;

procedure Check(B: Boolean; const Msg: string);
begin
  if not B then raise Exception.Create(Msg);
end;

var
  Source: array of Byte;
  SW, SH, Stride: Integer;

// Independent floating-point reference, pixel centres and clamped edges.
function Reference(X, Y, C, W, H: Integer; Nearest: Boolean): Double;
var
  FX, FY: Double;
  X0, Y0, X1, Y1: Integer;
  function P(AX, AY: Integer): Double;
  begin Result := Source[AY * Stride + AX * 4 + 2 - C]; end;
begin
  if Nearest or ((W = SW) and (H = SH)) then
    Exit(P(X * SW div W, Y * SH div H));
  FX := (X + 0.5) * SW / W - 0.5; if FX < 0 then FX := 0; if FX > SW - 1 then FX := SW - 1;
  FY := (Y + 0.5) * SH / H - 0.5; if FY < 0 then FY := 0; if FY > SH - 1 then FY := SH - 1;
  X0 := Trunc(FX); Y0 := Trunc(FY);
  X1 := X0; if X1 < SW - 1 then Inc(X1);
  Y1 := Y0; if Y1 < SH - 1 then Inc(Y1);
  FX := FX - X0; FY := FY - Y0;
  Result := (P(X0,Y0)*(1-FX)+P(X1,Y0)*FX)*(1-FY)+(P(X0,Y1)*(1-FX)+P(X1,Y1)*FX)*FY;
end;

procedure Verify(const F: TRgbFrame; W, H: Integer; Nearest: Boolean);
var X, Y, C: Integer; Limit: Double;
begin
  Check((F.Width = W) and (F.Height = H) and (Length(F.RGB) = W * H * 3), 'Output geometry');
  Limit := 0;
  if not Nearest and ((W <> SW) or (H <> SH)) then Limit := 3; // 8-bit weights
  for Y := 0 to H - 1 do for X := 0 to W - 1 do for C := 0 to 2 do
    Check(Abs(Ord(F.RGB[(Y*W+X)*3+C+1]) - Reference(X,Y,C,W,H,Nearest)) <= Limit,
      Format('Pixel %d,%d channel %d (%dx%d to %dx%d)',[X,Y,C,SW,SH,W,H]));
end;

var
  C, Fresh: TKvmBgrxConverter;
  F, G, Old: TRgbFrame;
  I, Round, W, H, N: Integer;
  Nearest: Boolean;
  Saved: RawByteString;
begin
  RandSeed := 93;
  for N := 1 to 150 do
  begin
    SW := 1 + Random(40); SH := 1 + Random(40);
    if N mod 5 = 0 then begin W := SW; H := SH; end
    else begin W := 1 + Random(50); H := 1 + Random(50); end;
    if N mod 7 = 0 then W := SW;
    Nearest := Odd(N);
    Stride := SW * 4 + 4 * Random(3);
    SetLength(Source, Stride * SH);
    for I := 0 to High(Source) do Source[I] := Random(256);
    C := TKvmBgrxConverter.Create;
    try
      F := Default(TRgbFrame);
      for Round := 0 to 6 do
      begin
        Old := F; Saved := Copy(F.RGB, 1, Length(F.RGB));
        if Round > 1 then // sparse changes; round 1 is unchanged
          for I := 1 to Random(4) do Source[Random(Length(Source))] := Random(256);
        Check(C.Convert(@Source[0],Stride,SW,SH,W,H,Nearest,F),'Conversion refused');
        Verify(F,W,H,Nearest);
        Check(Old.RGB = Saved,'A previously returned frame was modified');
        if (Round = 1) and ((W <> SW) or (H <> SH)) then
          Check(Pointer(F.RGB) = Pointer(Old.RGB),'Unchanged source was reconverted');
        Fresh := TKvmBgrxConverter.Create;
        try
          G := Default(TRgbFrame);
          Check(Fresh.Convert(@Source[0],Stride,SW,SH,W,H,Nearest,G),'Fresh conversion refused');
          Check(G.RGB = F.RGB,'Row reuse differs from a complete conversion');
        finally Fresh.Free; end;
      end;
      Check(not C.Convert(@Source[0],SW*4-1,SW,SH,W,H,Nearest,F),'Short stride accepted');
      Check(not C.Convert(nil,Stride,SW,SH,W,H,Nearest,F),'Missing source accepted');
    finally C.Free; end;
  end;
  WriteLn('PASS: BGRX conversion, filtering, exact row reuse and immutable frames');
end.

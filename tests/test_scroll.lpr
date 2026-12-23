program test_scroll;

{$mode objfpc}{$H+}
{$pointermath on}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, Math, lazdesk.core, lazdesk.codec, lazdesk.compositor,
  lazdesk.delta, lazdesk.serialization, lazdesk.scroll, lazdesk.tiles;

procedure Check(OK: Boolean; const Reason: string);
begin
  if not OK then raise Exception.Create(Reason);
end;

function Rect(X,Y,W,H: Integer): TLdRect;
begin
  Result.X := X; Result.Y := Y; Result.W := W; Result.H := H;
end;

procedure Fill(var F: TLdFrame; const R: TLdRect; Value: Byte);
var Y: Integer;
begin
  UniqueString(F.Pixels);
  for Y := R.Y to R.Y+R.H-1 do
    FillChar(F.Pixels[1+Y*F.Info.Stride+R.X*3],R.W*3,Value);
end;

// Lines of "text" 11 rows high separated by 5 blank rows.
procedure WriteText(var F: TLdFrame; const R: TLdRect);
var X, Y: Integer;
begin
  Fill(F,R,255);
  for Y := R.Y to R.Y+R.H-1 do
    if Y mod 16 < 11 then
      for X := R.X div 8 to (R.X+R.W) div 8-1 do
        if (X*8 >= R.X) and (Random(4) = 0) then
          FillChar(F.Pixels[1+Y*F.Info.Stride+X*24],9,Random(200));
end;

procedure Scroll(var F: TLdFrame; const Pane: TLdRect; Distance: Integer);
var
  Old: RawByteString;
  Y, Source: Integer;
  Fresh: TLdRect;
begin
  Old := F.Pixels;
  Fresh := Pane;
  Fresh.H := Abs(Distance);
  if Distance < 0 then Fresh.Y := Pane.Y+Pane.H-Fresh.H;
  WriteText(F,Fresh);
  for Y := Pane.Y to Pane.Y+Pane.H-1 do
  begin
    Source := Y-Distance;
    if (Source < Pane.Y) or (Source >= Pane.Y+Pane.H) then Continue;
    Move(Old[1+Source*F.Info.Stride+Pane.X*3],
      F.Pixels[1+Y*F.Info.Stride+Pane.X*3],Pane.W*3);
  end;
end;

function RestArea(const D: TLdEncodedUpdate): Int64;
var I: Integer;
begin
  Result := 0;
  for I := 0 to High(D.Patches) do
    Inc(Result,Int64(D.Patches[I].Area.W)*D.Patches[I].Area.H);
end;

// The update goes through its wire form, as for a real viewer.
procedure Verify(const D: TLdEncodedUpdate; const Old, Current: TLdFrame; const Name: string);
var
  Comp: ILdCompositor;
  U: TLdEncodedUpdate;
  F: TLdFrame;
begin
  if Length(D.Moves) > 0 then Check(UnpackMoveDelta(PackMoveDelta(D),U),Name+': wire')
  else Check(UnpackDelta(PackDelta(D),U),Name+': wire');
  Comp := CreateCompositor;
  Require(Comp.Reset(Old),'Base');
  Require(ApplyEncodedDelta(U,CreateDecoder(lcRle),Comp),Name+': apply');
  Check(Comp.Snapshot(F) and (F.Pixels = Current.Pixels) and
    (F.Info.Sequence = Current.Info.Sequence),Name+': composed pixels');
end;

type
  TBench = class
    Cache: TLdTileCache;
    Encoder: ILdEncoder;
    Layout: TLdDisplayLayout;
    constructor Create(const Base: TLdFrame);
    destructor Destroy; override;
    procedure Next(var F: TLdFrame);
    function Delta(Base: QWord): TLdEncodedUpdate;
  end;

constructor TBench.Create(const Base: TLdFrame);
begin
  Encoder := CreateEncoder(lcRle);
  Cache := TLdTileCache.Create(128);
  Cache.Scrolling := True;
  Layout := SurfaceLayout(Base.Info.Width,Base.Info.Height);
  Require(Cache.Update(Base,Encoder,Default(TLdFrameDamage),Layout),'Base');
end;

destructor TBench.Destroy;
begin
  Cache.Free;
  inherited;
end;

procedure TBench.Next(var F: TLdFrame);
begin
  Inc(F.Info.Sequence);
  Require(Cache.Update(F,Encoder,Default(TLdFrameDamage),Layout),'Update');
end;

function TBench.Delta(Base: QWord): TLdEncodedUpdate;
begin
  Require(Cache.BuildDelta(Encoder,Base,LDMaxPayload-8,Result),'Delta');
end;

function Desktop(out Pane: TLdRect): TLdFrame;
begin
  Result := NewFrame(1280,768,pfBGR24,1,1);
  WriteText(Result,Rect(0,0,1280,768));
  Fill(Result,Rect(0,0,1280,60),40);
  Pane := Rect(300,90,800,600);
  Fill(Result,Rect(1100,90,16,600),200);
end;

procedure TestPane(Distance: Integer);
var
  T: TBench;
  A, B, C: TLdFrame;
  Pane: TLdRect;
  U: TLdEncodedUpdate;
  Name: string;
  Encoded: QWord;
begin
  Name := 'Pane '+IntToStr(Distance);
  A := Desktop(Pane);
  T := TBench.Create(A);
  try
    B := A;
    Scroll(B,Pane,Distance);
    Fill(B,Rect(1102,200+Distance,12,80),90); // scroll bar
    Fill(B,Rect(600,400,12,19),7);            // cursor drawn in the image
    T.Next(B);
    Check(T.Cache.Stats.ScrolledImages = 1,Name+': not detected');
    U := T.Delta(1);
    Check((Length(U.Moves) > 0) and (RestArea(U)*3 < 800*600),Name+': rest too large');
    Verify(U,A,B,Name);
    // Another viewer reuses the same patches.
    Encoded := T.Cache.Stats.GroupedRegionsEncoded;
    U := T.Delta(1);
    Check(T.Cache.Stats.GroupedRegionsEncoded = Encoded,Name+': encoded twice');
    Verify(U,A,B,Name+' second viewer');
    // Images without any change in between, before and after a scroll.
    C := B;
    T.Next(C);
    Verify(T.Delta(1),A,C,Name+' idle after');
    Check(Length(T.Delta(1).Moves) > 0,Name+': lost by an idle image');
    A := C;
    Scroll(C,Pane,Distance);
    T.Next(C);
    U := T.Delta(2);
    Check(Length(U.Moves) > 0,Name+': idle image not equivalent');
    Verify(U,B,C,Name+' idle before');
    // A late viewer has different pixels: an ordinary delta is needed.
    U := T.Delta(1);
    Check(Length(U.Moves) = 0,Name+': move from a wrong image');
    // The next change ends the shortcut for older viewers.
    A := C;
    Fill(C,Rect(4,4,4,4),1);
    T.Next(C);
    Check(Length(T.Delta(3).Moves) = 0,Name+': outdated move');
    Verify(T.Delta(4),A,C,Name+' after');
  finally
    T.Free;
  end;
end;

procedure TestRefused;
var
  T: TBench;
  A, B: TLdFrame;
  Pane: TLdRect;
begin
  A := Desktop(Pane);
  T := TBench.Create(A);
  try
    B := A;
    WriteText(B,Pane); // other text, same look
    T.Next(B);
    Verify(T.Delta(1),A,B,'New text');
    A := B;
    Fill(B,Pane,128);
    T.Next(B);
    Verify(T.Delta(2),A,B,'Uniform');
    A := B;
    Fill(B,Pane,130);
    T.Next(B);
    Verify(T.Delta(3),A,B,'Uniform twice');
    Check(T.Cache.Stats.ScrolledImages = 0,'False scroll');
    T.Cache.Scrolling := False;
    WriteText(B,Pane);
    T.Next(B);
    Scroll(B,Pane,48);
    T.Next(B);
    Check(T.Cache.Stats.ScrolledImages = 0,'Disabled option');
  finally
    T.Free;
  end;
end;

// The reduced search after a film still finds a scroll, a few images later.
procedure TestAfterFilm;
var
  T: TBench;
  A, B: TLdFrame;
  Pane: TLdRect;
  I: Integer;
begin
  A := Desktop(Pane);
  T := TBench.Create(A);
  try
    B := A;
    for I := 1 to 20 do
    begin
      WriteText(B,Pane);
      T.Next(B);
    end;
    Check(T.Cache.Stats.ScrolledImages = 0,'Film taken for a scroll');
    for I := 1 to 8 do
    begin
      A := B;
      Scroll(B,Pane,-32);
      T.Next(B);
      Verify(T.Delta(A.Info.Sequence),A,B,'After film');
    end;
    Check(T.Cache.Stats.ScrolledImages >= 5,'Scroll after a film');
  finally
    T.Free;
  end;
end;

procedure TestDisplays;
var
  T: TBench;
  A, B: TLdFrame;
  U: TLdEncodedUpdate;
begin
  A := NewFrame(1500,700,pfBGR24,1,1);
  WriteText(A,Rect(0,0,1500,700));
  T := TBench.Create(A);
  try
    SetLength(T.Layout.Items,2);
    T.Layout.Items[0].Bounds := Rect(0,0,700,700);
    T.Layout.Items[1].Bounds := Rect(700,100,800,600);
    T.Layout.Items[0].Id := 1;
    T.Layout.Items[1].Id := 2;
    B := A;
    T.Next(B); // new layout: new base
    A := B;
    Scroll(B,Rect(710,150,700,500),-64);
    T.Next(B);
    U := T.Delta(2);
    Check(Length(U.Moves) > 0,'Second display not detected');
    Verify(U,A,B,'Second display');
  finally
    T.Free;
  end;
end;

// Any pane, distance and noise around: the result must always be exact.
procedure TestRandom;
var
  T: TBench;
  A, B: TLdFrame;
  Pane: TLdRect;
  U: TLdEncodedUpdate;
  I, J, Distance, Found: Integer;
begin
  A := NewFrame(1021,701,pfBGR24,1,1);
  WriteText(A,Rect(0,0,1021,701));
  T := TBench.Create(A);
  Found := 0;
  try
    for I := 1 to 120 do
    begin
      B := A;
      for J := 0 to Random(2) do
      begin
        Pane.X := Random(500);
        Pane.Y := Random(300);
        Pane.W := 100+Random(1021-Pane.X-100);
        Pane.H := 200+Random(701-Pane.Y-200);
        Distance := 1+Random(150);
        if Random(2) = 0 then Distance := -Distance;
        Scroll(B,Pane,Distance);
      end;
      for J := 1 to Random(6) do
        Fill(B,Rect(Random(900),Random(600),1+Random(120),1+Random(100)),Random(256));
      T.Next(B);
      // Everything changed: the planner sends a complete image.
      if T.Cache.BuildDelta(T.Encoder,A.Info.Sequence,LDMaxPayload-8,U) = lsOk then
      begin
        if Length(U.Moves) > 0 then Inc(Found);
        Verify(U,A,B,'Random '+IntToStr(I));
      end;
      A := B;
    end;
  finally
    T.Free;
  end;
  Check(Found >= 40,'Scrolls missed: '+IntToStr(Found));
end;

procedure TestBounds;
var
  A, B: TLdFrame;
  C, Rest: TLdRects;
  Moves: TLdMoves;
begin
  A := NewFrame(256,256,pfBGR24,1,1);
  B := NewFrame(256,200,pfBGR24,1,1);
  C := nil;
  Check(not FindScroll(A,A,C,0,Moves,Rest),'No column');
  SetLength(C,1);
  C[0] := Rect(0,0,256,256);
  Check(not FindScroll(A,B,C,0,Moves,Rest),'Other geometry');
  C[0] := Rect(200,0,100,256);
  Check(not FindScroll(A,A,C,0,Moves,Rest),'Column outside');
  C[0] := Rect(0,0,256,256);
  Check(not FindScroll(A,A,C,0,Moves,Rest),'Identical images');
end;

begin
  RandSeed := 5;
  TestBounds;
  TestPane(48);
  TestPane(-48);
  TestPane(3);
  TestPane(-133);
  TestRefused;
  TestAfterFilm;
  TestDisplays;
  TestRandom;
  WriteLn('PASS: scroll detection, exact composition, idle/late viewers and refusals');
end.

program test_moves;

{$mode objfpc}{$H+}
{$pointermath on}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.codec, lazdesk.codec.jpeg, lazdesk.compositor,
  lazdesk.delta, lazdesk.serialization, lazdesk.processing;

procedure Check(OK: Boolean; const Reason: string);
begin
  if not OK then raise Exception.Create(Reason);
end;

function Rect(X,Y,W,H: Integer): TLdRect;
begin
  Result.X := X; Result.Y := Y; Result.W := W; Result.H := H;
end;

function Shift(const Area: TLdRect; SourceX, SourceY: Integer): TLdMove;
begin
  Result.Area := Area;
  Result.SourceX := SourceX;
  Result.SourceY := SourceY;
end;

function Noise(W, H: Integer; Sequence: QWord): TLdFrame;
var I: Integer;
begin
  Result := NewFrame(W,H,pfBGR24,Sequence,Sequence);
  for I := 1 to Length(Result.Pixels) do Result.Pixels[I] := AnsiChar(Random(256));
end;

// Reference implementation: read everything from an untouched copy.
procedure SlowMove(var F: TLdFrame; const M: TLdMove);
var
  Old: RawByteString;
  Y: Integer;
begin
  Old := F.Pixels;
  UniqueString(F.Pixels);
  for Y := 0 to M.Area.H-1 do
    Move(Old[1+(M.SourceY+Y)*F.Info.Stride+M.SourceX*3],
      F.Pixels[1+(M.Area.Y+Y)*F.Info.Stride+M.Area.X*3],M.Area.W*3);
end;

procedure TestMove;
var
  A, B, C: TLdFrame;
  M: TLdMove;
  I: Integer;
begin
  A := Noise(97,83,1);
  for I := 1 to 300 do
  begin
    M.Area := Rect(Random(50),Random(40),1+Random(47),1+Random(43));
    M.SourceX := Random(97-M.Area.W+1);
    M.SourceY := Random(83-M.Area.H+1);
    if (M.SourceX=M.Area.X) and (M.SourceY=M.Area.Y) then Continue;
    B := A;
    C := A;
    Require(ApplyMove(B,M),'move');
    SlowMove(C,M);
    Check(B.Pixels=C.Pixels,'Overlapping move');
  end;
  B := Noise(97,83,1);
  Check(ApplyMove(B,Shift(Rect(0,0,10,10),88,0))=lsInvalid,'Source outside');
  Check(ApplyMove(B,Shift(Rect(0,74,10,10),0,0))=lsInvalid,'Target outside');
  Check(ApplyMove(B,Shift(Rect(5,5,10,10),5,5))=lsInvalid,'Identity');
end;

function Sample(out A, B: TLdFrame; Codec: TLdCodec): TLdEncodedUpdate;
var
  M: TLdMove;
  Regions: TLdRects;
begin
  A := Noise(320,200,7);
  B := A;
  Result := Default(TLdEncodedUpdate);
  SetLength(Result.Moves,2);
  Result.Moves[0] := Shift(Rect(0,20,128,120),0,60);
  Result.Moves[1] := Shift(Rect(128,80,192,120),128,20);
  for M in Result.Moves do SlowMove(B,M);
  B.Info.Sequence := 9;
  B.Info.TimeMs := 9;
  SetLength(Regions,1);
  Regions[0] := Rect(0,140,128,60);
  FillChar(B.Pixels[1+150*B.Info.Stride],300,77); // inside the patch
  Result.BaseSequence := 7;
  Result.Sequence := 9;
  Result.TimeMs := 9;
  Require(EncodeFrameRegions(CreateEncoder(Codec),B,Regions,Result.Patches),'encode');
end;

procedure TestWire;
var
  A, B: TLdFrame;
  U, V: TLdEncodedUpdate;
  Wire, Bad: RawByteString;
  I: Integer;
begin
  U := Sample(A,B,lcRle);
  Check(PackDelta(U)='','Moves silently lost by an ordinary delta');
  Wire := PackMoveDelta(U);
  Check((Wire<>'') and UnpackMoveDelta(Wire,V) and (Length(V.Moves)=2) and
    (Length(V.Patches)=1) and (V.BaseSequence=7) and (V.Sequence=9) and
    CompareMem(@U.Moves[1],@V.Moves[1],SizeOf(TLdMove)),'Round trip');
  Check(not UnpackDelta(Wire,V),'Moves accepted as an ordinary delta');
  for I := 0 to Length(Wire)-1 do
    if (I < 100) or (I > Length(Wire)-60) then
      Check(not UnpackMoveDelta(Copy(Wire,1,I),V),'Truncated body');
  Check(not UnpackMoveDelta(Wire+#0,V),'Trailing byte');
  // Every coordinate of the last move, made too large.
  for I := 1 to 6 do
  begin
    Bad := Wire;
    Put32(Bad,Length(Bad)-4*I+1,LDMaxSide);
    Check(not UnpackMoveDelta(Bad,V),'Move outside');
    Put32(Bad,Length(Bad)-4*I+1,High(Cardinal));
    Check(not UnpackMoveDelta(Bad,V),'Negative move');
  end;
  // A scroll can reveal pixels already right: no patch at all.
  U.Patches := nil;
  Wire := PackMoveDelta(U);
  Check(UnpackMoveDelta(Wire,V) and (Length(V.Patches)=0),'Move without patch');
  U.Moves := nil;
  Check(PackMoveDelta(U)='','Empty update');
end;

procedure TestCompose(Pooled: Boolean; Codec: TLdCodec; ForcePascal: Boolean);
var
  A, B, C, Kept: TLdFrame;
  Before: RawByteString;
  U: TLdEncodedUpdate;
  Comp: ILdCompositor;
  Decoder: ILdDecoder;
  Y: Integer;
begin
  U := Sample(A,B,Codec);
  if Pooled then Comp := CreatePooledCompositor else Comp := CreateCompositor;
  if Codec=lcJpeg then Decoder := CreateJpegDecoder(ForcePascal)
  else Decoder := CreateDecoder(Codec);
  Require(Comp.Reset(A),'base');
  Check(Comp.Snapshot(Kept),'snapshot');
  Before := Kept.Pixels;
  UniqueString(Before);
  Require(ApplyEncodedDelta(U,Decoder,Comp),'apply');
  Check(Comp.Snapshot(C) and (C.Info.Sequence=9),'result');
  Check(Kept.Pixels=Before,'A published image was modified');
  for Y := 0 to 199 do
    if (Codec=lcRle) or (Y<140) then
      Check(SamePixels(@C.Pixels[1+Y*C.Info.Stride],@B.Pixels[1+Y*C.Info.Stride],C.Info.Stride),
        'Composed row '+IntToStr(Y));
  // The whole batch is refused before touching the base.
  U.BaseSequence := 9;
  U.Sequence := 10;
  U.Patches := nil;
  U.Moves[1].SourceY := 150;
  Check(ApplyEncodedDelta(U,Decoder,Comp)<>lsOk,'Invalid move accepted');
  Check(Comp.Snapshot(Kept) and (Kept.Pixels=C.Pixels) and (Kept.Info.Sequence=9),
    'Base damaged by a refused update');
end;

begin
  RandSeed := 11;
  TestMove;
  TestWire;
  TestCompose(False,lcRle,False);
  TestCompose(True,lcRle,False);
  TestCompose(False,lcJpeg,False);
  TestCompose(True,lcJpeg,False);
  TestCompose(True,lcJpeg,True);
  WriteLn('PASS: moves, wire bounds, composition and immutability');
end.

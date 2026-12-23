program test_tiles;

{$mode objfpc}{$H+}
{$pointermath on}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.codec, lazdesk.compositor,
  lazdesk.delta, lazdesk.tiles;

procedure Check(OK: Boolean; const Reason: string);
begin
  if not OK then raise Exception.Create(Reason);
end;

procedure TestSamePixels;
var
  A, B: array[0..199] of Byte;
  Start, Other, N, I: Integer;
begin
  for I := 0 to High(A) do A[I] := (I * 7) and 255;
  // Every length across the 32-byte step, unaligned on either side.
  for Start := 0 to 8 do
    for Other := 0 to 8 do
      for N := 0 to 100 do
      begin
        FillChar(B, SizeOf(B), 255);
        Move(A[Start], B[Other], N);
        Check(SamePixels(@A[Start], @B[Other], N), 'Equal rows differ');
        for I := 0 to N-1 do
        begin
          B[Other+I] := B[Other+I] xor 128;
          Check(not SamePixels(@A[Start], @B[Other], N), 'Missed one changed byte');
          B[Other+I] := B[Other+I] xor 128;
        end;
      end;
end;

function Rect(X,Y,W,H: Integer): TLdRect;
begin
  Result.X := X; Result.Y := Y; Result.W := W; Result.H := H;
end;

procedure Paint(var F: TLdFrame; const R: TLdRect; Value: Byte);
var Y: Integer;
begin
  UniqueString(F.Pixels);
  for Y := R.Y to R.Y+R.H-1 do
    FillChar(F.Pixels[1+Y*F.Info.Stride+R.X*3],R.W*3,Value);
  Inc(F.Info.Sequence);
end;

procedure Verify(const D: TLdEncodedUpdate; const Old, Current: TLdFrame);
var
  Comp: ILdCompositor;
  F: TLdFrame;
begin
  Comp := CreateCompositor;
  Require(Comp.Reset(Old),'Base');
  Require(ApplyEncodedDelta(D,CreateDecoder(lcRle),Comp),'Apply');
  Check(Comp.Snapshot(F) and (F.Pixels=Current.Pixels) and
    (F.Info.Sequence=Current.Info.Sequence),'Composed pixels');
end;

// One display follows the same path as several.
procedure TestSingleDisplay;
var
  Cache: TLdTileCache;
  Encoder: ILdEncoder;
  L: TLdDisplayLayout;
  A, B, C, D: TLdFrame;
  U: TLdEncodedUpdate;
begin
  Encoder := CreateEncoder(lcRle);
  Cache := TLdTileCache.Create(128);
  try
    A := NewFrame(1280,768,pfRGB24,1,1);
    L := SurfaceLayout(1280,768);
    Require(Cache.Update(A,Encoder,Default(TLdFrameDamage),L),'Base');
    Check((Cache.Stats.PartitionGroups=1) and (Cache.Stats.GridTiles=60),'Grid');
    // A window of 6 x 4 tiles: one patch, encoded only once it is requested.
    B := A;
    Paint(B,Rect(128,128,768,512),90);
    Require(Cache.Update(B,Encoder,Default(TLdFrameDamage),L),'Window');
    Check((Cache.Stats.EncodedTiles=0) and (Cache.Stats.GroupedRegionsEncoded=0),
      'Encoded before any viewer needed it');
    Require(Cache.BuildDelta(Encoder,1,LDMaxPayload-8,U,80),'Window delta');
    Check((Length(U.Patches)=1) and (U.Patches[0].Area.W=768) and
      (U.Patches[0].Area.H=512),'Window not grouped');
    Verify(U,A,B);
    // Two distant tiles stay two patches; an older viewer gets all changes.
    C := B;
    Paint(C,Rect(0,0,2,2),10);
    Paint(C,Rect(1270,760,2,2),10);
    Require(Cache.Update(C,Encoder,Default(TLdFrameDamage),L),'Distant tiles');
    Require(Cache.BuildDelta(Encoder,2,LDMaxPayload-8,U,80),'Distant delta');
    Check(Length(U.Patches)=2,'Distant tiles merged');
    Verify(U,B,C);
    Require(Cache.BuildDelta(Encoder,1,LDMaxPayload-8,U,100),'Older viewer');
    Verify(U,A,C);
    // Nearly everything changed: refused before encoding anything.
    D := C;
    Paint(D,Rect(0,40,1280,728),50);
    Require(Cache.Update(D,Encoder,Default(TLdFrameDamage),L),'Page');
    Check(Cache.BuildDelta(Encoder,4,LDMaxPayload-8,U,80)=lsFull,'Dense page');
    Check((Cache.Stats.DenseFallbacks=1) and (Cache.Stats.GroupedRegionsEncoded<=2),
      'Dense page encoded twice');
    // The full image becomes the reference: no new baseline is needed.
    A := D;
    Paint(A,Rect(300,300,2,2),10);
    Require(Cache.Update(A,Encoder,Default(TLdFrameDamage),L),'After full');
    Require(Cache.BuildDelta(Encoder,D.Info.Sequence,LDMaxPayload-8,U,80),'After full delta');
    Verify(U,D,A);
    Check(Cache.Update(A,Encoder,Default(TLdFrameDamage),L)=lsInvalid,'Repeated sequence');
  finally
    Cache.Free;
  end;
end;

begin
  TestSamePixels;
  TestSingleDisplay;
  WriteLn('PASS: tile comparison, single display, grouping, lazy encoding and dense fallback');
end.

program delta_roundtrip;

{$mode objfpc}
{$H+}

uses
  SysUtils,
  lazdesk.core,
  lazdesk.codec,
  lazdesk.processing,
  lazdesk.delta,
  lazdesk.tiles,
  lazdesk.compositor,
  lazdesk.renderer.ppm;

// Two consumers at different sequences reconstruct the same final frame.
// The initial full frame is followed by cached independently coded tiles.
procedure PaintSquare(var Frame: TLdFrame; X, Y: Integer; Value: Byte);
var
  Area: TLdRect;
  Patch: TLdFrame;
begin
  Area.X := X;
  Area.Y := Y;
  Area.W := 32;
  Area.H := 32;
  Patch := NewFrame(Area.W, Area.H, Frame.Info.Format,
    Frame.Info.Sequence, Frame.Info.TimeMs);
  FillChar(Patch.Pixels[1], Length(Patch.Pixels), Value);
  Require(ApplyPatch(Frame, Area, Patch), 'paint region');
end;

procedure CatchUp(const Snapshot: TLdTileSnapshot; Base: QWord;
  const Decoder: ILdDecoder; const Target: ILdCompositor);
var
  Delta: TLdEncodedUpdate;
  Patch: TLdEncodedPatch;
  Bytes: Int64;
begin
  Require(TileDelta(Snapshot, Base, LDMaxPayload, Delta), 'select tiles');
  Require(ApplyEncodedDelta(Delta, Decoder, Target), 'apply delta');
  Bytes := 0;
  for Patch in Delta.Patches do
    Inc(Bytes, Length(Patch.Encoded.Data));
  WriteLn('Reference ', Base, ' -> ', Delta.Sequence, ': ',
    Length(Delta.Patches), ' tiles, ', Bytes, ' encoded pixel bytes');
end;

procedure Run;
var
  Cache: TLdTileCache;
  Encoder: ILdEncoder;
  Decoder: ILdDecoder;
  Fast, Slow: ILdCompositor;
  Original, Current, Rebuilt: TLdFrame;
  Snapshot: TLdTileSnapshot;
  Full: TLdEncoded;
begin
  Encoder := CreateEncoder(lcRle);
  Decoder := CreateDecoder(lcRle);
  Fast := CreatePooledCompositor;
  Slow := CreatePooledCompositor;
  Cache := TLdTileCache.Create(64);
  try
    Current := NewFrame(256, 192, pfRGB24, 1, GetTickCount64);
    FillChar(Current.Pixels[1], Length(Current.Pixels), 32);
    SavePpm('delta-before.ppm', Current);
    Require(Cache.Update(Current, Encoder, Snapshot), 'baseline');
    Require(Encoder.Encode(Current, Full), 'encode initial full frame');
    Require(Decoder.Decode(Full, Original), 'decode initial full frame');
    Require(Fast.Reset(Original), 'fast baseline');
    Require(Slow.Reset(Original), 'slow baseline');

    Inc(Current.Info.Sequence);
    PaintSquare(Current, 0, 0, 210);
    Require(Cache.Update(Current, Encoder, Snapshot), 'update 2');
    CatchUp(Snapshot, 1, Decoder, Fast);

    Inc(Current.Info.Sequence);
    PaintSquare(Current, 128, 64, 120);
    Require(Cache.Update(Current, Encoder, Snapshot), 'update 3');
    CatchUp(Snapshot, 2, Decoder, Fast);
    CatchUp(Snapshot, 1, Decoder, Slow);

    if not Fast.Snapshot(Rebuilt) or (Rebuilt.Pixels <> Current.Pixels) then
      raise ELazDesk.Create('Fast consumer differs');
    if not Slow.Snapshot(Rebuilt) or (Rebuilt.Pixels <> Current.Pixels) then
      raise ELazDesk.Create('Slow consumer differs');
    SavePpm('delta-after.ppm', Rebuilt);
    WriteLn('Both consumers reconstructed the same image without a transport.');
  finally
    Cache.Free;
  end;
end;

begin
  try
    Run;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.Message);
      ExitCode := 1;
    end;
  end;
end.

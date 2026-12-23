program benchmark_multiscreen;

{$mode objfpc}{$H+}
{$pointermath on}

// Optional microbenchmark, not a network or GPU benchmark.
// Both strategies share the exact same full JPEG candidate for comparison.

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.codec, lazdesk.codec.jpeg, lazdesk.tiles,
  lazdesk.serialization;

const
  W = 1920;
  H = 1080;
  Iterations = 6;
  Quality = 80;

procedure DrawScreen(var F: TLdFrame; Screen, Phase: Integer);
var
  X,Y,V: Integer;
  P: PByte;
begin
  UniqueString(F.Pixels);
  for Y := 0 to H-1 do
  begin
    P := @F.Pixels[1+Y*F.Info.Stride+Screen*W*3];
    for X := 0 to W-1 do
    begin
      // Structured desktop-like edges and patterned regions.
      V := ((X div 8)*13+(Y div 12)*31+Phase*37+Screen*53) and 255;
      P[0] := V;
      P[1] := (V+(X div 5)*7+Phase*11) and 255;
      P[2] := (V+(Y div 6)*17+Phase*19) and 255;
      Inc(P,3);
    end;
  end;
end;

function SelectedBytes(Status: TLdStatus; const U: TLdEncodedUpdate;
  FullBytes: Integer): Integer;
var S: RawByteString;
begin
  if Status=lsAgain then Exit(0);
  Result := FullBytes;
  if Status=lsOk then
  begin
    S := PackDelta(U);
    if (S<>'') and (Length(S)<Result) then Result := Length(S);
  end;
end;

var
  L: TLdDisplayLayout;
  F: TLdFrame;
  Encoder: ILdEncoder;
  Info: ILdJpegEncoderInfo;
  OldCache, NewCache: TLdTileCache;
  U, OldU: TLdEncodedUpdate;
  E: TLdEncoded;
  D: TLdFrameDamage;
  OldStatus, NewStatus: TLdStatus;
  I, FullSize, OldSize, NewSize: Integer;
  At, FullMs, OldMs, NewMs, OldBytes, NewBytes: QWord;
begin
  L := SurfaceLayout(3*W,H);
  SetLength(L.Items,3);
  for I := 0 to 2 do
    with L.Items[I] do
    begin
      Id := I+1;
      Name := 'Display '+IntToStr(I+1);
      Bounds.X := I*W;
      Bounds.W := W;
      Bounds.H := H;
      PixelWidth := W;
      PixelHeight := H;
    end;
  Encoder := CreateJpegEncoder(Quality,3);
  if Supports(Encoder,ILdJpegEncoderInfo,Info) then
    WriteLn('JPEG backend: ',Info.ImplementationName);
  OldCache := TLdTileCache.Create(128);
  NewCache := TLdTileCache.Create(128);
  try
    F := NewFrame(L.Width,L.Height,pfBGR24,1,1);
    for I := 0 to 2 do DrawScreen(F,I,0);
    D := Default(TLdFrameDamage);
    Require(OldCache.Update(F,Encoder,D,SurfaceLayout(F.Info.Width,F.Info.Height)),'Single area base');
    Require(NewCache.Update(F,Encoder,D,L),'Monitor base');
    FullMs := 0; OldMs := 0; NewMs := 0; OldBytes := 0; NewBytes := 0;
    for I := 1 to Iterations do
    begin
      DrawScreen(F,1,I);
      D.Kind := dkRegions;
      D.BaseSequence := F.Info.Sequence;
      SetLength(D.Areas,1);
      D.Areas[0] := L.Items[1].Bounds;
      Inc(F.Info.Sequence);
      F.Info.TimeMs := F.Info.Sequence;
      At := GetTickCount64;
      Require(Encoder.Encode(F,E),'Full JPEG');
      FullSize := Length(PackEncoded(E));
      Inc(FullMs,GetTickCount64-At);
      At := GetTickCount64;
      Require(OldCache.Update(F,Encoder,D,SurfaceLayout(F.Info.Width,F.Info.Height)),'Single area update');
      OldStatus := OldCache.BuildDelta(Encoder,D.BaseSequence,LDMaxPayload-8,OldU);
      OldSize := SelectedBytes(OldStatus,OldU,FullSize);
      Inc(OldMs,GetTickCount64-At);
      At := GetTickCount64;
      Require(NewCache.Update(F,Encoder,D,L),'Monitor update');
      NewStatus := NewCache.BuildDelta(Encoder,D.BaseSequence,LDMaxPayload-8,U);
      NewSize := SelectedBytes(NewStatus,U,FullSize);
      Inc(NewMs,GetTickCount64-At);
      Inc(OldBytes,OldSize);
      Inc(NewBytes,NewSize);
      WriteLn('frame ',I,': single area ',OldSize,' B, monitor-aware ',NewSize,
        ' B, candidate patches ',Length(U.Patches));
    end;
    WriteLn('Mean bytes/frame: ',OldBytes/Iterations:0:1,' -> ',NewBytes/Iterations:0:1);
    WriteLn('Mean video Mbps at 20 FPS (projected): ',
      OldBytes/Iterations*20*8/1000000:0:2,' -> ',NewBytes/Iterations*20*8/1000000:0:2);
    WriteLn('Mean full JPEG: ',FullMs/Iterations:0:2,' ms');
    WriteLn('Mean total codec/planner time: ',(OldMs+FullMs)/Iterations:0:2,
      ' -> ',(NewMs+FullMs)/Iterations:0:2,' ms');
  finally
    NewCache.Free;
    OldCache.Free;
  end;
end.

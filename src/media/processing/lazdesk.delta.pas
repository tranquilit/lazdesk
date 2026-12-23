unit lazdesk.delta;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  SysUtils,
  lazdesk.core,
  lazdesk.processing,
  lazdesk.codec,
  lazdesk.compositor;

/// A delta is a typed media update, independent of the session or network.
// Each patch is independently decodable. Temporal codecs are excluded.
// lsAgain: no damage. lsFull: prefer a full frame (too much damage/data).
function EncodeDelta(const Current, Previous: TLdFrame; const Detector: ILdDamageDetector;
  const Encoder: ILdEncoder; MaxBytes: Integer; out Update: TLdEncodedUpdate): TLdStatus;

/// Decode and apply an update to a matching base, returning a full frame.
function ApplyEncodedDelta(const Update: TLdEncodedUpdate; const Decoder: ILdDecoder;
  const Compositor: ILdCompositor): TLdStatus;

implementation

function EncodeDelta(const Current, Previous: TLdFrame; const Detector: ILdDamageDetector;
  const Encoder: ILdEncoder; MaxBytes: Integer; out Update: TLdEncodedUpdate): TLdStatus;
var
  Regions: TLdRects;
  I: Integer;
  Area, Bytes: Int64;
  Work: TLdEncodedUpdate;
  S: TLdStatus;
begin
  Update := Default(TLdEncodedUpdate);
  if (Detector = nil) or (Encoder = nil) or not ValidFrame(Current) or not ValidFrame(Previous) or
    (Previous.Info.Sequence = 0) or (Current.Info.Sequence <= Previous.Info.Sequence) or
    (Current.Info.Width <> Previous.Info.Width) or (Current.Info.Height <> Previous.Info.Height) or
    (Current.Info.Format <> Previous.Info.Format) or (MaxBytes < 64) then
    Exit(lsInvalid);
  if Encoder.Codec = lcH264 then
    Exit(lsFull);
  S := Detector.Compare(Current, Previous, Regions);
  if S <> lsOk then
    Exit(S);
  if Length(Regions) = 0 then
    Exit(lsAgain);
  if Length(Regions) > LDMaxPatches then
    Exit(lsFull);
  Area := 0;
  for I := 0 to High(Regions) do
  begin
    if not ValidRect(Regions[I], Current.Info.Width, Current.Info.Height) then
      Exit(lsInvalid);
    Inc(Area, Int64(Regions[I].W) * Regions[I].H);
    if Area * 2 > Int64(Current.Info.Width) * Current.Info.Height then
      Exit(lsFull);
  end;
  Work.BaseSequence := Previous.Info.Sequence;
  Work.Sequence := Current.Info.Sequence;
  Work.TimeMs := Current.Info.TimeMs;
  S := EncodeFrameRegions(Encoder, Current, Regions, Work.Patches);
  if S <> lsOk then
    Exit(S);
  Bytes := 28;
  for I := 0 to High(Work.Patches) do
  begin
    Inc(Bytes, 55 + Int64(Length(Work.Patches[I].Encoded.Data)));
    if Bytes > MaxBytes then
      Exit(lsFull);
  end;
  Update := Work;
  Result := lsOk;
end;

function ApplyEncodedDelta(const Update: TLdEncodedUpdate; const Decoder: ILdDecoder;
  const Compositor: ILdCompositor): TLdStatus;
var
  Base: TLdFrame;
  Info: TLdFrameInfo;
  Metadata: ILdCompositorInfo;
  Direct: ILdRegionDecoder;
  Target: ILdEncodedCompositor;
  Mover: ILdMoveCompositor;
  Patches: TLdPatches;
  I: Integer;
  TotalArea: Int64;
  S: TLdStatus;
begin
  if (Decoder = nil) or (Compositor = nil) then Exit(lsInvalid);
  if Supports(Compositor,ILdCompositorInfo,Metadata) then
  begin
    if not Metadata.CurrentInfo(Info) then Exit(lsInvalid);
  end
  else
  begin
    if not Compositor.Snapshot(Base) then Exit(lsInvalid);
    Info := Base.Info;
  end;
  if (Update.BaseSequence <> Info.Sequence) or (Update.Sequence <= Update.BaseSequence) or
    (Length(Update.Patches) + Length(Update.Moves) < 1) or
    (Length(Update.Patches) > LDMaxPatches) or
    (Length(Update.Moves) > LDMaxPatches) or (Decoder.Codec = lcH264) then
    Exit(lsInvalid);
  TotalArea := 0;
  // Bound decoded area before allocating any decoded patches.
  for I := 0 to High(Update.Patches) do
    with Update.Patches[I] do
    begin
      if not ValidRect(Update.Patches[I].Area, Info.Width, Info.Height) or
        (Encoded.Info.Width <> Update.Patches[I].Area.W) or (Encoded.Info.Height <>
        Update.Patches[I].Area.H) or (Encoded.Info.Sequence <> Update.Sequence) or
        (Encoded.Info.TimeMs <> Update.TimeMs) or (Encoded.Codec <> Decoder.Codec) or
        not Encoded.KeyFrame then
        Exit(lsInvalid);
      Inc(TotalArea, Int64(Update.Patches[I].Area.W) * Update.Patches[I].Area.H);
      if TotalArea > Int64(Info.Width) * Info.Height then
        Exit(lsInvalid);
    end;
  if (Info.Format = pfBGR24) and Supports(Decoder, ILdRegionDecoder, Direct) and
    Direct.CanDecodeRegions and Supports(Compositor, ILdEncodedCompositor, Target) then
  begin
    Result := Target.ApplyEncoded(Update, Direct);
    if Result <> lsUnsupported then
      Exit;
  end;
  SetLength(Patches, Length(Update.Patches));
  for I := 0 to High(Patches) do
  begin
    Patches[I].Area := Update.Patches[I].Area;
    S := Decoder.Decode(Update.Patches[I].Encoded, Patches[I].Frame);
    if S <> lsOk then
      Exit(S);
  end;
  if Length(Update.Moves) = 0 then
    Result := Compositor.Apply(Update.BaseSequence, Update.Sequence, Patches)
  else if Supports(Compositor, ILdMoveCompositor, Mover) then
    Result := Mover.ApplyMoved(Update.BaseSequence, Update.Sequence, Update.Moves, Patches)
  else
    Result := lsUnsupported;
end;

end.

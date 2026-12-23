unit lazdesk.compositor;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  lazdesk.core,
  lazdesk.codec;

type
  /// Decoded frame patch with destination coordinates.
  TLdPatch = record
    Area: TLdRect;
    Frame: TLdFrame;
  end;

  /// Collection of decoded patches applied to a compositor.
  TLdPatches = array of TLdPatch;

  /// Stateful image compositor maintaining a full frame and its delta reference.
  ILdCompositor = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A25}']
    /// Replace the compositor's current base with a complete frame.
    function Reset(const Frame: TLdFrame): TLdStatus;
    /// Apply validated patches relative to the supplied base sequence.
    function Apply(BaseSequence, NewSequence: QWord; const Patches: TLdPatches): TLdStatus;
    /// Return the current composited frame.
    function Snapshot(out Frame: TLdFrame): Boolean;
  end;

  /// Optional updates which first move pixels already present in the base.
  ILdMoveCompositor = interface
    ['{949097CF-688A-437A-AE61-40636387EA70}']
    /// Apply ordered moves, then validated patches, to the supplied base.
    function ApplyMoved(BaseSequence, NewSequence: QWord; const Moves: TLdMoves;
      const Patches: TLdPatches): TLdStatus;
  end;

  /// Metadata without taking an immutable pixel snapshot.
  ILdCompositorInfo = interface
    ['{0E243E41-1269-47B2-8A25-4EC9E5E98911}']
    function CurrentInfo(out Info: TLdFrameInfo): Boolean;
  end;

  /// Optional accelerated composition. A decode error invalidates a pooled
  // canonical base; no partially decoded snapshot can be returned.
  ILdEncodedCompositor = interface
    ['{553B9C64-58CF-4BC6-B20B-7A017635F108}']
    /// Decode and apply an encoded update to its matching compositor base.
    function ApplyEncoded(const Update: TLdEncodedUpdate;
      const Decoder: ILdRegionDecoder): TLdStatus;
  end;

/// Create a portable compositor for full and differential frames.
function CreateCompositor: ILdCompositor;
/// Private canonical surface with reusable immutable presentation snapshots.
function CreatePooledCompositor: ILdCompositor;

implementation

uses
  lazdesk.processing,
  lazdesk.surface.pool;

type
  TLdCompositor = class(TInterfacedObject, ILdCompositor, ILdMoveCompositor,
    ILdEncodedCompositor, ILdCompositorInfo)
  private
    FFrame: TLdFrame;
    FPool: TLdSurfacePool;
    function ValidMoves(const Moves: TLdMoves): Boolean;
    function MovePixels(var Frame: TLdFrame; const Moves: TLdMoves): TLdStatus;
  public
    constructor Create(Pooled: Boolean);
    destructor Destroy; override;
    function Reset(const Frame: TLdFrame): TLdStatus;
    function Apply(BaseSequence, NewSequence: QWord; const Patches: TLdPatches): TLdStatus;
    function ApplyMoved(BaseSequence, NewSequence: QWord; const Moves: TLdMoves;
      const Patches: TLdPatches): TLdStatus;
    function CurrentInfo(out Info: TLdFrameInfo): Boolean;
    function Snapshot(out Frame: TLdFrame): Boolean;
    function ApplyEncoded(const Update: TLdEncodedUpdate;
      const Decoder: ILdRegionDecoder): TLdStatus;
  end;

constructor TLdCompositor.Create(Pooled: Boolean);
begin
  inherited Create;
  if Pooled then
    FPool := TLdSurfacePool.Create;
end;

destructor TLdCompositor.Destroy;
begin
  FPool.Free;
  inherited Destroy;
end;

function TLdCompositor.Reset(const Frame: TLdFrame): TLdStatus;
begin
  if not ValidFrame(Frame) then
    Exit(lsInvalid);
  FFrame := Frame;
  if FPool <> nil then
  begin
    // A full decode already owns immutable bytes. Avoid copying a complete
    // image merely to publish it. The first subsequent mutation makes the
    // canonical string unique before writing; later deltas reuse it.
    if Frame.Info.Sequence<>0 then FPool.AdoptSnapshot(Frame)
    else FPool.Reset;
  end;
  Result := lsOk;
end;

function TLdCompositor.ValidMoves(const Moves: TLdMoves): Boolean;
var
  M: TLdMove;
  Total: Int64;
begin
  Total := 0;
  for M in Moves do
  begin
    if not ValidMove(M, FFrame.Info.Width, FFrame.Info.Height) then
      Exit(False);
    Inc(Total, Int64(M.Area.W) * M.Area.H);
  end;
  Result := Total <= Int64(FFrame.Info.Width) * FFrame.Info.Height;
end;

function TLdCompositor.MovePixels(var Frame: TLdFrame; const Moves: TLdMoves): TLdStatus;
var
  M: TLdMove;
begin
  Result := lsOk;
  for M in Moves do
  begin
    Result := ApplyMove(Frame, M);
    if Result <> lsOk then
      Exit;
    if FPool <> nil then
      FPool.MarkDirty(M.Area);
  end;
end;

function TLdCompositor.Apply(BaseSequence, NewSequence: QWord; const Patches: TLdPatches):
  TLdStatus;
begin
  Result := ApplyMoved(BaseSequence, NewSequence, nil, Patches);
end;

function TLdCompositor.ApplyMoved(BaseSequence, NewSequence: QWord; const Moves: TLdMoves;
  const Patches: TLdPatches): TLdStatus;
var
  I: Integer;
  Work: TLdFrame;
  S: TLdStatus;
begin
  if not ValidFrame(FFrame) or (FFrame.Info.Sequence <> BaseSequence) or
    (NewSequence <= BaseSequence) or (Length(Patches) + Length(Moves) < 1) or
    (Length(Patches) > 4096) or not ValidMoves(Moves) then
    Exit(lsInvalid);
  // Validate the entire batch before modifying the canonical pixels.
  for I := 0 to High(Patches) do
    with Patches[I] do
      if (Frame.Info.Sequence <> NewSequence) or not ValidFrame(Frame) or
         not ValidRect(Area, FFrame.Info.Width, FFrame.Info.Height) or
         (Frame.Info.Width <> Area.W) or (Frame.Info.Height <> Area.H) or
         (Frame.Info.Format <> FFrame.Info.Format) then
        Exit(lsInvalid);
  if FPool <> nil then
  begin
    S := MovePixels(FFrame, Moves);
    if S <> lsOk then
      Exit(S);
    for I := 0 to High(Patches) do
    begin
      S := ApplyPatch(FFrame, Patches[I].Area, Patches[I].Frame);
      if S <> lsOk then
        Exit(S);
      FPool.MarkDirty(Patches[I].Area);
    end;
  end
  else
  begin
    Work := FFrame;
    S := MovePixels(Work, Moves);
    if S <> lsOk then
      Exit(S);
    for I := 0 to High(Patches) do
    begin
      S := ApplyPatch(Work, Patches[I].Area, Patches[I].Frame);
      if S <> lsOk then
        Exit(S);
    end;
    FFrame := Work;
  end;
  Result := lsOk;
end;

function TLdCompositor.ApplyEncoded(const Update: TLdEncodedUpdate;
  const Decoder: ILdRegionDecoder): TLdStatus;
var
  I: Integer;
  Total: Int64;
  Work: TLdFrame;
begin
  if (Decoder = nil) or not Decoder.CanDecodeRegions or not ValidFrame(FFrame) or
    (FFrame.Info.Format <> pfBGR24) or (FFrame.Info.Sequence <> Update.BaseSequence) or
    (Update.Sequence <= Update.BaseSequence) or
    (Length(Update.Patches) + Length(Update.Moves) < 1) or
    (Length(Update.Patches) > LDMaxPatches) then
      Exit(lsUnsupported);
  if not ValidMoves(Update.Moves) then
    Exit(lsInvalid);
  Total := 0;
  for I := 0 to High(Update.Patches) do
    with Update.Patches[I] do
    begin
      if not ValidRect(Area, FFrame.Info.Width, FFrame.Info.Height) or
        (Encoded.Info.Width <> Area.W) or (Encoded.Info.Height <> Area.H) or
        (Encoded.Info.Sequence <> Update.Sequence) or (Encoded.Info.TimeMs <> Update.TimeMs) or
        (Encoded.Info.Format <> FFrame.Info.Format) or not Encoded.KeyFrame then
          Exit(lsInvalid);
      Inc(Total, Int64(Area.W) * Area.H);
      if Total > Int64(FFrame.Info.Width) * FFrame.Info.Height then
        Exit(lsInvalid);
    end;
  if FPool = nil then
    Work := FFrame
  else
  begin
    Work := FFrame;
    FFrame := Default(TLdFrame);
    // Also protect against custom region decoders writing directly into
    // supplied storage; a freshly adopted full-frame snapshot may share it.
    UniqueString(Work.Pixels);
  end;
  // Private pooled canonical storage is moved, not copied. On failure the
  // pool is invalidated and no new snapshot is available. Nonpooled keeps
  // the old base, using copy-on-write in the region decoder.
  try
    Result := MovePixels(Work, Update.Moves);
    if Result <> lsOk then
      Exit;
    for I := 0 to High(Update.Patches) do
    begin
      Result := Decoder.DecodeRegion(Update.Patches[I].Encoded, Update.Patches[I].Area, Work);
      if Result <> lsOk then
        Exit;
      if FPool <> nil then
        FPool.MarkDirty(Update.Patches[I].Area);
    end;
    Work.Info.Sequence := Update.Sequence;
    Work.Info.TimeMs := Update.TimeMs;
    FFrame := Work;
    Result := lsOk;
  finally
    if (FPool <> nil) and not ValidFrame(FFrame) then
      FPool.Reset;
  end;
end;

function TLdCompositor.CurrentInfo(out Info: TLdFrameInfo): Boolean;
begin
  Info := FFrame.Info;
  Result := ValidFrame(FFrame);
end;

function TLdCompositor.Snapshot(out Frame: TLdFrame): Boolean;
begin
  if FPool <> nil then
    Result := FPool.Snapshot(FFrame, Frame)
  else
  begin
    Frame := FFrame;
    Result := ValidFrame(Frame);
  end;
end;

function CreateCompositor: ILdCompositor;
begin
  Result := TLdCompositor.Create(False);
end;

function CreatePooledCompositor: ILdCompositor;
begin
  Result := TLdCompositor.Create(True);
end;

end.

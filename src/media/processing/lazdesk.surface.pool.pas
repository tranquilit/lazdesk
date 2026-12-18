unit lazdesk.surface.pool;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  lazdesk.core;

type
  /// Counters for reusable compositor surfaces and their allocations.
  TLdSurfacePoolStats = record
    Allocations, Reuses, PrivateCopies, CopiedBytes: QWord;
  end;

  /// One reusable surface and the metadata needed to track its current content.
  TLdSurfaceSlot = record
    Frame: TLdFrame;
    Left, Right: array of Integer;
  end;

  /// Owner-thread only. Source is a private canonical surface: call MarkDirty
  // after every mutation and Reset on replacement/geometry change. Published
  // snapshots may be retained on other threads, but must never be mutated.
  TLdSurfacePool = class
  private
    fSlots: array[0..1] of TLdSurfaceSlot;
    fLast: TLdFrame;
    fChanged: Boolean;
    fStats: TLdSurfacePoolStats;
  public
    /// Reset the pool's current base and associated surface state.
    procedure Reset;
    /// Adopt freshly decoded immutable full-frame storage without copying.
    // The compositor must make its canonical string unique before mutation.
    procedure AdoptSnapshot(const Frame: TLdFrame);
    /// Mark regions whose contents need refreshing in reusable surfaces.
    procedure MarkDirty(const Area: TLdRect);
    /// Produce a frame snapshot from the current compositor surface state.
    function Snapshot(const Source: TLdFrame; out Frame: TLdFrame): Boolean;
    /// Return pool allocation and reuse statistics.
    property Stats: TLdSurfacePoolStats read fStats;
  end;

implementation

uses
  SysUtils;

function SameGeometry(const A, B: TLdFrame): Boolean;
begin
  Result := (A.Info.Width = B.Info.Width) and
    (A.Info.Height = B.Info.Height) and (A.Info.Format = B.Info.Format) and
    (A.Info.Stride = B.Info.Stride);
end;

procedure TLdSurfacePool.Reset;
var
  I: Integer;
begin
  fLast := Default(TLdFrame);
  for I := Low(fSlots) to High(fSlots) do
    fSlots[I] := Default(TLdSurfaceSlot);
  fChanged := True;
end;

procedure TLdSurfacePool.AdoptSnapshot(const Frame: TLdFrame);
begin
  Reset;
  if ValidFrame(Frame) then
  begin
    fLast := Frame;
    fChanged := False;
  end;
end;

procedure TLdSurfacePool.MarkDirty(const Area: TLdRect);
var
  I, Y: Integer;
begin
  // Validate before touching any slot.
  if (Area.X < 0) or (Area.Y < 0) or (Area.W < 1) or (Area.H < 1) or
     (Int64(Area.X) + Area.W > LDMaxSide) or
     (Int64(Area.Y) + Area.H > LDMaxSide) then
    raise ELazDesk.Create('Invalid surface damage');
  for I := Low(fSlots) to High(fSlots) do
    if ValidFrame(fSlots[I].Frame) and
       not ValidRect(Area, fSlots[I].Frame.Info.Width, fSlots[I].Frame.Info.Height) then
      raise ELazDesk.Create('Surface damage outside geometry');
  fChanged := True;
  for I := Low(fSlots) to High(fSlots) do
    with fSlots[I] do
      if ValidFrame(Frame) then
        for Y := Area.Y to Area.Y + Area.H - 1 do
        begin
          if Area.X < Left[Y] then
            Left[Y] := Area.X;
          if Area.X + Area.W > Right[Y] then
            Right[Y] := Area.X + Area.W;
        end;
end;

function TLdSurfacePool.Snapshot(const Source: TLdFrame; out Frame: TLdFrame): Boolean;
var
  I, Selected, Y, B, Offset, Count: Integer;
  Slot: ^TLdSurfaceSlot;
begin
  Frame := Default(TLdFrame);
  if not ValidFrame(Source) then
    Exit(False);
  if ValidFrame(fLast) and not SameGeometry(fLast, Source) then
    Reset;
  if not fChanged and ValidFrame(fLast) then
  begin
    // Metadata may advance even when pixels are unchanged.
    fLast.Info := Source.Info;
    Frame := fLast;
    Exit(True);
  end;
  fLast := Default(TLdFrame);
  Selected := -1;
  for I := Low(fSlots) to High(fSlots) do
    // Refcount one means only the pool can publish a new alias. No reader
    // owns this string, so modifying it in place is safe.
    if (fSlots[I].Frame.Pixels = '') or
       (StringRefCount(fSlots[I].Frame.Pixels) = 1) then
    begin
      Selected := I;
      Break;
    end;
  if Selected < 0 then
  begin
    // Retained snapshots never block decoding. The pool itself stays bounded.
    fLast := Source;
    UniqueString(fLast.Pixels);
    Inc(fStats.PrivateCopies);
    Inc(fStats.CopiedBytes, Length(Source.Pixels));
  end
  else
  begin
    Slot := @fSlots[Selected];
    if not ValidFrame(Slot^.Frame) or not SameGeometry(Slot^.Frame, Source) then
    begin
      Slot^ := Default(TLdSurfaceSlot);
      Slot^.Frame := Source;
      UniqueString(Slot^.Frame.Pixels);
      SetLength(Slot^.Left, Source.Info.Height);
      SetLength(Slot^.Right, Source.Info.Height);
      Inc(fStats.Allocations);
      Inc(fStats.CopiedBytes, Length(Source.Pixels));
    end
    else
    begin
      B := BytesPerPixel(Source.Info.Format);
      for Y := 0 to Source.Info.Height - 1 do
        if Slot^.Right[Y] > Slot^.Left[Y] then
        begin
          Offset := Y * Source.Info.Stride + Slot^.Left[Y] * B + 1;
          Count := (Slot^.Right[Y] - Slot^.Left[Y]) * B;
          Move(Source.Pixels[Offset], Slot^.Frame.Pixels[Offset], Count);
          Inc(fStats.CopiedBytes, Count);
        end;
      Inc(fStats.Reuses);
    end;
    Slot^.Frame.Info := Source.Info;
    for Y := 0 to Source.Info.Height - 1 do
    begin
      Slot^.Left[Y] := Source.Info.Width;
      Slot^.Right[Y] := 0;
    end;
    fLast := Slot^.Frame;
  end;
  fChanged := False;
  Frame := fLast;
  Result := True;
end;

end.

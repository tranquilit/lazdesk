unit lazdesk.surface;

{$mode objfpc}{$H+}{$B-}{$pointermath on}

interface

uses
  lazdesk.core,
  lazdesk.transport;

type
  /// A read lease owns the storage, even after the surface itself is released.
  // Data is read-only. Never retain the pointer past release of the lease.
  // Stride may exceed Width * BytesPerPixel (e.g. a region of a CPU buffer).
  ILdSurfaceRead = interface
    ['{EFAD7E24-72BC-46E8-AFB7-E9ACDFB9A241}']
    /// Return a read-only pointer valid for the lifetime of this read lease.
    function Data: PByte;
    /// Return the geometry and metadata of this surface or mapped view, including its stride.
    function Info: TLdFrameInfo;
  end;

  /// Immutable CPU surface contract supporting borrowed region views and read leases.
  ILdSurface = interface
    ['{EFAD7E24-72BC-46E8-AFB7-E9ACDFB9A242}']
    /// Return the geometry and metadata of this surface or mapped view, including its stride.
    function Info: TLdFrameInfo;
    /// Acquire a read lease retaining the underlying storage.
    function MapRead(out Lease: ILdSurfaceRead): TLdStatus;
    /// Create a bounded view into the same backing storage without copying pixels.
    function Region(const Area: TLdRect; out View: ILdSurface): TLdStatus;
    /// Return a portable frame, materializing a view when a contiguous frame is required.
    function ToFrame(out Frame: TLdFrame): TLdStatus;
  end;

/// A CPU surface holds one immutable reference, not a copy. Optional budget
// charges the backing buffer once, independent of how many region leases exist.
function CreateSurface(const Frame: TLdFrame; out Surface: ILdSurface;
  const Budget: ILdQueueBudget = nil): TLdStatus;

implementation

type
  ILdSurfaceStorage = interface
    ['{EFAD7E24-72BC-46E8-AFB7-E9ACDFB9A243}']
    function Pixels: RawByteString;
  end;
  TLdSurfaceStorage = class(TInterfacedObject, ILdSurfaceStorage)
  private
    FBytes: RawByteString;
    FBudget: ILdQueueBudget;
    FReserved: QWord;
  public
    constructor Create(const Value: RawByteString; const Budget: ILdQueueBudget);
    destructor Destroy; override;
    function Pixels: RawByteString;
  end;
  TLdCpuSurface = class(TInterfacedObject, ILdSurface, ILdSurfaceRead)
  private
    FStorage: ILdSurfaceStorage;
    FInfo: TLdFrameInfo;
    FOffset: SizeInt;
  public
    constructor Create(const Storage: ILdSurfaceStorage; const AInfo: TLdFrameInfo; Offset: SizeInt);
    function Data: PByte;
    function Info: TLdFrameInfo;
    function MapRead(out Lease: ILdSurfaceRead): TLdStatus;
    function Region(const Area: TLdRect; out View: ILdSurface): TLdStatus;
    function ToFrame(out Frame: TLdFrame): TLdStatus;
  end;

constructor TLdSurfaceStorage.Create(const Value: RawByteString; const Budget: ILdQueueBudget);
begin
  inherited Create;
  FBudget := Budget;
  if FBudget <> nil then
  begin
    if not FBudget.Reserve(Length(Value)) then
      raise ELazDesk.Create('Surface budget exhausted');
    FReserved := Length(Value);
  end;
  FBytes := Value;
end;

destructor TLdSurfaceStorage.Destroy;
begin
  FBytes := '';
  if (FBudget <> nil) and (FReserved <> 0) then
    FBudget.Release(FReserved);
  inherited Destroy;
end;

function TLdSurfaceStorage.Pixels: RawByteString;
begin
  Result := FBytes;
end;

constructor TLdCpuSurface.Create(const Storage: ILdSurfaceStorage;
  const AInfo: TLdFrameInfo; Offset: SizeInt);
begin
  inherited Create;
  FStorage := Storage;
  FInfo := AInfo;
  FOffset := Offset;
end;

function TLdCpuSurface.Data: PByte;
var
  P: RawByteString;
begin
  P := FStorage.Pixels;
  Result := PByte(Pointer(P)) + FOffset;
end;

function TLdCpuSurface.Info: TLdFrameInfo;
begin
  Result := FInfo;
end;

function TLdCpuSurface.MapRead(out Lease: ILdSurfaceRead): TLdStatus;
begin
  Lease := Self as ILdSurfaceRead;
  Result := lsOk;
end;

function TLdCpuSurface.Region(const Area: TLdRect; out View: ILdSurface): TLdStatus;
var
  I: TLdFrameInfo;
begin
  View := nil;
  if not ValidRect(Area, FInfo.Width, FInfo.Height) then
    Exit(lsInvalid);
  I := FInfo;
  I.Width := Area.W;
  I.Height := Area.H;
  View := TLdCpuSurface.Create(FStorage, I, FOffset + Area.Y * FInfo.Stride +
    Area.X * BytesPerPixel(FInfo.Format));
  Result := lsOk;
end;

function TLdCpuSurface.ToFrame(out Frame: TLdFrame): TLdStatus;
var
  Y, RowBytes: Integer;
  P: PByte;
  S: RawByteString;
begin
  Frame := Default(TLdFrame);
  RowBytes := FInfo.Width * BytesPerPixel(FInfo.Format);
  S := FStorage.Pixels;
  if (FOffset = 0) and (FInfo.Stride = RowBytes) and (Length(S) = SizeInt(RowBytes) * FInfo.Height) then
  begin
    Frame.Info := FInfo;
    Frame.Pixels := S;
    Exit(lsOk);
  end;
  Frame := NewFrame(FInfo.Width, FInfo.Height, FInfo.Format, FInfo.Sequence, FInfo.TimeMs);
  P := Data;
  for Y := 0 to FInfo.Height - 1 do
    Move((P + Y * FInfo.Stride)^, Frame.Pixels[1 + Y * RowBytes], RowBytes);
  Result := lsOk;
end;

function CreateSurface(const Frame: TLdFrame; out Surface: ILdSurface;
  const Budget: ILdQueueBudget): TLdStatus;
var
  Storage: ILdSurfaceStorage;
begin
  Surface := nil;
  if not ValidFrame(Frame) then
    Exit(lsInvalid);
  try
    Storage := TLdSurfaceStorage.Create(Frame.Pixels, Budget);
    Surface := TLdCpuSurface.Create(Storage, Frame.Info, 0);
    Result := lsOk;
  except
    on E: ELazDesk do
      Result := lsFull;
  end;
end;

end.

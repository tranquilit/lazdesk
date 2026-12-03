unit lazdesk.compositor;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  lazdesk.core;

type
  TLdPatch = record
    Area: TLdRect;
    Frame: TLdFrame;
  end;
  TLdPatches = array of TLdPatch;
  ILdCompositor = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A25}']
    function Reset(const Frame: TLdFrame): TLdStatus;
    function Apply(BaseSequence, NewSequence: QWord; const Patches: TLdPatches): TLdStatus;
    function Snapshot(out Frame: TLdFrame): Boolean;
  end;

function CreateCompositor: ILdCompositor;
// Private canonical surface with reusable immutable presentation snapshots.
function CreatePooledCompositor: ILdCompositor;

implementation

uses
  lazdesk.processing,
  lazdesk.surface.pool;

type
  TLdCompositor = class(TInterfacedObject, ILdCompositor)
  private
    FFrame: TLdFrame;
    FPool: TLdSurfacePool;
  public
    constructor Create(Pooled: Boolean);
    destructor Destroy; override;
    function Reset(const Frame: TLdFrame): TLdStatus;
    function Apply(BaseSequence, NewSequence: QWord; const Patches: TLdPatches): TLdStatus;
    function Snapshot(out Frame: TLdFrame): Boolean;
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
    // The canonical surface must never be shared with a published snapshot.
    UniqueString(FFrame.Pixels);
    FPool.Reset;
  end;
  Result := lsOk;
end;

function TLdCompositor.Apply(BaseSequence, NewSequence: QWord; const Patches: TLdPatches):
  TLdStatus;
var
  I: Integer;
  Work: TLdFrame;
  S: TLdStatus;
begin
  if not ValidFrame(FFrame) or (FFrame.Info.Sequence <> BaseSequence) or
    (NewSequence <= BaseSequence) or (Length(Patches) < 1) or (Length(Patches) > 4096) then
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

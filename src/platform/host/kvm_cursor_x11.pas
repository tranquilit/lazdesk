unit kvm_cursor_x11;

{$mode objfpc}
{$H+}
{$packrecords c}
{$pointermath on}

interface

uses
  kvm_frame,
  kvm_monitors,
  kvm_wire;

/// Caller already owns the process-wide X11 lock.
function DrawX11Cursor(Display: Pointer; const Monitor: TKvmMonitor; var Frame: TRgbFrame): Boolean;
/// Read the X11 cursor shape and position for the supplied bounds.
function ReadX11Cursor(Display: Pointer; const Monitor: TKvmMonitor; out NX, NY: Word;
  out Visible: Boolean; out Shape: TKvmCursorShape): Boolean;

implementation

uses
  Dynlibs,
  ctypes,
  kvm_cursor,
  kvm_x11_api,
  kvm_x11_session,
  kvm_geometry;

type
  PXFixesCursorImage = ^TXFixesCursorImage;
  TXFixesCursorImage = record
    X, Y: CShort;
    Width, Height, XHot, YHot: CUShort;
    Serial: CULong;
    Pixels: ^CULong;
    Atom: CULong;
    Name: PAnsiChar;
  end;

var
  Lib: TLibHandle = NilHandle;
  Tried: Boolean;
  GetCursor: function(D: Pointer): PXFixesCursorImage; cdecl;
  Query: function(D: Pointer; out EventBase, ErrorBase: CInt): CInt; cdecl;
  LastGeneration: QWord;
  HasXFixes: Boolean;

function GetX11CursorImage(Display: Pointer): PXFixesCursorImage;
var
  E, R: Integer;
begin
  Result := nil;
  if not Tried then
  begin
    Tried := True;
    Lib := X11ExtensionLibrary('libXfixes.so.3');
    if Lib <> NilHandle then
    begin
      Pointer(GetCursor) := GetProcedureAddress(Lib, 'XFixesGetCursorImage');
      Pointer(Query) := GetProcedureAddress(Lib, 'XFixesQueryExtension');
    end;
  end;
  if not Assigned(GetCursor) or not Assigned(Query) then
    Exit;
  if LastGeneration <> X11SessionGeneration then
  begin
    LastGeneration := X11SessionGeneration;
    HasXFixes := Query(Display, E, R) <> 0;
  end;
  if not HasXFixes then
    Exit;
  Result := GetCursor(Display);
end;

function DrawX11Cursor(Display: Pointer; const Monitor: TKvmMonitor; var Frame: TRgbFrame): Boolean;
var
  C: PXFixesCursorImage;
  Pixels: TKvmArgbPixels;
  I: Integer;
begin
  Result := False;
  C := GetX11CursorImage(Display);
  if C = nil then
    Exit;
  try
    if (C^.Width = 0) or (C^.Height = 0) or (C^.Width > 512) or (C^.Height > 512) or
      (C^.Pixels = nil) then
      Exit;
    SetLength(Pixels, Integer(C^.Width) * C^.Height);
    for I := 0 to High(Pixels) do
      Pixels[I] := Cardinal(C^.Pixels[I] and $ffffffff);
    Result := CompositeCursor(Frame, Monitor.Bounds.W, Monitor.Bounds.H,
      C^.X - C^.XHot - Monitor.Bounds.X, C^.Y - C^.YHot - Monitor.Bounds.Y, C^.Width, C^.Height,
      Pixels);
  finally
    XFree(C);
  end;
end;

function ReadX11Cursor(Display: Pointer; const Monitor: TKvmMonitor; out NX, NY: Word;
  out Visible: Boolean; out Shape: TKvmCursorShape): Boolean;
var
  C: PXFixesCursorImage;
  I, J: Integer;
  V: Cardinal;
begin
  Result := False;
  NX := 0;
  NY := 0;
  Visible := False;
  ClearCursorShape(Shape);
  if Display = nil then
    Exit;
  C := GetX11CursorImage(Display);
  if C = nil then
    Exit;
  try
    if not NormalizePoint(Monitor.Bounds, C^.X, C^.Y, NX, NY) then
      Exit(True);
    if (C^.Width = 0) or (C^.Height = 0) or (C^.Width > KVM_MAX_CURSOR_SIDE) or
      (C^.Height > KVM_MAX_CURSOR_SIDE) or (C^.XHot >= C^.Width) or (C^.YHot >= C^.Height) or
      (C^.Pixels = nil) then
      Exit;
    Shape.Width := C^.Width;
    Shape.Height := C^.Height;
    Shape.HotX := C^.XHot;
    Shape.HotY := C^.YHot;
    Shape.Revision := Cardinal(C^.Serial and $ffffffff);
    if Shape.Revision = 0 then
      Shape.Revision := 1;
    SetLength(Shape.Pixels, Integer(Shape.Width) * Shape.Height * 4);
    for I := 0 to Integer(Shape.Width) * Shape.Height - 1 do
    begin
      V := Cardinal(C^.Pixels[I] and $ffffffff);
      J := 1 + I * 4;
      Shape.Pixels[J] := AnsiChar(V and 255);
      Shape.Pixels[J + 1] := AnsiChar((V shr 8) and 255);
      Shape.Pixels[J + 2] := AnsiChar((V shr 16) and 255);
      Shape.Pixels[J + 3] := AnsiChar(V shr 24);
    end;
    Visible := True;
    Result := True;
  finally
    XFree(C);
  end;
end;

end.

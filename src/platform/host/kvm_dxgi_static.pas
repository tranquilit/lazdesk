unit kvm_dxgi_static;

{$mode objfpc}
{$H+}

interface

uses
  ctypes;

{$LINKLIB kvm_dxgi}
{$I kvm_dxgi_link.inc}
/// Resolve system DLLs before first use of the built-in bridge.
function KvmDxgiReady: Boolean;
/// Return the ABI version of the linked DXGI bridge.
function KvmDxgiAbi: cint; cdecl; external name 'kvm_dxgi_abi';
/// Open a native DXGI capture context for the requested monitor.
function KvmDxgiOpen(Monitor: PtrUInt; out Handle: Pointer; Error: PAnsiChar; Cap: cint): cint;
  cdecl; external name 'kvm_dxgi_open';

/// Read the current frame; the pixels belong to the bridge until its next call.
function KvmDxgiReadCached(Handle: Pointer; out RGB: Pointer; out Bytes: csize_t; W, H: cint;
  Error: PAnsiChar; ErrorCap: cint): cint; cdecl; external name 'kvm_dxgi_read_cached';
/// Retrieve damage rectangles for the most recent bridge acquisition.
function KvmDxgiLastDamage(Handle, Rects: Pointer; Capacity: cint): cint; cdecl;
  external name 'kvm_dxgi_last_damage';
/// Return the presentation time and the protected-content mask of the frame.
function KvmDxgiMetadata(Handle: Pointer; out TimeNs: QWord; out Masked: cint): cint; cdecl;
  external name 'kvm_dxgi_metadata';
/// Read the counters of each output.
function KvmDxgiStats(Handle, OutData: Pointer; Cap: cint): cint; cdecl;
  external name 'kvm_dxgi_stats';
/// Select nearest-neighbour (1) or filtered (0) scaling.
function KvmDxgiScaling(Handle: Pointer; Fast: cint): cint; cdecl;
  external name 'kvm_dxgi_scaling';
/// Restrict a context that has not captured yet to a region of its output.
function KvmDxgiRegion(Handle: Pointer; X, Y, W, H: Cardinal): cint; cdecl;
  external name 'kvm_dxgi_region';
/// Close a native DXGI capture context.
procedure KvmDxgiClose(Handle: Pointer); cdecl; external name 'kvm_dxgi_close';
/// Query the native DXGI context's cursor-embedding state.
function KvmDxgiCursorEmbedded(Handle: Pointer): cint; cdecl; external name
  'kvm_dxgi_cursor_embedded';

implementation

{$IFDEF KVM_FPC_DXGI}
uses Windows;

var
  Guard: TRTLCriticalSection;
  FactoryLib, DeviceLib: HMODULE;
  Checked, Ready: Boolean;

procedure Bind(Factory, Device: Pointer); cdecl; external name 'kvm_dxgi_bind';

function KvmDxgiReady: Boolean;
var
  Dir: array[0..MAX_PATH] of WideChar;
  N: UINT;
  Prefix: UnicodeString;
  Factory, Device: Pointer;
begin
  EnterCriticalSection(Guard);
  try
    if not Checked then
    begin
      Checked := True;
      N := GetSystemDirectoryW(@Dir[0], Length(Dir));
      if (N = 0) or (N >= Length(Dir)) then Exit(False);
      SetString(Prefix, PWideChar(@Dir[0]), N);
      FactoryLib := LoadLibraryW(PWideChar(Prefix + '\dxgi.dll'));
      DeviceLib := LoadLibraryW(PWideChar(Prefix + '\d3d11.dll'));
      if (FactoryLib = 0) or (DeviceLib = 0) then Exit(False);
      Factory := GetProcAddress(FactoryLib, 'CreateDXGIFactory1');
      Device := GetProcAddress(DeviceLib, 'D3D11CreateDevice');
      Ready := Assigned(Factory) and Assigned(Device);
      if Ready then Bind(Factory, Device);
    end;
    Result := Ready;
  finally
    LeaveCriticalSection(Guard);
  end;
end;

initialization
  InitCriticalSection(Guard);
finalization
  if DeviceLib <> 0 then FreeLibrary(DeviceLib);
  if FactoryLib <> 0 then FreeLibrary(FactoryLib);
  DoneCriticalSection(Guard);
{$ELSE}
function KvmDxgiReady: Boolean;
begin
  Result := True;
end;
{$ENDIF}
end.

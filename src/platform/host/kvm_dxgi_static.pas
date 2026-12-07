unit kvm_dxgi_static;

{$mode objfpc}
{$H+}

interface

uses
  ctypes;

{$LINKLIB kvm_dxgi}
{$I kvm_dxgi_link.inc}
/// Return the ABI version of the linked DXGI bridge.
function KvmDxgiAbi: cint; cdecl; external name 'kvm_dxgi_abi';
/// Open a native DXGI capture context for the requested monitor.
function KvmDxgiOpen(Monitor: PtrUInt; out Handle: Pointer; Error: PAnsiChar; Cap: cint): cint;
  cdecl; external name 'kvm_dxgi_open';

/// Read a frame from the native DXGI capture context.
function KvmDxgiRead(Handle, RGB: Pointer; Cap: csize_t; W, H: cint; Error: PAnsiChar;
  ErrorCap: cint): cint; cdecl; external name 'kvm_dxgi_read';

/// Read the bridge's cached frame through its borrowed-buffer ABI.
function KvmDxgiReadCached(Handle: Pointer; out RGB: Pointer; out Bytes: csize_t;
  W, H: cint; Error: PAnsiChar; ErrorCap: cint): cint; cdecl; external name 'kvm_dxgi_read_cached';

/// Retrieve damage rectangles for the most recent bridge acquisition.
function KvmDxgiLastDamage(Handle, Rects: Pointer; Capacity: cint): cint; cdecl; external name 'kvm_dxgi_last_damage';

/// Close a native DXGI capture context.
procedure KvmDxgiClose(Handle: Pointer); cdecl; external name 'kvm_dxgi_close';
/// Query the native DXGI context's cursor-embedding state.
function KvmDxgiCursorEmbedded(Handle: Pointer): cint; cdecl; external name
  'kvm_dxgi_cursor_embedded';

implementation

end.

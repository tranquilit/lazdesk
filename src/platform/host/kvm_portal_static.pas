unit kvm_portal_static;

{$mode objfpc}
{$H+}

interface

uses
  ctypes;

{$LINKLIB kvm_portal}
{$I kvm_portal_link.inc}
/// Return the ABI version of the linked portal capture bridge.
function KvmPortalAbi: cint; cdecl; external name 'kvm_portal_abi';
/// Open a portal capture/control session through the native bridge.
function KvmPortalOpen(Control, FPS: cint; out Handle: Pointer; Error: PAnsiChar;
  Capacity: cint): cint; cdecl; external name 'kvm_portal_open';

/// Close the native portal session.
procedure KvmPortalClose(Handle: Pointer); cdecl; external name 'kvm_portal_close';
/// Read captured pixels from the portal session.
function KvmPortalRead(Handle, Dst: Pointer; Cap: csize_t; MaxW, MaxH: cint; out W, H: cint;
  Error: PAnsiChar; ErrorCap: cint): cint; cdecl; external name 'kvm_portal_read';

/// Query whether the native portal session remains alive.
function KvmPortalAlive(Handle: Pointer): cint; cdecl; external name 'kvm_portal_alive';
/// Query whether the native portal session is active.
procedure KvmPortalActive(Handle: Pointer; Enabled: cint); cdecl; external name 'kvm_portal_active';
/// Forward pointer input to the portal session.
function KvmPortalMouse(Handle: Pointer; Action, Button: cint; X, Y: Word): cint; cdecl;
  external name 'kvm_portal_pointer';

/// Forward keyboard input to the portal session.
function KvmPortalKey(Handle: Pointer; Sym: cuint; Down: cint): cint; cdecl;
  external name 'kvm_portal_key';

/// Forward wheel input to the portal session.
function KvmPortalWheel(Handle: Pointer; Steps: cint): cint; cdecl;
  external name 'kvm_portal_wheel';

/// Forward vertical (0) or horizontal (1) scroll-wheel input.
function KvmPortalWheelAxis(Handle: Pointer; Steps, Axis: cint): cint; cdecl;
  external name 'kvm_portal_wheel_axis';

implementation

end.

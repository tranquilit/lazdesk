unit kvm_portal_static;

{$mode objfpc}
{$H+}

interface

uses
  ctypes;

{$LINKLIB kvm_portal}
{$I kvm_portal_link.inc}

type
  TKvmPortalCancel = function(Context: Pointer): cint; cdecl;

/// Return the ABI version of the linked portal capture bridge.
function KvmPortalAbi: cint; cdecl; external name 'kvm_portal_abi';
/// Ask for the local consent and open the capture/control session.
function KvmPortalOpenConfigured(Control, FPS: cint; out Handle: Pointer; Error: PAnsiChar;
  Capacity: cint; Cancel: TKvmPortalCancel; Context: Pointer; Multiple, CursorMode, RX, RY, RW,
  RH, FastScaling: cint): cint; cdecl; external name 'kvm_portal_open_configured';
/// Close the native portal session.
procedure KvmPortalClose(Handle: Pointer); cdecl; external name 'kvm_portal_close';
/// Query whether the native portal session remains alive.
function KvmPortalAlive(Handle: Pointer): cint; cdecl; external name 'kvm_portal_alive';
/// Resume or pause the PipeWire streams.
procedure KvmPortalActive(Handle: Pointer; Enabled: cint); cdecl;
  external name 'kvm_portal_active';
/// Change the production ceiling of the open streams.
procedure KvmPortalRate(Handle: Pointer; FPS: cint); cdecl; external name 'kvm_portal_rate';
/// Return the revision of the authorized geometry, zero when unknown.
function KvmPortalGeometry(Handle: Pointer): QWord; cdecl; external name 'kvm_portal_geometry';
/// Count the authorized streams.
function KvmPortalStreamCount(Handle: Pointer): cint; cdecl;
  external name 'kvm_portal_stream_count';
/// Return the borrowed handle of one stream.
function KvmPortalStreamAt(Handle: Pointer; Index: cint): Pointer; cdecl;
  external name 'kvm_portal_stream_at';
/// Copy the newest frame of a stream unless its sequence is Seen.
function KvmPortalReadSample(Handle, Dst: Pointer; Cap: csize_t; MaxW, MaxH: cint; out W, H: cint;
  Error: PAnsiChar; ErrorCap: cint; Seen: QWord; out Seq, Geometry, TimeNs: QWord): cint; cdecl;
  external name 'kvm_portal_read_sample';
/// Read the cursor metadata received with the frame Seq.
function KvmPortalCursor(Handle: Pointer; Seq: QWord; W, H: cint; out NX, NY, CW, CH, HX,
  HY: Word; out Rev: Cardinal; Pixels: Pointer; Cap: csize_t): cint; cdecl;
  external name 'kvm_portal_cursor';
/// Count the damage rectangles received with the frame Seq, -1 when unknown.
function KvmPortalDamageCount(Handle: Pointer; Seq: QWord): cint; cdecl;
  external name 'kvm_portal_damage_count';
/// Read the counters of each stream.
function KvmPortalStats(Handle, OutData: Pointer; Cap: cint): cint; cdecl;
  external name 'kvm_portal_stats';
/// Forward pointer input to the portal session.
function KvmPortalMouse(Handle: Pointer; Action, Button: cint; X, Y: Word): cint; cdecl;
  external name 'kvm_portal_pointer';
/// Forward keyboard input to the portal session.
function KvmPortalKey(Handle: Pointer; Sym: cuint; Down: cint): cint; cdecl;
  external name 'kvm_portal_key';
/// Forward vertical (0) or horizontal (1) scroll-wheel input.
function KvmPortalWheelAxis(Handle: Pointer; Steps, Axis: cint): cint; cdecl;
  external name 'kvm_portal_wheel_axis';

implementation

end.

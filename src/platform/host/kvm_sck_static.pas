unit kvm_sck_static;

{$mode objfpc}
{$H+}

interface

uses
  ctypes;

{$LINKLIB kvm_sck}
{$LINKFRAMEWORK Foundation}
{$LINKFRAMEWORK ScreenCaptureKit}
{$LINKFRAMEWORK CoreMedia}
{$LINKFRAMEWORK CoreVideo}
{$LINKFRAMEWORK CoreGraphics}
{$LINKLIB objc}
type
  TKvmSckCancel = function(Context: Pointer): cint; cdecl;

/// Open a stream of one display; blocks until the system answers or Cancel.
function KvmSckOpenConfigured(Display: Cardinal; W, H, FPS: cint; out Handle: Pointer;
  Error: PAnsiChar; Capacity: cint; Cancel: TKvmSckCancel; Context: Pointer; X, Y, RW, RH,
  ShowCursor: cint): cint; cdecl; external name 'kvm_sck_open_configured';
/// Close the ScreenCaptureKit bridge context.
procedure KvmSckClose(Handle: Pointer); cdecl; external name 'kvm_sck_close';
/// Copy the newest frame unless its sequence is Seen.
function KvmSckReadSample(Handle, RGB: Pointer; Cap: csize_t; W, H: cint; Error: PAnsiChar;
  ErrorCap: cint; Seen: QWord; out Seq, TimeNs: QWord): cint; cdecl;
  external name 'kvm_sck_read_sample';
/// Count the dirty rectangles received with the frame Seq, -1 when unknown.
function KvmSckDamageCount(Handle: Pointer; Seq: QWord): cint; cdecl;
  external name 'kvm_sck_damage_count';
/// Change the production ceiling of the open stream.
function KvmSckRate(Handle: Pointer; FPS: cint): cint; cdecl; external name 'kvm_sck_rate';
/// Query the state of the open stream.
function KvmSckAvailable(Handle: Pointer): cint; cdecl; external name 'kvm_sck_available';
/// Query the state and the user of the console session.
function KvmSckSession(Identity: PAnsiChar; Capacity: cint): cint; cdecl;
  external name 'kvm_sck_session';

implementation

end.

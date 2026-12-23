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
type TKvmSckCancel = function(Context: Pointer): cint; cdecl;
function KvmSckOpenCancelable(Display: Cardinal; W, H, FPS: cint; out Handle: Pointer;
  Error: PAnsiChar; Capacity: cint; Cancel: TKvmSckCancel; Context: Pointer): cint; cdecl;
  external name 'kvm_sck_open_cancelable';

function KvmSckOpenConfigured(Display: Cardinal; W,H,FPS: cint; out Handle: Pointer;
  Error: PAnsiChar; Capacity: cint; Cancel: TKvmSckCancel; Context: Pointer;
  X,Y,RW,RH,ShowCursor: cint): cint; cdecl; external name 'kvm_sck_open_configured';

/// Open a linked ScreenCaptureKit bridge capture context.
function KvmSckOpen(Display: Cardinal; W, H, FPS: cint; out Handle: Pointer; Error: PAnsiChar;
  Capacity: cint): cint; cdecl; external name 'kvm_sck_open';

/// Read a frame from the ScreenCaptureKit bridge.
function KvmSckDamageCount(Handle: Pointer; Seq: QWord): cint; cdecl;
  external name 'kvm_sck_damage_count';
function KvmSckRead(Handle, RGB: Pointer; Cap: csize_t; W, H: cint; Error: PAnsiChar;
  ErrorCap: cint): cint; cdecl; external name 'kvm_sck_read';

function KvmSckReadSample(Handle, RGB: Pointer; Cap: csize_t; W, H: cint; Error: PAnsiChar;
  ErrorCap: cint; Seen: QWord; out Seq, TimeNs: QWord): cint; cdecl; external name 'kvm_sck_read_sample';
function KvmSckRate(Handle: Pointer; FPS: cint): cint; cdecl; external name 'kvm_sck_rate';
/// Close the ScreenCaptureKit bridge context.
procedure KvmSckClose(Handle: Pointer); cdecl; external name 'kvm_sck_close';
/// Query whether the linked ScreenCaptureKit backend is available.
function KvmSckAvailable(Handle: Pointer): cint; cdecl; external name 'kvm_sck_available';
/// Query the bridge's session state.
function KvmSckSession(Identity: PAnsiChar; Capacity: cint): cint; cdecl;
  external name 'kvm_sck_session';

implementation

end.

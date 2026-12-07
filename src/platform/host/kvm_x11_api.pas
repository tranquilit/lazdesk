unit kvm_x11_api;

{$mode objfpc}
{$H+}
{$packrecords c}

interface

uses
  ctypes;

type
  /// Pointer to the XImage structure used by the Xlib image bindings.
  PXImage = ^TXImage;

  /// Prefix of the native XImage structure required by the capture code.
  TXImage = record
    width, height, xoffset, format: CInt;
    data: PByte;
    byte_order, bitmap_unit, bitmap_bit_order, bitmap_pad: CInt;
    depth, bytes_per_line, bits_per_pixel: CInt;
    red_mask, green_mask, blue_mask: CULong;
  end;
type
  /// Native XWindowAttributes structure used for querying window geometry.
  TXWindowAttributes = record
    x, y, width, height, border_width, depth: CInt;
    visual: Pointer;
    root: CULong;
    win_class, bit_gravity, win_gravity, backing_store: CInt;
    backing_planes, backing_pixel: CULong;
    save_under: CInt;
    colormap: CULong;
    map_installed, map_state: CInt;
    all_event_masks, your_event_mask, do_not_propagate_mask: CLong;
    override_redirect: CInt;
    screen: Pointer;
  end;

  /// Native XShmSegmentInfo structure for an X11 shared-memory image.
  TXShmInfo = record
    shmseg: CULong;
    shmid: CInt;
    shmaddr: Pointer;
    readOnly: CInt;
  end;

  /// Callback type matching the native Xlib error handler ABI.
  TXErrorHandler = function(D, E: Pointer): CInt; cdecl;

  /// Pointer to a native X11 key symbol value.
  PKeySym = ^CULong;

/// Xlib binding for retrieving window attributes.
function XGetWindowAttributes(D: Pointer; W: CULong; out Attr: TXWindowAttributes): CInt; cdecl;
  external 'libX11.so.6';

/// Xlib binding copying drawable pixels into an existing image.
function XGetSubImage(D: Pointer; W: CULong; X, Y: CInt; Width, Height: CUInt; PlaneMask: CULong;
  Format: CInt; Dest: PXImage; DX, DY: CInt): PXImage; cdecl; external 'libX11.so.6';

/// Xlib binding returning the screen's default visual.
function XDefaultVisual(D: Pointer; Screen: CInt): Pointer; cdecl; external 'libX11.so.6';
/// Xlib binding returning the screen's default pixel depth.
function XDefaultDepth(D: Pointer; Screen: CInt): CInt; cdecl; external 'libX11.so.6';
/// Xlib binding synchronizing outstanding display requests.
function XSync(D: Pointer; Discard: CInt): CInt; cdecl; external 'libX11.so.6';
/// Xlib binding replacing the process-wide X error handler.
function XSetErrorHandler(Handler: TXErrorHandler): TXErrorHandler; cdecl; external 'libX11.so.6';
/// Optional MIT-SHM binding querying shared-memory support.
function XShmQueryExtension(D: Pointer): CInt; cdecl;
/// Optional MIT-SHM binding creating a shared-memory XImage.
function XShmCreateImage(D, Visual: Pointer; Depth: CUInt; Format: CInt; Data: Pointer;
  var Info: TXShmInfo; W, H: CUInt): PXImage; cdecl;

/// Optional MIT-SHM binding attaching a segment to the X server.
function XShmAttach(D: Pointer; var Info: TXShmInfo): CInt; cdecl;
/// Optional MIT-SHM binding detaching a segment from the X server.
function XShmDetach(D: Pointer; var Info: TXShmInfo): CInt; cdecl;
/// Optional MIT-SHM binding reading drawable pixels into shared memory.
function XShmGetImage(D: Pointer; Drawable: CULong; Image: PXImage; X, Y: CInt;
  PlaneMask: CULong): CInt; cdecl;

/// System V shared-memory binding for obtaining a segment identifier.
function shmget(Key: CInt; Size: csize_t; Flags: CInt): CInt; cdecl; external 'c' name 'shmget';
/// System V shared-memory binding for attaching a segment.
function shmat(ID: CInt; Addr: Pointer; Flags: CInt): Pointer; cdecl; external 'c' name 'shmat';
/// System V shared-memory binding for detaching a segment.
function shmdt(Addr: Pointer): CInt; cdecl; external 'c' name 'shmdt';
/// System V shared-memory binding for segment control operations.
function shmctl(ID, Cmd: CInt; Data: Pointer): CInt; cdecl; external 'c' name 'shmctl';
/// Xlib binding returning the display's supported keycode range.
function XDisplayKeycodes(D: Pointer; out MinCode, MaxCode: CInt): CInt; cdecl;
  external 'libX11.so.6';

/// Xlib binding retrieving keycode-to-keysym mappings.
function XGetKeyboardMapping(D: Pointer; First: Byte; Count: CInt; out PerCode: CInt): PKeySym;
  cdecl; external 'libX11.so.6';

/// Xlib binding updating the keyboard mapping.
function XChangeKeyboardMapping(D: Pointer; First, PerCode: CInt; Syms: PKeySym;
  Count: CInt): CInt; cdecl; external 'libX11.so.6';

/// Xlib binding freeing a buffer allocated by Xlib.
function XFree(Data: Pointer): CInt; cdecl; external 'libX11.so.6';
/// Xlib binding reading the current keyboard-state bitmap.
function XQueryKeymap(D: Pointer; Keys: PAnsiChar): CInt; cdecl; external 'libX11.so.6';
/// XKB binding resolving a keycode to a keysym for a group and level.
function XkbKeycodeToKeysym(D: Pointer; Key: Byte; Group, Level: CInt): CULong; cdecl;
  external 'libX11.so.6';
type
  /// Native XKB keyboard state structure for modifier and group information.
  TXkbState = record
    group, locked_group: Byte;
    base_group, latched_group: CUShort;
    mods, base_mods, latched_mods, locked_mods, compat_state, grab_mods, compat_grab_mods,
      lookup_mods, compat_lookup_mods: Byte;
    ptr_buttons: CUShort;
  end;

/// XKB binding reading the current keyboard group and modifier state.
function XkbGetState(D: Pointer; Device: CUInt; out State: TXkbState): CInt; cdecl;
  external 'libX11.so.6';

/// XKB binding changing locked modifiers.
function XkbLockModifiers(D: Pointer; Device, Affect, Values: CUInt): CInt; cdecl;
  external 'libX11.so.6';

/// Xlib binding opening a display connection.
function XOpenDisplay(Name: PAnsiChar): Pointer; cdecl; external 'libX11.so.6' name 'XOpenDisplay';
/// Xlib binding closing a display connection.
function XCloseDisplay(D: Pointer): CInt; cdecl; external 'libX11.so.6' name 'XCloseDisplay';
/// Xlib binding returning a display connection's name.
function XDisplayString(D: Pointer): PAnsiChar; cdecl;
  external 'libX11.so.6' name 'XDisplayString';
/// Xlib binding returning the default screen number.
function XDefaultScreen(D: Pointer): CInt; cdecl; external 'libX11.so.6' name 'XDefaultScreen';
/// Xlib binding returning the root window for the selected screen.
function XRootWindow(D: Pointer; Screen: CInt): CULong; cdecl; external 'libX11.so.6' name
  'XRootWindow';

/// Xlib binding returning screen width in pixels.
function XDisplayWidth(D: Pointer; Screen: CInt): CInt; cdecl; external 'libX11.so.6' name
  'XDisplayWidth';

/// Xlib binding returning screen height in pixels.
function XDisplayHeight(D: Pointer; Screen: CInt): CInt; cdecl; external 'libX11.so.6' name
  'XDisplayHeight';

/// Xlib binding obtaining a drawable image.
function XGetImage(D: Pointer; Drawable: CULong; X, Y: CInt; W, H: CUInt; PlaneMask: CULong;
  Format: CInt): PXImage; cdecl; external 'libX11.so.6' name 'XGetImage';

/// Xlib binding reading a pixel from an XImage.
function XGetPixel(Img: PXImage; X, Y: CInt): CULong; cdecl; external 'libX11.so.6' name
  'XGetPixel';

/// Xlib binding releasing an XImage.
function XDestroyImage(Img: PXImage): CInt; cdecl; external 'libX11.so.6' name 'XDestroyImage';
/// Xlib binding querying pointer location and button/modifier state.
function XQueryPointer(D: Pointer; W: CULong; var RootReturn, ChildReturn: CULong; var RootX,
  RootY, WinX, WinY: CInt; var Mask: CUInt): CInt; cdecl; external 'libX11.so.6' name
  'XQueryPointer';

/// Xlib binding resolving a key symbol to a keycode.
function XKeysymToKeycode(D: Pointer; Sym: CULong): Byte; cdecl; external 'libX11.so.6' name
  'XKeysymToKeycode';

/// Xlib binding flushing buffered display requests.
function XFlush(D: Pointer): CInt; cdecl; external 'libX11.so.6' name 'XFlush';
/// Optional XTest binding querying input-injection support.
function XTestQueryExtension(D: Pointer; var EventBase, ErrorBase, Major, Minor: CInt): CInt;
  cdecl;

/// Optional XTest binding injecting pointer motion.
function XTestFakeMotionEvent(D: Pointer; Screen, X, Y: CInt; Delay: CULong): CInt; cdecl;

/// Optional XTest binding injecting a pointer-button transition.
function XTestFakeButtonEvent(D: Pointer; Button: CUInt; Press: CInt; Delay: CULong): CInt; cdecl;

/// Optional XTest binding injecting a key transition.
function XTestFakeKeyEvent(D: Pointer; Keycode: CUInt; Press: CInt; Delay: CULong): CInt; cdecl;

implementation

uses
  Dynlibs;
type
  TXShmQueryExtension = function(D: Pointer): CInt; cdecl;
  TXShmCreateImage = function(D, Visual: Pointer; Depth: CUInt; Format: CInt; Data: Pointer;
  var Info: TXShmInfo; W, H: CUInt): PXImage; cdecl;
  TXShmAttach = function(D: Pointer; var Info: TXShmInfo): CInt; cdecl;
  TXShmDetach = function(D: Pointer; var Info: TXShmInfo): CInt; cdecl;
  TXShmGetImage = function(D: Pointer; Drawable: CULong; Image: PXImage; X, Y: CInt;
  PlaneMask: CULong): CInt; cdecl;
  TXTestQueryExtension = function(D: Pointer; var EventBase, ErrorBase, Major, Minor: CInt): CInt;
  cdecl;
  TXTestFakeMotionEvent = function(D: Pointer; Screen, X, Y: CInt; Delay: CULong): CInt; cdecl;
  TXTestFakeButtonEvent = function(D: Pointer; Button: CUInt; Press: CInt; Delay: CULong): CInt; cdecl;
  TXTestFakeKeyEvent = function(D: Pointer; Keycode: CUInt; Press: CInt; Delay: CULong): CInt; cdecl;
var
  ExtLib, TestLib: TLibHandle;
  PXShmQueryExtension: TXShmQueryExtension;
  PXShmCreateImage: TXShmCreateImage;
  PXShmAttach: TXShmAttach;
  PXShmDetach: TXShmDetach;
  PXShmGetImage: TXShmGetImage;
  PXTestQueryExtension: TXTestQueryExtension;
  PXTestFakeMotionEvent: TXTestFakeMotionEvent;
  PXTestFakeButtonEvent: TXTestFakeButtonEvent;
  PXTestFakeKeyEvent: TXTestFakeKeyEvent;
function XShmQueryExtension(D: Pointer): CInt; cdecl;
begin
  if not Assigned(PXShmQueryExtension) then
    Exit(0);
  Result := PXShmQueryExtension(D);
end;

function XShmCreateImage(D, Visual: Pointer; Depth: CUInt; Format: CInt; Data: Pointer;
  var Info: TXShmInfo; W, H: CUInt): PXImage; cdecl;
begin
  if not Assigned(PXShmCreateImage) then
    Exit(nil);
  Result := PXShmCreateImage(D, Visual, Depth, Format, Data, Info, W, H);
end;

function XShmAttach(D: Pointer; var Info: TXShmInfo): CInt; cdecl;
begin
  if not Assigned(PXShmAttach) then
    Exit(0);
  Result := PXShmAttach(D, Info);
end;

function XShmDetach(D: Pointer; var Info: TXShmInfo): CInt; cdecl;
begin
  if not Assigned(PXShmDetach) then
    Exit(0);
  Result := PXShmDetach(D, Info);
end;

function XShmGetImage(D: Pointer; Drawable: CULong; Image: PXImage; X, Y: CInt;
  PlaneMask: CULong): CInt; cdecl;
begin
  if not Assigned(PXShmGetImage) then
    Exit(0);
  Result := PXShmGetImage(D, Drawable, Image, X, Y, PlaneMask);
end;

function XTestQueryExtension(D: Pointer; var EventBase, ErrorBase, Major, Minor: CInt): CInt;
  cdecl;
begin
  if not Assigned(PXTestQueryExtension) then
    Exit(0);
  Result := PXTestQueryExtension(D, EventBase, ErrorBase, Major, Minor);
end;

function XTestFakeMotionEvent(D: Pointer; Screen, X, Y: CInt; Delay: CULong): CInt; cdecl;
begin
  if not Assigned(PXTestFakeMotionEvent) then
    Exit(0);
  Result := PXTestFakeMotionEvent(D, Screen, X, Y, Delay);
end;

function XTestFakeButtonEvent(D: Pointer; Button: CUInt; Press: CInt; Delay: CULong): CInt; cdecl;
begin
  if not Assigned(PXTestFakeButtonEvent) then
    Exit(0);
  Result := PXTestFakeButtonEvent(D, Button, Press, Delay);
end;

function XTestFakeKeyEvent(D: Pointer; Keycode: CUInt; Press: CInt; Delay: CULong): CInt; cdecl;
begin
  if not Assigned(PXTestFakeKeyEvent) then
    Exit(0);
  Result := PXTestFakeKeyEvent(D, Keycode, Press, Delay);
end;

procedure LoadExtensions;
begin
  ExtLib := LoadLibrary('libXext.so.6');
  if ExtLib <> NilHandle then
  begin
    Pointer(PXShmQueryExtension) := GetProcedureAddress(ExtLib, 'XShmQueryExtension');
    Pointer(PXShmCreateImage) := GetProcedureAddress(ExtLib, 'XShmCreateImage');
    Pointer(PXShmAttach) := GetProcedureAddress(ExtLib, 'XShmAttach');
    Pointer(PXShmDetach) := GetProcedureAddress(ExtLib, 'XShmDetach');
    Pointer(PXShmGetImage) := GetProcedureAddress(ExtLib, 'XShmGetImage');
    if not (Assigned(PXShmQueryExtension) and Assigned(PXShmCreateImage) and Assigned(PXShmAttach) and Assigned(PXShmDetach) and Assigned(PXShmGetImage)) then
    begin
      PXShmQueryExtension := nil;
      PXShmCreateImage := nil;
      PXShmAttach := nil;
      PXShmDetach := nil;
      PXShmGetImage := nil;
      UnloadLibrary(ExtLib);
      ExtLib := NilHandle;
    end;
  end;
  TestLib := LoadLibrary('libXtst.so.6');
  if TestLib <> NilHandle then
  begin
    Pointer(PXTestQueryExtension) := GetProcedureAddress(TestLib, 'XTestQueryExtension');
    Pointer(PXTestFakeMotionEvent) := GetProcedureAddress(TestLib, 'XTestFakeMotionEvent');
    Pointer(PXTestFakeButtonEvent) := GetProcedureAddress(TestLib, 'XTestFakeButtonEvent');
    Pointer(PXTestFakeKeyEvent) := GetProcedureAddress(TestLib, 'XTestFakeKeyEvent');
    if not (Assigned(PXTestQueryExtension) and Assigned(PXTestFakeMotionEvent) and Assigned(PXTestFakeButtonEvent) and Assigned(PXTestFakeKeyEvent)) then
    begin
      PXTestQueryExtension := nil;
      PXTestFakeMotionEvent := nil;
      PXTestFakeButtonEvent := nil;
      PXTestFakeKeyEvent := nil;
      UnloadLibrary(TestLib);
      TestLib := NilHandle;
    end;
  end;
end;
initialization
  LoadExtensions;
finalization
  if TestLib <> NilHandle then
    UnloadLibrary(TestLib);
  if ExtLib <> NilHandle then
    UnloadLibrary(ExtLib);

end.

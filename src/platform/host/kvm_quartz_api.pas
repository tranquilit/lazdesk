unit kvm_quartz_api;

{$mode objfpc}
{$H+}
{$packrecords c}

interface

{$IFNDEF DARWIN}
{$FATAL kvm_quartz_api requires macOS}
{$ENDIF}
{$linkframework CoreGraphics}
{$linkframework ApplicationServices}
{$linkframework CoreFoundation}

uses
  ctypes;

// On Darwin, FPC automatically prefixes C symbols with '_'.
// Do not include it in 'external name' (otherwise __CG... / __CF...).

type
  /// Quartz point structure matching the native ABI.
  TCGPoint = record
    X, Y: Double;
  end;

  /// Quartz size structure matching the native ABI.
  TCGSize = record
    Width, Height: Double;
  end;

  /// Quartz rectangle structure matching the native ABI.
  TCGRect = record
    Origin: TCGPoint;
    Size: TCGSize;
  end;

/// Quartz binding for enumerating active display identifiers.
function CGGetActiveDisplayList(Max: CUInt; Displays, Count: PCUInt): CInt; cdecl;
  external name 'CGGetActiveDisplayList';

/// Quartz binding returning a display's pixel width.
function CGDisplayPixelsWide(DisplayID: CUInt): NativeUInt; cdecl; external name
  'CGDisplayPixelsWide';

/// Quartz binding returning a display's pixel height.
function CGDisplayPixelsHigh(DisplayID: CUInt): NativeUInt; cdecl; external name
  'CGDisplayPixelsHigh';

/// Quartz binding for changing an event's modifier flags.
procedure CGEventSetFlags(Event: Pointer; Flags: QWord); cdecl; external name 'CGEventSetFlags';
/// Quartz binding for setting an event's integer field.
procedure CGEventSetIntegerValueField(Event: Pointer; Field: CUInt; Value: Int64); cdecl;
  external name 'CGEventSetIntegerValueField';

/// Quartz binding returning the main display identifier.
function CGMainDisplayID: CUInt; cdecl; external name 'CGMainDisplayID';
/// Quartz binding for checking screen-recording permission.
function CGPreflightScreenCaptureAccess: Boolean; cdecl; external name
  'CGPreflightScreenCaptureAccess';

/// Quartz binding for requesting screen-recording permission.
function CGRequestScreenCaptureAccess: Boolean; cdecl; external name 'CGRequestScreenCaptureAccess';
/// Quartz binding returning display bounds in desktop coordinates.
function CGDisplayBounds(DisplayID: CUInt): TCGRect; cdecl; external name 'CGDisplayBounds';
/// Quartz binding creating an event object.
function CGEventCreate(Source: Pointer): Pointer; cdecl; external name 'CGEventCreate';
/// Quartz binding returning an event's desktop location.
function CGEventGetLocation(Event: Pointer): TCGPoint; cdecl; external name 'CGEventGetLocation';
/// Quartz binding creating a mouse event.
function CGEventCreateMouseEvent(Source: Pointer; EventType: CUInt; Position: TCGPoint;
  Button: CUInt): Pointer; cdecl; external name 'CGEventCreateMouseEvent';

/// Quartz binding creating a keyboard event.
function CGEventCreateKeyboardEvent(Source: Pointer; KeyCode: Word; KeyDown: Boolean): Pointer;
  cdecl; external name 'CGEventCreateKeyboardEvent';

/// Quartz binding creating a scroll-wheel event.
function CGEventCreateScrollWheelEvent(Source: Pointer; Units, WheelCount: CUInt;
  Wheel1: CInt): Pointer; cdecl; varargs; external name 'CGEventCreateScrollWheelEvent';

/// Quartz binding setting Unicode text on a keyboard event.
procedure CGEventKeyboardSetUnicodeString(Event: Pointer; StringLength: NativeUInt;
  UnicodeString: PWord); cdecl; external name 'CGEventKeyboardSetUnicodeString';

/// Quartz binding posting an event to the configured event tap.
procedure CGEventPost(Tap: CUInt; Event: Pointer); cdecl; external name 'CGEventPost';
/// Core Foundation binding releasing an owned object reference.
procedure CFRelease(Obj: Pointer); cdecl; external name 'CFRelease';
/// Accessibility binding querying whether the process is trusted for control.
function AXIsProcessTrusted: Boolean; cdecl; external name 'AXIsProcessTrusted';

implementation

end.

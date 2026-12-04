# Core — types, status and geometry

`lazdesk.core`

Base contracts; no OS, LCL or mORMot2 dependency. All other components use these types.

## Values and limits

| Type | Meaning |
|---|---|
| `TLdFrameInfo` | Width, height, packed stride, format, sequence, monotonic timestamp in ms |
| `TLdFrame` | Metadata and immutable `RawByteString` pixels (top-down) |
| `TLdEncoded` | Same metadata for decoded surface, codec, keyframe flag and encoded bytes |
| `TLdEncodedPatch/Update` | Pixel rectangles and independently encoded patches, with old/new sequence and time |
| `TLdRect` / `TLdRects` | X/Y origin and W/H extents; pixel rectangles use nonnegative coordinates |
| `TLdDisplay` / `TLdDisplayLayout` | Stable ID, name, signed logical bounds, physical pixel size; layout also gives transmitted width/height |
| `TLdPermission(s)` | View, keyboard, mouse, clipboard read/write; set of rights, not control state |
| `TLdCapability(s)` | Adapter capabilities; not an authorization decision |
| `TLdCodec` | RAW, RLE, JPEG, H264 (stable ordinals) |

RGB24/BGR24 = 3 bytes/pixel; BGRX32/BGRA32 = 4. No padding: stride must equal width × BPP. Side <= 32768, total <= 16,777,216 pixels. Frame max 64 MiB, encoded max 128 MiB, message max 8 MiB, text max 65536 bytes, displays max 64, patches max 128 on serialized deltas. A valid frame is not necessarily a valid network message.

| Status | Meaning (operation-specific) |
|---|---|
| `lsOk` | Completed/accepted; check the operation's contract |
| `lsAgain` | Not ready, unchanged, pending or temporarily unavailable |
| `lsClosed` | Closed, stopped or EOF |
| `lsUnsupported` | Capability unavailable |
| `lsDenied` | Authorization or authentication rejected |
| `lsInvalid` | Invalid data, geometry, sequence or arguments |
| `lsFull` | Bounded capacity exhausted; for delta also request full frame |
| `lsFailed` | Backend/processing/I/O failure |

## Functions

| API | Parameters and return |
|---|---|
| `BytesPerPixel(F)` | 3 or 4 for supported pixel format |
| `FrameSize(I)` | Expected byte count; 0 for invalid dimensions/stride |
| `ValidFrame(F)` | True iff metadata and byte count agree |
| `ValidRect(R,W,H)` | True for positive rectangle entirely inside surface |
| `NewFrame(W,H,Fmt,Seq,TimeMs)` | Zeroed packed buffer; raises `ELazDesk` for invalid width/size |
| `SurfaceLayout(W,H)` | Opaque layout with bounds at zero and no monitor items; validate separately |
| `ValidDisplayLayout(L)` | Valid bounds/size, unique IDs, names, contained display areas |
| `IntersectArea(A,B,Area)` | True and intersection, False for empty/overflow; signed bounds allowed |
| `DisplayArea(L,Index,Area)` | Zero-based display index to transmitted pixel rect; False for invalid/outside |
| `MapViewportPoint(Area,FrameW,FrameH,X,Y,W,H,NX,NY)` | Map local viewport point to normalized whole-frame `Word` coordinates; False outside |
| `StatusText(S)` | Lowercase status name |
| `Require(S,Where)` | No-op for `lsOk`; else raises `ELazDesk` with location and status |
| `PermissionBits(P)` / `ParsePermissions(B,P)` | Encode/decode low 5 bits; parsing rejects reserved bits, clears P on failure |

```pascal
F := NewFrame(320, 200, pfRGB24, 1, GetTickCount64);
UniqueString(F.Pixels); // before writing through a pointer
Require(lsOk, 'example');
```

**Risk:** never mutate shared frame strings or arrays through pointers. Copy/`UniqueString` first; dynamic arrays require `Copy` before edits. Capture `TimeMs` is not UTC. Coordinates of an authorized desktop may be negative but transmitted pixel rectangles may not.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.core.pas) · interface ends before line 101.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  SysUtils;

const
  LDMaxSide = 32768;
  LDMaxPixels = 16777216; // 64 MiB at 32 bpp; independently of wire limit
  LDMaxPayload = 8 * 1024 * 1024; // per transport message
  LDMaxEncodedBytes = LDMaxPixels * 8; // worst-case RLE, independent of transport
  LDMaxText = 65536;
  LDVersion = 8;
  LDMaxDisplays = 64;
  LDMaxDisplayName = 128;
  LDMaxPatches = 128;

type
  TLdStatus = (lsOk, lsAgain, lsClosed, lsUnsupported, lsDenied, lsInvalid, lsFull, lsFailed);
  ELazDesk = class(Exception);
  TLdPixelFormat = (pfRGB24, pfBGR24, pfBGRX32, pfBGRA32);
  TLdRect = record
    X, Y, W, H: Integer;
  end;
  TLdRects = array of TLdRect;
  TLdFrameInfo = record
    Width, Height, Stride: Integer;
    Format: TLdPixelFormat;
    Sequence, TimeMs: QWord;
  end;
  // Value semantics: Pixels is a reference-counted string. Never write via
  // a shared pointer. Producers publish immutable values; writers UniqueString.
  TLdFrame = record
    Info: TLdFrameInfo;
    Pixels: RawByteString;
  end;
  TLdCodec = (lcRaw, lcRle, lcJpeg, lcH264);
  TLdEncoded = record
    Info: TLdFrameInfo;
    Codec: TLdCodec;
    KeyFrame: Boolean;
    Data: RawByteString;
  end;

  TLdEncodedPatch = record
    Area: TLdRect;
    Encoded: TLdEncoded;
  end;
  TLdEncodedPatches = array of TLdEncodedPatch;
  TLdEncodedUpdate = record
    BaseSequence, Sequence, TimeMs: QWord;
    Patches: TLdEncodedPatches;
  end;
  TLdPermission = (lpView, lpKeyboard, lpMouse, lpClipboardRead, lpClipboardWrite);
  TLdPermissions = set of TLdPermission;
  TLdCapability = (capCapture, capMonitorSelection, capCursorEmbedded, capKeyboard, capMouse,
    capClipboard, capPermissionPrompt, capMultiInstance);
  TLdCapabilities = set of TLdCapability;
  TLdDisplay = record
    Id: QWord;
    Name: string;
    Bounds: TLdRect;
    PixelWidth, PixelHeight: Integer;
  end;
  TLdDisplays = array of TLdDisplay;

  // Bounds and item Bounds are desktop logical coordinates (signed origin).
  // Width/Height describe the transmitted pixel surface, not the native DPI.
  // No items means the source exposes only an opaque captured surface.
  TLdDisplayLayout = record
    Bounds: TLdRect;
    Width, Height: Integer;
    Items: TLdDisplays;
  end;

function SurfaceLayout(W, H: Integer): TLdDisplayLayout;
function ValidDisplayLayout(const L: TLdDisplayLayout): Boolean;
function DisplayArea(const L: TLdDisplayLayout; Index: Integer;
  out Area: TLdRect): Boolean;
function IntersectArea(const A, B: TLdRect; out Area: TLdRect): Boolean;
// Map a viewport-local point to the normalization of the ENTIRE capture.
function MapViewportPoint(const Area: TLdRect; FrameW, FrameH, X, Y, W, H: Integer;
  out NX, NY: Word): Boolean;

function BytesPerPixel(F: TLdPixelFormat): Integer;
function FrameSize(const I: TLdFrameInfo): SizeInt;
function ValidFrame(const F: TLdFrame): Boolean;
function ValidRect(const R: TLdRect; W, H: Integer): Boolean;
function NewFrame(W, H: Integer; Fmt: TLdPixelFormat; Seq, TimeMs: QWord): TLdFrame;
function StatusText(S: TLdStatus): string;
procedure Require(S: TLdStatus; const Where: string);
function PermissionBits(P: TLdPermissions): Byte;
function ParsePermissions(B: Byte; out P: TLdPermissions): Boolean;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `NewFrame` | 262 | — | ELazDesk: Invalid frame size; ELazDesk: Invalid width |
| `Require` | 290 | — | ELazDesk |

<!-- END GENERATED API -->

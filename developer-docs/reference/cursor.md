# Cursor snapshots and compositing

`lazdesk.cursor`

`TLdCursor` uses normalized X/Y, position/visibility-known flags, shape size and hotspot, shape revision and premultiplied BGRA bytes. Max side 256. Reserved `LDCursorInvertPixel` (`#255#255#255#0`) inverts underlying RGB for legacy Windows XOR cursors. `ILdCursorProvider.ReadCursor` samples state; `ILdCursorSink.ConsumeCursor` receives state. Native provider may be unsupported, hidden or unchanged.

| Function | Result |
|---|---|
| `ValidCursor(Cursor)` | Validate flags, bounds, shape/hotspot and length |
| `CursorArea(Frame,Cursor,Area)` | `lsOk` clipped affected pixel rect; `lsAgain` hidden/outside; `lsInvalid` bad frame/cursor |
| `CursorPatch(Frame,Cursor,Area,Patch)` | Same status; compose only affected pixels into separate patch, preserving underlying frame |

```pascal
if Provider.ReadCursor(C) = lsOk then
begin
  FrameCopy := Frame;
  S := CursorPatch(Frame, C, R, Overlay);
  if S = lsOk then Require(ApplyPatch(FrameCopy, R, Overlay), 'cursor');
end;
```

Initialize `FrameCopy := Frame` before patch; do not modify canonical video reference. Overlay current cursor when exporting an image; display overlay may be optional. Some backends embed cursor in captured pixels, others cannot provide independent cursor. Avoid double cursor. Older LDREC readers may treat XOR pixel as transparent.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.cursor.pas) · interface ends before line 55.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core;

const
  /// Maximum cursor shape width or height in pixels.
  LDMaxCursorSide = 256;
  /// Invalid premultiplied BGRA, reserved for legacy Windows XOR cursors.
  LDCursorInvertPixel = #255#255#255#0;

type
  /// Cursor visibility, normalized position, revision and optional pixel shape.
  TLdCursor = record
    X, Y: Word;  // normalized relative to current selected desktop
    PositionKnown, Visible, VisibilityKnown: Boolean;
    Width, Height, HotX, HotY: Word;
    ShapeRevision: Cardinal;
    PremultipliedBGRA: RawByteString;  // alpha pixels or LDCursorInvertPixel
  end;

  /// Portable source of native cursor state.
  ILdCursorProvider = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A27}']
    /// Acquire the current cursor position and shape.
    function ReadCursor(out Cursor: TLdCursor):
      TLdStatus;
  end;

  /// Consumer of cursor updates, separate from frame presentation.
  ILdCursorSink = interface
    ['{70D765BA-AB2E-4BB7-8713-CE32200BB9D0}']
    /// Deliver a cursor update to the sink.
    function ConsumeCursor(const Cursor: TLdCursor):
      TLdStatus;
  end;

/// Validate cursor metadata and shape-buffer geometry.
function ValidCursor(const Cursor: TLdCursor): Boolean;
/// Compute the cursor's visible footprint in the target frame.
function CursorArea(const Frame: TLdFrame; const Cursor: TLdCursor;
  out Area: TLdRect): TLdStatus;
/// Produce only the affected rectangle, without altering the base surface.
// lsAgain = hidden/unknown/outside. Source pixels remain unmodified.
function CursorPatch(const Frame: TLdFrame; const Cursor: TLdCursor; out Area: TLdRect;
  out Patch: TLdFrame): TLdStatus;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `CursorArea` | 81 | lsAgain, lsInvalid, lsOk | — |

<!-- END GENERATED API -->

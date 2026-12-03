# LCL renderer and shared viewports

`lazdesk.renderer.lcl`

`TLdView.Create(AOwner)` is a `TCustomControl`; set Parent/Align. `CreateLclRenderer(View)` returns an `ILdFrameSink` supporting update and cursor capabilities. All operations run on the LCL main thread. The form owns the view; sinks reference it but do not own it.

| API | Contract |
|---|---|
| `Present(F)` / `PresentUpdate(F,BaseSequence,Areas)` | `TLdStatus`; full snapshot or damage hint; invalid base falls back to full where supported |
| `PresentCursor(ACursor)` | Overlay separate cursor (including XOR); validate geometry/payload |
| `Clear` | Clear source frame and invalidate |
| `SetSource(Source)` | Secondary mirror shares original bitmap/DIB and frame; `nil` detaches source |
| `SetViewport(Area,AEnabled)` | Single captured-pixel region or disable viewport |
| `SetViewports(Areas)` | Combine selected rects, leave gaps black; empty/invalid array leaves an empty enabled viewport; call SetViewport with AEnabled=False to restore whole view |
| `FrameSequence` / `FrameDimensions(W,H)` | Current displayed sequence (0 before frame) / dimensions if available |
| `MapPoint(X,Y,Clamp,NX,NY)` | True and normalized whole-frame coordinates for valid viewport point; clamp for drag only |

```pascal
View := TLdView.Create(Self);
View.Parent := Self;
View.Align := alClient;
Sink := CreateLclRenderer(View);
```

LCL events published include OnMouseMove/Down/Up, OnMouseWheel, OnExit; viewer handles keyboard on form. Main view may be mirrored into detached windows; use `DisplayArea` to obtain areas. `LAZDESK_RAW_IMAGE=0` disables optimized import/DIB for diagnosis. See [rendering guide](../guides/rendering.md).

**Risk:** stop timers and release sinks before destroying form; don't present into a mirror. Recheck layout after epoch. Window-system paint/invalidation and focus are platform-sensitive. No automatic native cursor replacement or server-side display selection.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.renderer.lcl.pas) · interface ends before line 77.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  Classes,
  Controls,
  Graphics,
  Types,
  lazdesk.core,
  lazdesk.pipeline,
  lazdesk.cursor,
  lazdesk.presentation
  {$IFDEF WINDOWS},
  lazdesk.renderer.windows
  {$ENDIF};

type
  // All calls must run on LCL main thread. The form owns TLdView. Release
  // every sink referring to it before destroying it.
  TLdView = class(TCustomControl)
  // Private implementation members omitted.
  protected
    procedure Paint; override;
    procedure Notification(AComponent: TComponent; Operation: TOperation); override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    function Present(const F: TLdFrame): TLdStatus;
    function PresentUpdate(const F: TLdFrame; BaseSequence: QWord;
      const Areas: TLdRects): TLdStatus;
    function PresentCursor(const ACursor: TLdCursor): TLdStatus;
    procedure Clear;
    // Secondary views share the source's immutable frame and persistent
    // bitmap/DIB. They never decode, allocate a full bitmap, or own a sink.
    procedure SetSource(Source: TLdView);
    procedure SetViewport(const Area: TLdRect; AEnabled: Boolean);
    // Fuse selected captured-pixel rectangles; unselected pixels remain black.
    procedure SetViewports(const Areas: TLdRects);
    function FrameSequence: QWord;
    function FrameDimensions(out W, H: Integer): Boolean;
    function MapPoint(X, Y: Integer; Clamp: Boolean; out NX, NY: Word): Boolean;
  published
    property OnMouseMove;
    property OnMouseDown;
    property OnMouseUp;
    property OnMouseWheel;
    property OnExit;
  end;

function CreateLclRenderer(View: TLdView): ILdFrameSink;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdView.SetSource` | 147 | — | ELazDesk: A mirror requires a root presentation view |
| `TLdView.PresentUpdate` | 480 | lsFailed, lsInvalid, lsOk, lsUnsupported | — |
| `TLdView.PresentCursor` | 562 | lsInvalid, lsOk, lsUnsupported | — |
| `TLdLclRenderer.Create` | 613 | — | ELazDesk: Missing LCL view |

<!-- END GENERATED API -->

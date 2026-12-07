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

## Selecting pixels vs selecting what goes over the network

`SetViewport(Area, AEnabled)` uses a rectangle in captured pixels (`Area.X/Y` offsets, `Area.W/H` positive extent). Use `DisplayArea(Layout, Index, Area)` for logical-to-pixel conversion. It does not affect the bytes sent by a server, and changing a viewer viewport is not a privacy control. `SetSource` creates a local mirror of another `TLdView`; source view and its frame must outlive the mirror. To change actual server-side capture use [capture selection](capture.selection.md).

`MapPoint(X,Y,Clamp,out NX,NY)` takes local control coordinates in pixels and returns normalized whole-frame `Word` coordinates; Clamp is for an ongoing drag only, not for new clicks outside an image or masked region. `PresentUpdate` takes the complete frame plus a `BaseSequence` and changed pixel rectangles, not encoded deltas. A missing base can require a full import. All calls are LCL owner-thread only. Release `ILdFrameSink` and mirrors before the original view. See [rendering](../guides/rendering.md) and [application integration](../guides/integration.md).

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.renderer.lcl.pas) · interface ends before line 95.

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
  /// All calls must run on LCL main thread. The form owns TLdView. Release
  // every sink referring to it before destroying it.
  TLdView = class(TCustomControl)
  // Private implementation members omitted.
  protected
    /// Render the current image and cursor into the LCL control.
    procedure Paint; override;
    /// Observe component notifications, including changes to linked views.
    procedure Notification(AComponent: TComponent; Operation: TOperation); override;
  public
    /// Create the LCL view and initialize its presentation resources.
    constructor Create(AOwner: TComponent); override;
    /// Release bitmap, cursor and linked-view resources.
    destructor Destroy; override;
    /// Present a complete frame on the LCL owner thread.
    function Present(const F: TLdFrame): TLdStatus;
    /// Present a frame using region updates when the existing base matches.
    function PresentUpdate(const F: TLdFrame; BaseSequence: QWord;
      const Areas: TLdRects): TLdStatus;
    /// Update the displayed remote cursor without replacing the frame.
    function PresentCursor(const ACursor: TLdCursor): TLdStatus;
    /// Discard the current image and cursor and invalidate the view.
    procedure Clear;
    /// Secondary views share the source's immutable frame and persistent
    // bitmap/DIB. They never decode, allocate a full bitmap, or own a sink.
    procedure SetSource(Source: TLdView);
    /// Select a pixel viewport of the current source image.
    procedure SetViewport(const Area: TLdRect; AEnabled: Boolean);
    /// Fuse selected captured-pixel rectangles; unselected pixels remain black.
    procedure SetViewports(const Areas: TLdRects);
    /// Return the current frame sequence visible to this view.
    function FrameSequence: QWord;
    /// Return the dimensions of the view's source frame.
    function FrameDimensions(out W, H: Integer): Boolean;
    /// Map a control-local point into normalized source-frame coordinates.
    function MapPoint(X, Y: Integer; Clamp: Boolean; out NX, NY: Word): Boolean;
  published
    /// Inherited LCL mouse-motion event.
    property OnMouseMove;
    /// Inherited LCL mouse-button press event.
    property OnMouseDown;
    /// Inherited LCL mouse-button release event.
    property OnMouseUp;
    /// Inherited LCL mouse-wheel event.
    property OnMouseWheel;
    /// Inherited LCL focus-exit event.
    property OnExit;
  end;

/// Create a frame sink borrowing the supplied TLdView; release it before destroying the view.
function CreateLclRenderer(View: TLdView): ILdFrameSink;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdView.SetSource` | 166 | — | ELazDesk: A mirror requires a root presentation view |
| `TLdView.PresentUpdate` | 499 | lsFailed, lsInvalid, lsOk, lsUnsupported | — |
| `TLdView.PresentCursor` | 581 | lsInvalid, lsOk, lsUnsupported | — |
| `TLdLclRenderer.Create` | 632 | — | ELazDesk: Missing LCL view |

<!-- END GENERATED API -->

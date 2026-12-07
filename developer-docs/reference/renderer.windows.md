# Windows persistent DIB

`lazdesk.renderer.windows`

Windows-only `TLdWindowsSurface`, no LCL dependency inside the unit. It owns a top-down BGRX DIB, compatible DC and selected bitmap. `Create`/`Free` on same thread. `Update(Frame,Full,Areas)` returns Boolean; validates frame, resizes DIB when needed, full copy or dirty row spans (converts pixel order/stride as needed). `Paint(DC,X,Y,W,H)` draws to target HDC, `PaintArea(DC,X,Y,W,H,Area)` draws a selected source rectangle; Boolean for success. `Reset` releases GDI resources, invalidates geometry.

```pascal
Surface := TLdWindowsSurface.Create;
try
  if Surface.Update(Frame, True, nil) then
    Surface.Paint(DC, 0, 0, ClientW, ClientH);
finally
  Surface.Free;
end;
```

**Compatibility:** conditional `WINDOWS`; use `TLdView` for portable GUI. HDC is caller-owned. No cursor injection or compositing here. Source frame immutable, validate before use. Local GDI failures can trigger renderer fallback; real device tests required.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.renderer.windows.pas) · interface ends before line 45.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
{$IFDEF WINDOWS}
uses
  Windows,
  lazdesk.core;

type
  /// Owner-thread persistent top-down BGRX DIB. Only changed rows are copied.
  // No LCL, codec or transport dependency.
  TLdWindowsSurface = class
  // Private implementation members omitted.
  public
    /// Initialize the Windows bitmap surface object.
    constructor Create;
    /// Release Windows bitmap and device-context resources.
    destructor Destroy; override;
    /// Release the currently allocated drawing surface.
    procedure Reset;
    /// Update the bitmap from a frame and its damage information.
    function Update(const Frame: TLdFrame; Full: Boolean;
      const Areas: TLdRects): Boolean;
    /// Paint the surface to the destination device context.
    function Paint(DC: HDC; X, Y, W, H: Integer): Boolean;
    /// Paint the specified source rectangle into the destination rectangle.
    function PaintArea(DC: HDC; X, Y, W, H: Integer;
      const Area: TLdRect): Boolean;
  end;
{$ENDIF}
```

<!-- END GENERATED API -->

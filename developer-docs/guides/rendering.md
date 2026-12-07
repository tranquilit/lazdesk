# Rendering, layout and input mapping

Use `TLdView` (Core + LazDeskLCL) to render an immutable complete frame. It has no network connection by itself. `CreateLclRenderer(View)` adapts it to `ILdFrameSink`, `ILdFrameUpdateSink` and `ILdCursorSink`. Do not call it from an encoder/decoder worker; use `TLdRemoteClient.EnableDeferredPresentation` and a main-thread timer.

```pascal
View := TLdView.Create(Self);
View.Parent := Self;
View.Align := alClient;
Sink := CreateLclRenderer(View);
```

Use a single source view, with secondary views sharing its persistent bitmap/DIB and frame. No duplicate decoder or full bitmap is required.

```pascal
if Client.DisplayLayout(Layout) and DisplayArea(Layout, 0, Area) then
begin
  Second.SetSource(View);
  Second.SetViewport(Area, True);
end;
```

`DisplayArea` converts signed logical desktop bounds into transmitted pixels. For a combined selection call `SetViewports(Areas)` with authorized rectangles; unselected pixels remain black. `SetViewport(Area, False)` clears viewport mode. A source view must outlive active mirrors and sinks. `FrameSequence` and `FrameDimensions` expose the displayed state. `Clear` resets it.

```pascal
if View.MapPoint(X, Y, False, NX, NY) then
begin
  E := Default(TLdInputEvent);
  E.Kind := ikMove;
  E.X := NX;
  E.Y := NY;
  S := Client.SendInput(E);
end;
```

`NX/NY` normalize to the whole captured surface, not the current viewport. Clamp only for a controlled drag; do not send clicks in letterbox gaps or masked areas. Release input on focus loss, detach/reattach or close. When the epoch changes wait for a coherent new layout and frame. See `examples/multiview.lpi` and the reference client for detach/fusion/fullscreen and mouse capture behavior.

> **Limit:** local selection is not server-side bandwidth selection. Monitor addition/removal can stop native sharing; geometry changes on the same authorized displays may resynchronize. Automatic allocation to local screens and multi-source portal capture are not implemented.

## Shared-capture development update

A local preview may use a separate selection or viewport of a shared capture; only applying the selected share changes the remote surface. See [shared capture](shared-capture.md).


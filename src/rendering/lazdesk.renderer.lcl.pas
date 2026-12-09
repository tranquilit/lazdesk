unit lazdesk.renderer.lcl;

{$mode objfpc}
{$H+}
{$B-}
{$pointermath on}

interface

uses
  Classes,
  Controls,
  Graphics,
  Types,
  lazdesk.core,
  lazdesk.render,
  lazdesk.cursor,
  lazdesk.presentation
  {$IFDEF WINDOWS},
  lazdesk.renderer.windows
  {$ENDIF};

type
  /// All calls must run on LCL main thread. The form owns TLdView. Release
  // the view and its sinks on the LCL owner thread.
  TLdView = class(TCustomControl)
  private
    FBitmap, FOverlay, FPatchBitmap: TBitmap;
    {$IFDEF WINDOWS}
    FWinSurface: TLdWindowsSurface;
    FUseDib: Boolean;
    {$ENDIF}
    FFrame: TLdFrame;
    FSource: TLdView;
    FMirrors: TFPList;
    FViewport: TLdRect;
    FVisibleAreas: TLdRects;
    FViewportEnabled: Boolean;
    FRemoteCursor: TLdCursor;
    function SourceView: TLdView;
    procedure InvalidateViews;
    procedure InvalidateViewsArea(const Area: TLdRect);
    function ImageBounds: TRect;
    function MapArea(const Area: TLdRect): TRect;
    procedure InvalidateArea(const Area: TLdRect);
  protected
    /// Resolve the current viewport, in source pixels; descendants may select it dynamically.
    function EffectiveArea(out Area: TLdRect): Boolean; virtual;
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
    procedure SetSource(Source: TLdView); virtual;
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

/// Create a sink that automatically detaches when its LCL view is destroyed.
function CreateLclRenderer(View: TLdView): ILdFrameSink;

implementation

uses
  SysUtils,
  Math,
  IntfGraphics,
  FPImage,
  GraphType,
  LCLIntf,
  lazdesk.processing;

type
  TLdViewLink = class(TComponent)
  public
    View: TLdView;
  protected
    procedure Notification(AComponent: TComponent; Operation: TOperation); override;
  end;

  TLdLclRenderer = class(TInterfacedObject, ILdFrameSink, ILdCursorSink, ILdFrameUpdateSink, ILdFrameClearSink)
  private
    fLink: TLdViewLink;
  public
    constructor Create(View: TLdView);
    destructor Destroy; override;
    procedure ClearFrame;
    function Consume(const Frame: TLdFrame): TLdStatus;
    function ConsumeUpdate(const Frame: TLdFrame; BaseSequence: QWord;
      const Areas: TLdRects): TLdStatus;
    function ConsumeCursor(const Cursor: TLdCursor): TLdStatus;
  end;

constructor TLdView.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FMirrors := TFPList.Create;
  FBitmap := TBitmap.Create;
  FOverlay := TBitmap.Create;
  FPatchBitmap := TBitmap.Create;
  {$IFDEF WINDOWS}
  FWinSurface := TLdWindowsSurface.Create;
  FUseDib := True;
  {$ENDIF}
  Color := clBlack;
  DoubleBuffered := True;
  TabStop := True;
end;

destructor TLdView.Destroy;
var
  Mirror: TLdView;
begin
  SetSource(nil);
  if FMirrors <> nil then
    while FMirrors.Count > 0 do
    begin
      Mirror := TLdView(FMirrors[FMirrors.Count - 1]);
      Mirror.SetSource(nil);
    end;
  FreeAndNil(FMirrors);
  {$IFDEF WINDOWS}
  FWinSurface.Free;
  {$ENDIF}
  FPatchBitmap.Free;
  FOverlay.Free;
  FBitmap.Free;
  inherited Destroy;
end;

procedure TLdView.Notification(AComponent: TComponent; Operation: TOperation);
begin
  inherited Notification(AComponent, Operation);
  if (Operation = opRemove) and (AComponent = FSource) then
  begin
    FSource := nil;
    Invalidate;
  end;
end;

procedure TLdView.SetSource(Source: TLdView);
begin
  if Source = FSource then
    Exit;
  if (Source = Self) or ((Source <> nil) and (Source.FSource <> nil)) or
     ((Source <> nil) and (FMirrors.Count <> 0)) then
    raise ELazDesk.Create('A mirror requires a root presentation view');
  if FSource <> nil then
  begin
    FSource.FMirrors.Remove(Self);
    FSource.RemoveFreeNotification(Self);
    FSource := nil;
  end;
  Clear;
  FSource := Source;
  if FSource <> nil then
  begin
    FSource.FMirrors.Add(Self);
    FSource.FreeNotification(Self);
  end;
  Invalidate;
end;

function TLdView.SourceView: TLdView;
begin
  if FSource <> nil then
    Result := FSource
  else
    Result := Self;
end;

procedure TLdView.SetViewport(const Area: TLdRect; AEnabled: Boolean);
begin
  FVisibleAreas := nil;
  FViewport := Area;
  FViewportEnabled := AEnabled;
  Invalidate;
end;

procedure TLdView.SetViewports(const Areas: TLdRects);
var
  I, W, H, MinX, MinY, MaxX, MaxY: Integer;
  UnionArea: TLdRect;
begin
  SetViewport(Default(TLdRect), True);
  if (Length(Areas) = 0) or (Length(Areas) > LDMaxDisplays) or
     not FrameDimensions(W, H) then
    Exit;
  MinX := W;
  MinY := H;
  MaxX := 0;
  MaxY := 0;
  for I := 0 to High(Areas) do
  begin
    if not ValidRect(Areas[I], W, H) then
      Exit;
    MinX := Min(MinX, Areas[I].X);
    MinY := Min(MinY, Areas[I].Y);
    MaxX := Max(MaxX, Areas[I].X + Areas[I].W);
    MaxY := Max(MaxY, Areas[I].Y + Areas[I].H);
  end;
  UnionArea.X := MinX;
  UnionArea.Y := MinY;
  UnionArea.W := MaxX - MinX;
  UnionArea.H := MaxY - MinY;
  FViewport := UnionArea;
  FVisibleAreas := Copy(Areas, 0, Length(Areas));
  Invalidate;
end;

function TLdView.FrameSequence: QWord;
var
  Source: TLdView;
begin
  Source := SourceView;
  Result := Source.FFrame.Info.Sequence;
end;

function TLdView.FrameDimensions(out W, H: Integer): Boolean;
var
  Source: TLdView;
begin
  Source := SourceView;
  W := Source.FFrame.Info.Width;
  H := Source.FFrame.Info.Height;
  Result := ValidFrame(Source.FFrame);
end;

function TLdView.EffectiveArea(out Area: TLdRect): Boolean;
var
  W, H: Integer;
begin
  Area := Default(TLdRect);
  if not FrameDimensions(W, H) then
    Exit(False);
  if FViewportEnabled then
    Area := FViewport
  else
  begin
    Area.W := W;
    Area.H := H;
  end;
  Result := ValidRect(Area, W, H);
end;

procedure TLdView.InvalidateViews;
var
  I: Integer;
begin
  Invalidate;
  if FMirrors <> nil then
    for I := 0 to FMirrors.Count - 1 do
      TLdView(FMirrors[I]).Invalidate;
end;

procedure TLdView.InvalidateViewsArea(const Area: TLdRect);
var
  I: Integer;
begin
  InvalidateArea(Area);
  for I := 0 to FMirrors.Count - 1 do
    TLdView(FMirrors[I]).InvalidateArea(Area);
end;

function TLdView.ImageBounds: TRect;
var
  W, H: Integer;
  Area: TLdRect;
begin
  Result := Rect(0, 0, 0, 0);
  if not EffectiveArea(Area) or (ClientWidth < 1) or (ClientHeight < 1) then
    Exit;
  W := ClientWidth;
  H := Max(1, Int64(W) * Area.H div Area.W);
  if H > ClientHeight then
  begin
    H := ClientHeight;
    W := Max(1, Int64(H) * Area.W div Area.H);
  end;
  Result.Left := (ClientWidth - W) div 2;
  Result.Top := (ClientHeight - H) div 2;
  Result.Right := Result.Left + W;
  Result.Bottom := Result.Top + H;
end;

function LoadFrameBitmapSlow(Bitmap: TBitmap; const F: TLdFrame): TLdStatus;
var
  Img: TLazIntfImage;
  X, Y: Integer;
  C: TFPColor;
  P: PByte;
  T: TLdFrame;
begin
  if ConvertFrame(F, pfRGB24, T) <> lsOk then
    Exit(lsInvalid);
  Bitmap.SetSize(T.Info.Width, T.Info.Height);
  Img := Bitmap.CreateIntfImage;
  try
    C.Alpha := $ffff;
    P := Pointer(T.Pixels);
    for Y := 0 to T.Info.Height - 1 do
      for X := 0 to T.Info.Width - 1 do
      begin
        C.Red := Word(P[0]) * 257;
        C.Green := Word(P[1]) * 257;
        C.Blue := Word(P[2]) * 257;
        Img.Colors[X, Y] := C;
        Inc(P, 3);
      end;
    Bitmap.LoadFromIntfImage(Img);
  finally
    Img.Free;
  end;
  Result := lsOk;
end;

function LoadFrameBitmap(Bitmap: TBitmap; const F: TLdFrame): TLdStatus;
var
  Raw: TRawImage;
  T: TLdFrame;
begin
  Result := ConvertFrame(F, pfBGRX32, T);
  if Result <> lsOk then
    Exit;
  try
    Raw.Init;
    Raw.Description.Init_BPP32_B8G8R8_BIO_TTB(T.Info.Width, T.Info.Height);
    Raw.Data := PByte(Pointer(T.Pixels));
    Raw.DataSize := Length(T.Pixels);
    // LoadFromRawImage copies the supplied memory; do not transfer ownership.
    Bitmap.LoadFromRawImage(Raw, False);
    if (Bitmap.Width <> T.Info.Width) or (Bitmap.Height <> T.Info.Height) then
      Result := LoadFrameBitmapSlow(Bitmap, F)
    else
      Result := lsOk;
  except
    // Compatibility fallback for widgetsets that cannot import this format.
    Result := LoadFrameBitmapSlow(Bitmap, F);
  end;
end;

function TLdView.MapArea(const Area: TLdRect): TRect;
var
  R: TRect;
  W, H: Integer;
  ViewArea, Clipped: TLdRect;
begin
  Result := Rect(0, 0, 0, 0);
  if not EffectiveArea(ViewArea) or not IntersectArea(Area, ViewArea, Clipped) then
    Exit;
  R := ImageBounds;
  W := R.Right - R.Left;
  H := R.Bottom - R.Top;
  Dec(Clipped.X, ViewArea.X);
  Dec(Clipped.Y, ViewArea.Y);
  Result.Left := R.Left + Int64(Clipped.X) * W div ViewArea.W;
  Result.Top := R.Top + Int64(Clipped.Y) * H div ViewArea.H;
  Result.Right := R.Left + (Int64(Clipped.X + Clipped.W) * W +
    ViewArea.W - 1) div ViewArea.W;
  Result.Bottom := R.Top + (Int64(Clipped.Y + Clipped.H) * H +
    ViewArea.H - 1) div ViewArea.H;
end;

procedure TLdView.InvalidateArea(const Area: TLdRect);
var
  R: TRect;
begin
  R := MapArea(Area);
  if (R.Right <= R.Left) or (R.Bottom <= R.Top) then
    Exit;
  // Include a margin for rounding/interpolation at scaled tile boundaries.
  R.Left := Max(0, R.Left - 2);
  R.Top := Max(0, R.Top - 2);
  R.Right := Min(ClientWidth, R.Right + 2);
  R.Bottom := Min(ClientHeight, R.Bottom + 2);
  if HandleAllocated then
    LCLIntf.InvalidateRect(Handle, @R, False)
  else
    Invalidate;
end;

procedure TLdView.Paint;
var
  R, OverlayRect, SourceRect: TRect;
  A, ViewArea, PaintArea, Clipped: TLdRect;
  Patch: TLdFrame;
  W, H, I, Count: Integer;
  Source: TLdView;
  HaveCursor: Boolean;
begin
  Canvas.Brush.Color := Color;
  Canvas.FillRect(ClientRect);
  if not EffectiveArea(ViewArea) then
    Exit;
  Source := SourceView;
  Count := Max(1, Length(FVisibleAreas));
  HaveCursor := (CursorArea(Source.FFrame, Source.FRemoteCursor, A) = lsOk) and
    IntersectArea(A, ViewArea, Clipped) and
    (CursorPatch(Source.FFrame, Source.FRemoteCursor, A, Patch) = lsOk) and
    (LoadFrameBitmap(FOverlay, Patch) = lsOk);
  for I := 0 to Count - 1 do
  begin
    if Length(FVisibleAreas) = 0 then
      PaintArea := ViewArea
    else
      PaintArea := FVisibleAreas[I];
    if not ValidRect(PaintArea, Source.FFrame.Info.Width, Source.FFrame.Info.Height) then
      Continue;
    R := MapArea(PaintArea);
    W := R.Right - R.Left;
    H := R.Bottom - R.Top;
    if (W <= 0) or (H <= 0) then
      Continue;
    SourceRect := Rect(PaintArea.X, PaintArea.Y,
      PaintArea.X + PaintArea.W, PaintArea.Y + PaintArea.H);
    {$IFDEF WINDOWS}
    if Source.FUseDib then
    begin
      if not Source.FWinSurface.PaintArea(Canvas.Handle, R.Left, R.Top, W, H, PaintArea) then
        if LoadFrameBitmap(Source.FBitmap, Source.FFrame) = lsOk then
        begin
          Source.FUseDib := False;
          Source.FWinSurface.Reset;
          Canvas.CopyRect(R, Source.FBitmap.Canvas, SourceRect);
        end;
    end
    else
    {$ENDIF}
    begin
      if (PaintArea.X = 0) and (PaintArea.Y = 0) and
         (PaintArea.W = Source.FFrame.Info.Width) and
         (PaintArea.H = Source.FFrame.Info.Height) then
        Canvas.StretchDraw(R, Source.FBitmap)
      else
        Canvas.CopyRect(R, Source.FBitmap.Canvas, SourceRect);
    end;
    // A cursor shape crossing a monitor boundary can be visible in both views.
    if HaveCursor and IntersectArea(A, PaintArea, Clipped) then
    begin
      OverlayRect := MapArea(Clipped);
      SourceRect := Rect(Clipped.X - A.X, Clipped.Y - A.Y,
        Clipped.X - A.X + Clipped.W, Clipped.Y - A.Y + Clipped.H);
      if (OverlayRect.Right > OverlayRect.Left) and (OverlayRect.Bottom > OverlayRect.Top) then
        Canvas.CopyRect(OverlayRect, FOverlay.Canvas, SourceRect);
    end;
  end;
end;

procedure TLdView.Clear;
begin
  if FSource <> nil then
  begin
    Invalidate;
    Exit;
  end;
  FFrame := Default(TLdFrame);
  FRemoteCursor := Default(TLdCursor);
  {$IFDEF WINDOWS}
  FWinSurface.Reset;
  {$ENDIF}
  FBitmap.SetSize(0, 0);
  FPatchBitmap.SetSize(0, 0);
  FOverlay.SetSize(0, 0);
  InvalidateViews;
end;

function TLdView.Present(const F: TLdFrame): TLdStatus;
begin
  Result := PresentUpdate(F, 0, nil);
end;

function TLdView.PresentUpdate(const F: TLdFrame; BaseSequence: QWord;
  const Areas: TLdRects): TLdStatus;
var
  Full: Boolean;
  I: Integer;
  Patch: TLdFrame;
  R: TLdRect;
  Dest: TRect;
  {$IFDEF WINDOWS}
  NativeUpdated: Boolean;
  {$ENDIF}
begin
  if FSource <> nil then
    Exit(lsUnsupported);
  if not ValidFrame(F) or (Length(Areas) > LDMaxPatches) then
    Exit(lsInvalid);
  Full := (BaseSequence = 0) or not ValidFrame(FFrame) or
    (FFrame.Info.Sequence <> BaseSequence) or
    (FFrame.Info.Width <> F.Info.Width) or
    (FFrame.Info.Height <> F.Info.Height) or
    (FFrame.Info.Format <> F.Info.Format) or (Length(Areas) = 0);
  if not Full then
    for I := 0 to High(Areas) do
      if not ValidRect(Areas[I], F.Info.Width, F.Info.Height) then
        Exit(lsInvalid);
  Result := lsFailed;
  try
    {$IFDEF WINDOWS}
    NativeUpdated := False;
    if FUseDib then
    begin
      NativeUpdated := FWinSurface.Update(F, Full, Areas);
      if not NativeUpdated then
      begin
        FUseDib := False;
        FWinSurface.Reset;
        Full := True;
      end;
    end;
    if not NativeUpdated then
    {$ENDIF}
    begin
      if Full then
        Result := LoadFrameBitmap(FBitmap, F)
      else
      begin
        Result := lsOk;
        for I := 0 to High(Areas) do
        begin
          R := Areas[I];
          Result := CropFrame(F, R, Patch);
          if Result = lsOk then
            Result := LoadFrameBitmap(FPatchBitmap, Patch);
          if Result <> lsOk then
            Break;
          Dest := Rect(R.X, R.Y, R.X + R.W, R.Y + R.H);
          FBitmap.Canvas.CopyRect(Dest, FPatchBitmap.Canvas,
            Rect(0, 0, R.W, R.H));
        end;
      end;
    end
    {$IFDEF WINDOWS}
    else
      Result := lsOk
    {$ENDIF};
  except
    Result := lsFailed;
  end;
  if Result <> lsOk then
  begin
    // Do not leave a partially updated bitmap marked as a valid base.
    Clear;
    Exit;
  end;
  FFrame := F;
  if Full then
    InvalidateViews
  else
    for I := 0 to High(Areas) do
      InvalidateViewsArea(Areas[I]);
end;

function TLdView.PresentCursor(const ACursor: TLdCursor): TLdStatus;
var
  A: TLdRect;
begin
  if FSource <> nil then
    Exit(lsUnsupported);
  if not ValidCursor(ACursor) then
    Exit(lsInvalid);
  if CursorArea(FFrame, FRemoteCursor, A) = lsOk then
    InvalidateViewsArea(A);
  FRemoteCursor := ACursor;
  if CursorArea(FFrame, FRemoteCursor, A) = lsOk then
    InvalidateViewsArea(A);
  Result := lsOk;
end;

function TLdView.MapPoint(X, Y: Integer; Clamp: Boolean; out NX, NY: Word): Boolean;
var
  R: TRect;
  W, H, FrameW, FrameH, I, PX, PY: Integer;
  Area, Rgn: TLdRect;
begin
  NX := 0;
  NY := 0;
  if not EffectiveArea(Area) or not FrameDimensions(FrameW, FrameH) then
    Exit(False);
  R := ImageBounds;
  W := R.Right - R.Left;
  H := R.Bottom - R.Top;
  if (W < 1) or (H < 1) then
    Exit(False);
  if not Clamp and ((X < R.Left) or (X >= R.Right) or (Y < R.Top) or (Y >= R.Bottom)) then
    Exit(False);
  X := Max(0, Min(W - 1, X - R.Left));
  Y := Max(0, Min(H - 1, Y - R.Top));
  Result := MapViewportPoint(Area, FrameW, FrameH, X, Y, W, H, NX, NY);
  if not Result or (Length(FVisibleAreas) = 0) then
    Exit;
  // Match the source pixel used by the native normalized-coordinate mapping.
  PX := Int64(NX) * (FrameW - 1) div 65535;
  PY := Int64(NY) * (FrameH - 1) div 65535;
  for I := 0 to High(FVisibleAreas) do
  begin
    Rgn := FVisibleAreas[I];
    if (PX >= Rgn.X) and (PX < Rgn.X + Rgn.W) and
       (PY >= Rgn.Y) and (PY < Rgn.Y + Rgn.H) then
      Exit(True);
  end;
  Result := False;  // masked monitor / hole in the selected fusion
end;

constructor TLdLclRenderer.Create(View: TLdView);
begin
  inherited Create;
  if View = nil then
    raise ELazDesk.Create('Missing LCL view');
  fLink := TLdViewLink.Create(nil);
  fLink.View := View;
  View.FreeNotification(fLink);
end;

procedure TLdViewLink.Notification(AComponent: TComponent; Operation: TOperation);
begin
  inherited Notification(AComponent, Operation);
  if (Operation = opRemove) and (AComponent = View) then
    View := nil;
end;

destructor TLdLclRenderer.Destroy;
begin
  fLink.Free;
  inherited Destroy;
end;

procedure TLdLclRenderer.ClearFrame;
begin
  if fLink.View <> nil then
    fLink.View.Clear;
end;

function TLdLclRenderer.Consume(const Frame: TLdFrame): TLdStatus;
begin
  if fLink.View = nil then
    Exit(lsClosed);
  Result := fLink.View.Present(Frame);
end;

function TLdLclRenderer.ConsumeUpdate(const Frame: TLdFrame; BaseSequence: QWord;
  const Areas: TLdRects): TLdStatus;
begin
  if fLink.View = nil then
    Exit(lsClosed);
  Result := fLink.View.PresentUpdate(Frame, BaseSequence, Areas);
end;

function TLdLclRenderer.ConsumeCursor(const Cursor: TLdCursor): TLdStatus;
begin
  if fLink.View = nil then
    Exit(lsClosed);
  Result := fLink.View.PresentCursor(Cursor);
end;

function CreateLclRenderer(View: TLdView): ILdFrameSink;
begin
  Result := TLdLclRenderer.Create(View);
end;

end.

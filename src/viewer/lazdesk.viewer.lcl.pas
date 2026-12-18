unit lazdesk.viewer.lcl;

{$mode objfpc}{$H+}{$B-}

interface

uses
  Classes, Controls, Forms, Types, LCLType,
  lazdesk.core, lazdesk.input, lazdesk.transport, lazdesk.viewer,
  lazdesk.renderer.lcl;

type
  /// Drop-in LCL remote screen; owns the portable viewer and maps input.
  // Use on the LCL thread. No injection before local remote consent.
  TLdRemoteView = class(TLdView)
  private
    fViewer: TLdViewer;
    fRoot: TLdRemoteView;
    fMirror, fShowingDisplay: Boolean;
    fDisplayID, fMaskGeneration: QWord;
    fDisplayIDs: array of QWord;
    fUseMask, fMaskReady, fF11, fF11Down: Boolean;
    fPreviousState: TWindowState;
    fButtons: set of 1..3;
    fKeyboard: TLdKeyboardState;
    fLastMove: QWord;
    function GetViewer: TLdViewer;
    function InputReady: Boolean;
    procedure InitEvents;
    procedure ReleaseHeld(Force: Boolean = False);
    function SendKeyEvents(const Events: TLdInputEvents): Boolean;
    function FlushKeyboard: Boolean;
    procedure PointerEvent(ButtonCode: Cardinal; Down, Clamp: Boolean; X,Y: Integer);
    procedure MoveEvent(Sender: TObject; Shift: TShiftState; X,Y: Integer);
    procedure DownEvent(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X,Y: Integer);
    procedure UpEvent(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X,Y: Integer);
    procedure WheelEvent(Sender: TObject; Shift: TShiftState; WheelDelta: Integer;
      MousePos: TPoint; var Handled: Boolean);
    procedure KeyPressEvent(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure KeyReleaseEvent(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure TextEvent(Sender: TObject; var UTF8Key: TUTF8Char);
    procedure ExitEvent(Sender: TObject);
  protected
    /// Resolve the display against the current epoch, never against a stale rectangle.
    function EffectiveArea(out Area: TLdRect): Boolean; override;
    /// Invalidate a borrowed viewer when its owner is destroyed.
    procedure Notification(AComponent: TComponent; Operation: TOperation); override;
  public
    /// Construct a view with an attached, disconnected viewer.
    constructor Create(AOwner: TComponent); override;
    /// Create an interactive mirror sharing a root view's decoded surface and viewer.
    // The root owns the session; call Connect/Step once on the root only.
    constructor CreateMirror(AOwner: TComponent; ARoot: TLdRemoteView);
    /// Disconnect an owned session, or detach a mirror without closing the channel.
    destructor Destroy; override;
    /// Link a mirror to a root or detach it; use CreateMirror for normal construction.
    procedure SetSource(Source: TLdView); override;
    /// Show the specified shared display by ID. Missing IDs display black, never another screen.
    procedure ShowDisplay(ID: QWord);
    /// Merge the listed displays locally. Unlisted regions are black and reject input.
    procedure ShowDisplays(const IDs: array of QWord);
    /// Reserve F11 for the parent form when enabled. Off by default.
    property F11Fullscreen: Boolean read fF11 write fF11;
    /// Show the entire authorized transmitted surface.
    procedure ShowDesktop;
    /// Clear this view's held inputs, e.g. in the host form's OnDeactivate.
    // The consented control grant remains active.
    procedure ReleaseInput;
    /// Portable facade; borrowed from the root for a mirror, nil after root destruction.
    property Viewer: TLdViewer read GetViewer;
    /// True for a view pinned to an individual display ID.
    property ShowingDisplay: Boolean read fShowingDisplay;
    /// Selected display ID, meaningful only when ShowingDisplay is true.
    property DisplayID: QWord read fDisplayID;
  end;

  /// A detachable interactive window for one display of an existing viewer.
  // Closing this form does not close the remote session. OnClose uses caFree.
  TLdRemoteForm = class(TForm)
  private
    fView: TLdRemoteView;
    procedure CloseWindow(Sender: TObject; var CloseAction: TCloseAction);
    procedure DeactivateWindow(Sender: TObject);
  public
    /// Create a window without an LFM, borrowing the root's session and pixels.
    constructor CreateDisplay(AOwner: TComponent; ARoot: TLdRemoteView; ADisplayID: QWord);
    /// Destroy the view without closing the root connection.
    destructor Destroy; override;
    /// Interactive mirror owned by this form.
    property RemoteView: TLdRemoteView read fView;
  end;

implementation

uses
  SysUtils, Math, LCLIntf;

constructor TLdRemoteView.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  fViewer := TLdViewer.Create(CreateLclRenderer(Self));
  InitEvents;
end;

constructor TLdRemoteView.CreateMirror(AOwner: TComponent; ARoot: TLdRemoteView);
begin
  inherited Create(AOwner);
  fMirror := True;
  if ARoot = nil then
    raise ELazDesk.Create('Missing root view');
  SetSource(ARoot);
  InitEvents;
end;

procedure TLdRemoteView.InitEvents;
begin
  fKeyboard := TLdKeyboardState.Create;
  OnMouseMove := @MoveEvent;
  OnMouseDown := @DownEvent;
  OnMouseUp := @UpEvent;
  OnMouseWheel := @WheelEvent;
  OnKeyDown := @KeyPressEvent;
  OnKeyUp := @KeyReleaseEvent;
  OnUTF8KeyPress := @TextEvent;
  OnExit := @ExitEvent;
end;

destructor TLdRemoteView.Destroy;
begin
  ReleaseHeld;
  FreeAndNil(fViewer);
  SetSource(nil);
  FreeAndNil(fKeyboard);
  inherited Destroy;
end;

function TLdRemoteView.GetViewer: TLdViewer;
begin
  if fMirror then
  begin
    Result := nil;
    if fRoot <> nil then
      Result := fRoot.fViewer;
  end
  else
    Result := fViewer;
end;

procedure TLdRemoteView.SetSource(Source: TLdView);
begin
  if Source <> nil then
    if not fMirror or not (Source is TLdRemoteView) or
       TLdRemoteView(Source).fMirror or (TLdRemoteView(Source).fViewer = nil) then
      raise ELazDesk.Create('An interactive mirror requires a live root remote view');
  if Source <> fRoot then
    ReleaseHeld;
  fMaskReady := False;
  inherited SetSource(Source);
  fRoot := TLdRemoteView(Source);
end;

procedure TLdRemoteView.Notification(AComponent: TComponent; Operation: TOperation);
begin
  if (Operation = opRemove) and (AComponent = fRoot) then
  begin
    fRoot := nil;
    fButtons := [];
    if fKeyboard <> nil then
      fKeyboard.Reset;
  end;
  inherited Notification(AComponent, Operation);
end;

function TLdRemoteView.EffectiveArea(out Area: TLdRect): Boolean;
var
  V: TLdViewer;
  W, H, I, N: Integer;
  Areas: TLdRects;
begin
  Area := Default(TLdRect);
  V := Viewer;
  if V = nil then
    Exit(False);
  if fUseMask and (not fMaskReady or (fMaskGeneration <> V.LayoutGeneration)) then
  begin
    if not FrameDimensions(W,H) then Exit(False);
    SetLength(Areas, Length(fDisplayIDs));
    N := 0;
    for I := 0 to High(fDisplayIDs) do
      if V.DisplayBounds(fDisplayIDs[I], Areas[N]) then Inc(N);
    SetLength(Areas,N);
    fMaskGeneration := V.LayoutGeneration;
    fMaskReady := True;
    SetViewports(Areas);
  end;
  if not fShowingDisplay then
    Exit(inherited EffectiveArea(Area));
  Result := FrameDimensions(W, H) and V.DisplayBounds(fDisplayID, Area) and
    ValidRect(Area, W, H);
end;

procedure TLdRemoteView.ShowDisplay(ID: QWord);
begin
  if fShowingDisplay and (fDisplayID = ID) then
    Exit;
  ReleaseHeld;
  fUseMask := False;
  fShowingDisplay := True;
  fDisplayID := ID;
  SetViewport(Default(TLdRect), False);
end;

procedure TLdRemoteView.ShowDisplays(const IDs: array of QWord);
var
  I: Integer;
begin
  if Length(IDs) > LDMaxDisplays then raise ELazDesk.Create('Too many displays');
  ReleaseHeld;
  fUseMask := True;
  fMaskReady := False;
  fShowingDisplay := False;
  SetLength(fDisplayIDs,Length(IDs));
  for I := 0 to High(IDs) do fDisplayIDs[I] := IDs[I];
  SetViewport(Default(TLdRect), True);
end;

procedure TLdRemoteView.ShowDesktop;
begin
  ReleaseHeld;
  fUseMask := False;
  fShowingDisplay := False;
  SetViewport(Default(TLdRect), False);
end;

procedure TLdRemoteView.ReleaseInput;
begin
  ReleaseHeld;
end;

function TLdRemoteView.InputReady: Boolean;
var
  Area: TLdRect;
  V: TLdViewer;
begin
  V := Viewer;
  Result := Focused and (V <> nil) and V.ControlEnabled and EffectiveArea(Area);
end;

procedure TLdRemoteView.ReleaseHeld(Force: Boolean);
var
  V: TLdViewer;
  Held: Boolean;
begin
  Held := (fButtons <> []) or ((fKeyboard <> nil) and fKeyboard.HasHeld);
  fButtons := [];
  if fKeyboard <> nil then
    fKeyboard.Reset;
  V := Viewer;
  if (Force or Held) and (V <> nil) and V.ControlEnabled then
    V.ResetInput;
end;

function TLdRemoteView.SendKeyEvents(const Events: TLdInputEvents): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to High(Events) do
    if Viewer.SendInput(Events[I]) <> lsOk then
    begin
      ReleaseHeld(True);
      Exit;
    end;
  Result := True;
end;

function TLdRemoteView.FlushKeyboard: Boolean;
var
  Events: TLdInputEvents;
begin
  fKeyboard.FlushPending(Events);
  Result := SendKeyEvents(Events);
end;

procedure TLdRemoteView.PointerEvent(ButtonCode: Cardinal; Down, Clamp: Boolean; X,Y: Integer);
var
  E: TLdInputEvent;
begin
  E := Default(TLdInputEvent);
  if not InputReady or not MapPoint(X, Y, Clamp, E.X, E.Y) then
  begin
    if ButtonCode <> 0 then
      ReleaseHeld(True);
    Exit;
  end;
  if (ButtonCode <> 0) and not FlushKeyboard then
    Exit;
  E.Kind := ikMove;
  if ButtonCode <> 0 then
    E.Kind := ikButton;
  E.Code := ButtonCode;
  E.Down := Down;
  if Viewer.SendInput(E) <> lsOk then
    if ButtonCode <> 0 then
      ReleaseHeld(True);
end;

procedure TLdRemoteView.MoveEvent(Sender: TObject; Shift: TShiftState; X,Y: Integer);
begin
  if GetTickCount64 - fLastMove < 25 then
    Exit;
  fLastMove := GetTickCount64;
  PointerEvent(0,False,fButtons <> [],X,Y);
end;

function ButtonNumber(Button: TMouseButton): Integer;
begin
  case Button of
    mbLeft: Result := 1;
    mbRight: Result := 2;
    mbMiddle: Result := 3;
  else
    Result := 0;
  end;
end;

procedure TLdRemoteView.DownEvent(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X,Y: Integer);
var
  B: Integer;
  NX,NY: Word;
begin
  if not CanFocus then
    Exit;
  SetFocus;
  B := ButtonNumber(Button);
  if InputReady and (B <> 0) and MapPoint(X,Y,False,NX,NY) then
  begin
    Include(fButtons,B);
    PointerEvent(B,True,False,X,Y);
  end;
end;

procedure TLdRemoteView.UpEvent(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X,Y: Integer);
var
  B: Integer;
begin
  B := ButtonNumber(Button);
  if (B <> 0) and (B in fButtons) then
  begin
    Exclude(fButtons,B);
    PointerEvent(B,False,True,X,Y);
  end;
end;

procedure TLdRemoteView.WheelEvent(Sender: TObject; Shift: TShiftState; WheelDelta: Integer;
  MousePos: TPoint; var Handled: Boolean);
var
  E: TLdInputEvent;
  P: TPoint;
begin
  Handled := False;
  if not InputReady or (WheelDelta = 0) then
    Exit;
  P := ScreenToClient(Mouse.CursorPos);
  E := Default(TLdInputEvent);
  if not MapPoint(P.X, P.Y, False, E.X, E.Y) then
    Exit;
  Handled := True;
  if not FlushKeyboard then
    Exit;
  E.Kind := ikMove;
  if Viewer.SendInput(E) <> lsOk then
    Exit;
  E := Default(TLdInputEvent);
  E.Kind := ikWheel;
  E.Wheel := Max(-20,Min(20,WheelDelta div 120));
  if E.Wheel = 0 then
    if WheelDelta > 0 then E.Wheel := 1 else E.Wheel := -1;
  if ssShift in Shift then
    E.Code := 1;
  if Viewer.SendInput(E) <> lsOk then
    ReleaseHeld(True);
end;

procedure TLdRemoteView.KeyPressEvent(Sender: TObject; var Key: Word; Shift: TShiftState);
var
  Events: TLdInputEvents;
  Consume, RightAlt: Boolean;
  Host: TCustomForm;
begin
  if (Key = VK_F11) and fF11 then
  begin
    Key := 0;
    if fF11Down then Exit;
    fF11Down := True;
    Host := GetParentForm(Self);
    if Host = nil then Exit;
    if Host.WindowState = wsFullScreen then Host.WindowState := fPreviousState
    else
    begin
      fPreviousState := Host.WindowState;
      Host.WindowState := wsFullScreen;
    end;
    Exit;
  end;
  if not InputReady then
  begin
    ReleaseHeld;
    Exit;
  end;
  // LCL can report right Alt as generic VK_MENU, notably on Windows.
  // Do not infer AltGr from Ctrl+Alt alone: it may be a genuine shortcut.
  RightAlt := (Key = VK_RMENU) or (LCLIntf.GetKeyState(VK_RMENU) < 0);
  Consume := fKeyboard.KeyDown(Key, Shift, RightAlt, Events);
  if not SendKeyEvents(Events) or Consume then
    Key := 0;
end;

procedure TLdRemoteView.KeyReleaseEvent(Sender: TObject; var Key: Word; Shift: TShiftState);
var
  Events: TLdInputEvents;
  Consume: Boolean;
begin
  if (Key = VK_F11) and (fF11 or fF11Down) then
  begin
    fF11Down := False;
    Key := 0;
    Exit;
  end;
  if not InputReady then
  begin
    ReleaseHeld;
    Exit;
  end;
  Consume := fKeyboard.KeyUp(Key, Shift, Events);
  if not SendKeyEvents(Events) or Consume then
    Key := 0;
end;

procedure TLdRemoteView.TextEvent(Sender: TObject; var UTF8Key: TUTF8Char);
var
  TextData: RawByteString;
begin
  if not InputReady then
  begin
    ReleaseHeld;
    Exit;
  end;
  // Copy the actual UTF-8 bytes, without a locale/codepage conversion.
  SetLength(TextData, Length(UTF8Key));
  if TextData <> '' then
    Move(UTF8Key[1], TextData[1], Length(TextData));
  if fKeyboard.TextCommit(TextData) and (Viewer.SendText(TextData) <> lsOk) then
    ReleaseHeld(True);
  UTF8Key := '';
end;

procedure TLdRemoteView.ExitEvent(Sender: TObject);
begin
  fF11Down := False;
  ReleaseHeld;
end;

constructor TLdRemoteForm.CreateDisplay(AOwner: TComponent; ARoot: TLdRemoteView; ADisplayID: QWord);
var
  L: TLdDisplayLayout;
  I: Integer;
begin
  inherited CreateNew(AOwner, 1);
  Caption := 'Remote display ' + UIntToStr(ADisplayID);
  Width := 900;
  Height := 600;
  Position := poScreenCenter;
  OnClose := @CloseWindow;
  OnDeactivate := @DeactivateWindow;
  fView := TLdRemoteView.CreateMirror(Self, ARoot);
  fView.Parent := Self;
  fView.Align := alClient;
  fView.ShowDisplay(ADisplayID);
  L := fView.Viewer.Layout;
  for I := 0 to High(L.Items) do
    if L.Items[I].Id = ADisplayID then
    begin
      Caption := L.Items[I].Name;
      Break;
    end;
end;

destructor TLdRemoteForm.Destroy;
begin
  OnDeactivate := nil;
  OnClose := nil;
  FreeAndNil(fView);
  inherited Destroy;
end;

procedure TLdRemoteForm.CloseWindow(Sender: TObject; var CloseAction: TCloseAction);
begin
  fView.ReleaseInput;
  CloseAction := caFree;
end;

procedure TLdRemoteForm.DeactivateWindow(Sender: TObject);
begin
  if fView <> nil then
    fView.ReleaseInput;
end;

end.

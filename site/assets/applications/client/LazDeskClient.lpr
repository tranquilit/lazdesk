program LazDeskClient;

{$mode objfpc}
{$H+}
{$B-}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Interfaces,
  Forms,
  Controls,
  StdCtrls,
  CheckLst,
  ExtCtrls,
  Classes,
  SysUtils,
  Graphics,
  Clipbrd,
  Dialogs,
  Types,
  LCLType,
  GraphType,
  lazdesk.core,
  lazdesk.codec,
  lazdesk.codec.jpeg,
  lazdesk.codec.h264,
  lazdesk.pipeline,
  lazdesk.input,
  lazdesk.transport,
  lazdesk.transport.websocket,
  lazdesk.tunnel.websocket,
  mormot.core.base,
  mormot.crypt.factory,
  mormot.net.tunnel,
  lazdesk.protocol,
  lazdesk.session,
  lazdesk.renderer.lcl,
  lazdesk.clipboard,
  lazdesk.clipboard.sync,
  lazdesk.recording,
  lazdesk.recording.session,
  lazdesk.metrics,
  lazdesk.settings, lazdesk.viewer;

type
  TViewer = class;
  TLdLclClipboard = class(TInterfacedObject, ILdClipboard)
  public
    procedure Pump;
    function ReadText(out Text: RawByteString): TLdStatus;
    function WriteText(const Text: RawByteString): TLdStatus;
  end;
  TLdFullScreenState = record
    Active: Boolean;
    RestoreBounds: TRect;
    RestoreState: TWindowState;
  end;

  TDetachedViewer = class(TForm)
  private
    FViewer: TViewer;
    FView: TLdView;
    FBar: TPanel;
    FDisplayId: QWord;
    FFullScreen: TLdFullScreenState;
    procedure ReattachClick(Sender: TObject);
    procedure FullScreenClick(Sender: TObject);
    procedure WindowClosing(Sender: TObject; var CloseAction: TCloseAction);
  public
    constructor CreateFor(AViewer: TViewer; ADisplayId: QWord);
    procedure ToggleFullScreen;
    property DisplayId: QWord read FDisplayId;
    property View: TLdView read FView;
  end;

  TViewer = class(TForm)
  private
    FTop: TPanel;
    Host, Port, CA, Token, TunnelID: TEdit;
    Mode: TComboBox;
    Control, ClipboardAccess, NoTLS, TunnelMode, RemoteKeys: TCheckBox;
    BtnConnect, BtnClose, BtnRead, BtnWrite, BtnRecord, BtnShortcut: TButton;
    ShortcutChoice: TComboBox;
    DisplayChoice: TComboBox;
    BtnDetach, BtnFullScreen, BtnFusion, BtnPlace: TButton;
    AutoClip, RecordSession, RecordMouse, RecordKeys, RecordText: TCheckBox;
    FRecordingPath, FStartRecordPath: string;
    FRecordingDialog: Boolean;
    FLayout: TLdDisplayLayout;
    FLayoutKey: RawByteString;
    FSelectedId: QWord;
    FFusionIds: array of QWord;
    FCustomFusion: Boolean;
    FHasSelection, FUpdatingDisplays, FLocalF11Down: Boolean;
    FDetached: array of TDetachedViewer;
    FFullScreen: TLdFullScreenState;
    Status: TLabel;
    View: TLdView;
    Timer, PresentTimer: TTimer;
    Session: TLdViewer;
    FIsTunnel: Boolean;
    FClipReading, FUseTLS: Boolean;
    FDesktopEpoch: QWord;
    FLastMove: QWord;
    FMouseButtons: set of TMouseButton;
    FCaptureView: TLdView;
    FUpdatingControl: Boolean;
    FLastShift: TShiftState;
    FForwardedKeys: array[0..255] of Byte;
    FSkipText: Boolean;
    function ChooseRecording(out AFileName: string): Boolean;
    procedure StartRecording(const AFileName: string);
    function FinishRecording: string;
    procedure RecordClick(Sender: TObject);
    procedure ShortcutClick(Sender: TObject);
    procedure ConnectClick(Sender: TObject);
    procedure TunnelModeChanged(Sender: TObject);
    procedure DisconnectClick(Sender: TObject);
    procedure Tick(Sender: TObject);
    procedure PresentTick(Sender: TObject);
    procedure DeactivateView(Sender: TObject);
    procedure ControlChanged(Sender: TObject);
    procedure SyncControl;
    procedure ReleaseLocalCapture;
    procedure ResolveDragView(var V: TLdView; var X, Y: Integer);
    procedure WindowBoundsChanged(Sender: TObject);
    procedure MouseMoveEvent(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure MouseDownEvent(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X,
      Y: Integer);
    procedure MouseUpEvent(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X,
      Y: Integer);
    procedure MouseWheelEvent(Sender: TObject; Shift: TShiftState; WheelDelta: Integer;
      MousePos: TPoint; var Handled: Boolean);
    procedure MouseButtonEvent(V: TLdView; Button: TMouseButton; X, Y: Integer; Down: Boolean);
    procedure BindView(V: TLdView);
    procedure RefreshDisplays;
    procedure DisplayChanged(Sender: TObject);
    procedure ApplyDisplaySelection;
    procedure FusionClick(Sender: TObject);
    procedure DetachClick(Sender: TObject);
    procedure PlaceClick(Sender: TObject);
    procedure FullScreenClick(Sender: TObject);
    procedure CloseDetached;
    procedure Reattach(AWindow: TDetachedViewer);
    function FindDisplay(Id: QWord): Integer;
    function FocusedView: TLdView;
    function ViewInputReady(V: TLdView): Boolean;
    function KeyboardAllowed: Boolean;
    function TextShortcut(const Shift: TShiftState): Boolean;
    procedure UTF8KeyPressEvent(Sender: TObject; var UTF8Key: TUTF8Char);
    procedure KeyDownEvent(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure KeyUpEvent(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure ClipboardRead(Sender: TObject);
    procedure ClipboardWrite(Sender: TObject);
    procedure Disconnect;
    function AddEdit(const HintText, Value: string; X, Y, W: Integer): TEdit;
    function AddButton(const CaptionText: string; X, Y, W: Integer;
      Handler: TNotifyEvent): TButton;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

{$IFDEF WINDOWS}
// AltGr is the right Alt key, not every Ctrl+Alt shortcut.
function LdGetKeyState(VKey: Integer): SmallInt; stdcall;
  external 'user32.dll' name 'GetKeyState';
function LdGetKeyboardLayout(ThreadId: Cardinal): PtrUInt; stdcall;
  external 'user32.dll' name 'GetKeyboardLayout';
function LdMapVirtualKeyExW(Code, MapType: Cardinal; Layout: PtrUInt): Cardinal; stdcall;
  external 'user32.dll' name 'MapVirtualKeyExW';
{$ENDIF}

procedure TLdLclClipboard.Pump;
begin
end;

function TLdLclClipboard.ReadText(out Text: RawByteString): TLdStatus;
begin
  Text := RawByteString(Clipboard.AsText);
  if ValidText(Text) then
    Result := lsOk
  else
    Result := lsInvalid;
end;

function TLdLclClipboard.WriteText(const Text: RawByteString): TLdStatus;
begin
  if not ValidText(Text) or (Text = '') then
    Exit(lsInvalid);
  Clipboard.AsText := string(Text);
  Result := lsOk;
end;

function PrintableVirtualKey(Key: Word): Boolean;
{$IFDEF WINDOWS}
var
  Mapped: Cardinal;
{$ENDIF}
begin
  if (Key = 0) or (Key > 255) or (Key in [$08, $09, $0d, $1b, $2e]) then
    Exit(False);
  {$IFDEF WINDOWS}
  // Query the local layout, including dead keys and non-US OEM keys.
  Mapped := LdMapVirtualKeyExW(Key, 2, LdGetKeyboardLayout(0)) and $7fffffff;
  if (Mapped >= 32) and (Mapped <> 127) then
    Exit(True);
  {$ENDIF}
  Result := IsPrintableKey(Key);
end;

procedure ToggleViewerFullScreen(Form: TForm; Bar: TPanel;
  var State: TLdFullScreenState);
var
  I, LocalIndex, CX, CY: Integer;
  R: TRect;
begin
  if not State.Active then
  begin
    if (Screen = nil) or (Screen.MonitorCount = 0) then
      Exit;
    State.RestoreBounds := Form.BoundsRect;
    State.RestoreState := Form.WindowState;
    LocalIndex := 0;
    CX := Form.Left + Form.Width div 2;
    CY := Form.Top + Form.Height div 2;
    for I := 0 to Screen.MonitorCount - 1 do
    begin
      R := Screen.Monitors[I].BoundsRect;
      if (CX >= R.Left) and (CX < R.Right) and (CY >= R.Top) and (CY < R.Bottom) then
      begin
        LocalIndex := I;
        Break;
      end;
    end;
    R := Screen.Monitors[LocalIndex].BoundsRect;
    Form.WindowState := wsNormal;
    Form.BorderStyle := bsNone;
    Form.Position := poDesigned;
    Bar.Visible := False;
    Form.SetBounds(R.Left, R.Top, R.Right - R.Left, R.Bottom - R.Top);
    State.Active := True;
  end
  else
  begin
    R := State.RestoreBounds;
    Form.WindowState := wsNormal;
    Form.BorderStyle := bsSizeable;
    Form.Position := poDesigned;
    Form.SetBounds(R.Left, R.Top, R.Right - R.Left, R.Bottom - R.Top);
    Bar.Visible := True;
    Form.WindowState := State.RestoreState;
    State.Active := False;
  end;
end;

constructor TDetachedViewer.CreateFor(AViewer: TViewer; ADisplayId: QWord);
var
  B: TButton;
begin
  inherited CreateNew(AViewer, 1);
  FViewer := AViewer;
  FDisplayId := ADisplayId;
  Width := 850;
  Height := 550;
  Position := poScreenCenter;
  KeyPreview := True;
  FBar := TPanel.Create(Self);
  FBar.Parent := Self;
  FBar.Align := alTop;
  FBar.Height := 36;
  FBar.BevelOuter := bvNone;
  B := TButton.Create(Self);
  B.Parent := FBar;
  B.Caption := 'Reintegrer';
  B.SetBounds(8, 4, 125, 28);
  B.OnClick := @ReattachClick;
  B := TButton.Create(Self);
  B.Parent := FBar;
  B.Caption := 'Plein ecran (F11)';
  B.SetBounds(140, 4, 145, 28);
  B.OnClick := @FullScreenClick;
  FView := TLdView.Create(Self);
  FView.Parent := Self;
  FView.Align := alClient;
  FView.SetSource(AViewer.View);
  FView.SetViewport(Default(TLdRect), True);
  AViewer.BindView(FView);
  OnKeyDown := @AViewer.KeyDownEvent;
  OnKeyUp := @AViewer.KeyUpEvent;
  OnUTF8KeyPress := @AViewer.UTF8KeyPressEvent;
  OnDeactivate := @AViewer.DeactivateView;
  OnChangeBounds := @AViewer.WindowBoundsChanged;
  OnWindowStateChange := @AViewer.WindowBoundsChanged;
  OnClose := @WindowClosing;
end;

procedure TDetachedViewer.ReattachClick(Sender: TObject);
begin
  Close;
end;

procedure TDetachedViewer.WindowClosing(Sender: TObject; var CloseAction: TCloseAction);
begin
  CloseAction := caHide;
  if FFullScreen.Active then
    ToggleFullScreen;
  FViewer.Reattach(Self);
end;

procedure TDetachedViewer.ToggleFullScreen;
begin
  FViewer.DeactivateView(Self);
  ToggleViewerFullScreen(Self, FBar, FFullScreen);
  if FView.CanFocus then
    FView.SetFocus;
end;

procedure TDetachedViewer.FullScreenClick(Sender: TObject);
begin
  ToggleFullScreen;
end;

function TViewer.AddEdit(const HintText, Value: string; X, Y, W: Integer): TEdit;
var
  L: TLabel;
begin
  L := TLabel.Create(Self);
  L.Parent := FTop;
  L.Caption := HintText;
  L.SetBounds(X, Y - 17, W, 16);
  Result := TEdit.Create(Self);
  Result.Parent := FTop;
  Result.Text := Value;
  Result.SetBounds(X, Y, W, 25);
end;

function TViewer.AddButton(const CaptionText: string; X, Y, W: Integer;
  Handler: TNotifyEvent): TButton;
begin
  Result := TButton.Create(Self);
  Result.Parent := FTop;
  Result.Caption := CaptionText;
  Result.SetBounds(X, Y, W, 28);
  Result.OnClick := Handler;
end;

constructor TViewer.Create(AOwner: TComponent);
begin
  inherited CreateNew(AOwner, 1);
  Caption := 'LazDesk - Viewer';
  Width := 1100;
  Height := 720;
  Position := poScreenCenter;
  KeyPreview := True;
  FTop := TPanel.Create(Self);
  FTop.Parent := Self;
  FTop.Align := alTop;
  FTop.Height := 254;
  FTop.BevelOuter := bvNone;
  Host := AddEdit('Serveur', '127.0.0.1', 8, 23, 150);
  Port := AddEdit('Port', '8443', 166, 23, 55);
  CA := AddEdit('CA (vide = systeme)', '', 229, 23, 250);
  Token := AddEdit('Token', '', 487, 23, 225);
  Token.PasswordChar := '*';
  Mode := TComboBox.Create(Self);
  Mode.Parent := FTop;
  Mode.Style := csDropDownList;
  Mode.Items.Add('JPEG');
  Mode.Items.Add('H264');
  Mode.Items.Add('RAW');
  Mode.Items.Add('RLE');
  Mode.ItemIndex := 0;
  Mode.SetBounds(720, 23, 82, 25);
  BtnConnect := AddButton('Connexion', 811, 21, 105, @ConnectClick);
  BtnClose := AddButton('Fermer', 922, 21, 85, @DisconnectClick);
  Control := TCheckBox.Create(Self);
  Control.Parent := FTop;
  Control.Caption := 'Demander le controle';
  Control.SetBounds(8, 57, 180, 25);
  Control.OnChange := @ControlChanged;
  ClipboardAccess := TCheckBox.Create(Self);
  ClipboardAccess.Parent := FTop;
  ClipboardAccess.Caption := 'Presse-papiers';
  ClipboardAccess.SetBounds(197, 57, 135, 25);
  BtnRead := AddButton('Lire distant', 350, 55, 120, @ClipboardRead);
  BtnWrite := AddButton('Envoyer texte', 476, 55, 120, @ClipboardWrite);
  NoTLS := TCheckBox.Create(Self);
  NoTLS.Parent := FTop;
  NoTLS.Caption := 'Sans TLS (non chiffre)';
  NoTLS.Hint := 'Le token et les donnees ne sont pas chiffres. Reseau de test uniquement.';
  NoTLS.ShowHint := True;
  NoTLS.SetBounds(620, 57, 185, 25);
  TunnelMode := TCheckBox.Create(Self);
  TunnelMode.Parent := FTop;
  TunnelMode.Caption := 'Tunnel mORMot2 (OpenDirect)';
  TunnelMode.SetBounds(8, 94, 240, 25);
  TunnelMode.OnChange := @TunnelModeChanged;
  TunnelID := AddEdit('ID session relais', '', 260, 99, 155);
  TunnelID.Enabled := False;
  RemoteKeys := TCheckBox.Create(Self);
  RemoteKeys.Parent := FTop;
  RemoteKeys.Caption := 'Clavier distant (sinon texte Unicode)';
  RemoteKeys.SetBounds(432, 99, 330, 24);
  RemoteKeys.Checked := False;
  RemoteKeys.OnChange := @DeactivateView;
  Status := TLabel.Create(Self);
  Status.Parent := FTop;
  Status.Caption := 'Deconnecte';
  Status.SetBounds(8, 127, 1020, 20);
  DisplayChoice := TComboBox.Create(Self);
  DisplayChoice.Parent := FTop;
  DisplayChoice.Style := csDropDownList;
  DisplayChoice.SetBounds(8, 152, 440, 26);
  DisplayChoice.Items.Add('Bureau complet');
  DisplayChoice.ItemIndex := 0;
  DisplayChoice.Enabled := False;
  DisplayChoice.OnChange := @DisplayChanged;
  BtnDetach := AddButton('Detacher ecran', 458, 150, 135, @DetachClick);
  BtnDetach.Enabled := False;
  BtnFullScreen := AddButton('Plein ecran (F11)', 602, 150, 145, @FullScreenClick);
  BtnFusion := AddButton('Fusion...', 756, 150, 95, @FusionClick);
  BtnFusion.Enabled := False;
  BtnPlace := AddButton('Repartir ecrans', 858, 150, 145, @PlaceClick);
  BtnPlace.Enabled := False;
  AutoClip := TCheckBox.Create(Self);
  AutoClip.Parent := FTop;
  AutoClip.Caption := 'Presse-papiers auto';
  AutoClip.SetBounds(8, 184, 176, 26);
  AutoClip.Hint := 'Synchronise les nouveaux textes, seulement avec les permissions accordees.';
  AutoClip.ShowHint := True;
  RecordSession := TCheckBox.Create(Self);
  RecordSession.Parent := FTop;
  RecordSession.Caption := 'REC a la connexion';
  RecordSession.SetBounds(195, 184, 172, 26);
  RecordMouse := TCheckBox.Create(Self);
  RecordMouse.Parent := FTop;
  RecordMouse.Caption := 'Souris';
  RecordMouse.SetBounds(379, 184, 90, 26);
  RecordKeys := TCheckBox.Create(Self);
  RecordKeys.Parent := FTop;
  RecordKeys.Caption := 'Touches';
  RecordKeys.SetBounds(474, 184, 90, 26);
  RecordText := TCheckBox.Create(Self);
  RecordText.Parent := FTop;
  RecordText.Caption := 'Unicode';
  RecordText.SetBounds(571, 184, 100, 26);
  RecordText.Hint := 'Les entrees peuvent contenir des secrets. Fichier non chiffre.';
  RecordText.ShowHint := True;
  BtnRecord := AddButton('Demarrer REC', 680, 183, 142, @RecordClick);
  BtnRecord.Enabled := False;
  ShortcutChoice := TComboBox.Create(Self);
  ShortcutChoice.Parent := FTop;
  ShortcutChoice.Style := csDropDownList;
  ShortcutChoice.SetBounds(8, 219, 170, 26);
  ShortcutChoice.Items.Add('Ctrl+C');
  ShortcutChoice.Items.Add('Ctrl+V');
  ShortcutChoice.Items.Add('Ctrl+A');
  ShortcutChoice.Items.Add('Alt+Tab');
  ShortcutChoice.Items.Add('Ctrl+Shift+Esc');
  ShortcutChoice.ItemIndex := 0;
  ShortcutChoice.Enabled := False;
  BtnShortcut := AddButton('Envoyer raccourci', 185, 218, 150, @ShortcutClick);
  BtnShortcut.Enabled := False;
  View := TLdView.Create(Self);
  View.Parent := Self;
  View.Align := alClient;
  BindView(View);
  OnKeyDown := @KeyDownEvent;
  OnKeyUp := @KeyUpEvent;
  OnUTF8KeyPress := @UTF8KeyPressEvent;
  OnDeactivate := @DeactivateView;
  OnChangeBounds := @WindowBoundsChanged;
  OnWindowStateChange := @WindowBoundsChanged;
  Timer := TTimer.Create(Self);
  Timer.Interval := 15;
  Timer.OnTimer := @Tick;
  Timer.Enabled := True;
  PresentTimer := TTimer.Create(Self);
  PresentTimer.Interval := 33;
  PresentTimer.OnTimer := @PresentTick;
  PresentTimer.Enabled := True;
end;

destructor TViewer.Destroy;
begin
  if Timer <> nil then
    Timer.Enabled := False;
  if PresentTimer <> nil then
    PresentTimer.Enabled := False;
  Disconnect;
  inherited Destroy;
end;

function TViewer.FinishRecording: string;
var
  S: TLdStatus;
begin
  Result := '';
  if FRecordingPath = '' then
    Exit;
  if Session <> nil then
    S := Session.StopRecording
  else
    S := lsClosed;
  if (S = lsOk) and not FileExists(FRecordingPath) and
     RenameFile(FRecordingPath + '.part', FRecordingPath) then
    Result := 'LDREC: ' + FRecordingPath
  else
    Result := 'LDREC incomplet: ' + FRecordingPath + '.part (' + StatusText(S) + ')';
  FRecordingPath := '';
end;

procedure TViewer.Disconnect;
var
  RecordMessage: string;
begin
  ReleaseLocalCapture;
  FStartRecordPath := '';
  if Session <> nil then
    Session.Disconnect;
  RecordMessage := FinishRecording;
  FreeAndNil(Session);
  FIsTunnel := False;
  if RecordMessage <> '' then
    RecordMessage := ' | ' + RecordMessage;
  CloseDetached;
  FLayout := Default(TLdDisplayLayout);
  FLayoutKey := '';
  FHasSelection := False;
  FCustomFusion := False;
  FFusionIds := nil;
  FLocalF11Down := False;
  if DisplayChoice <> nil then
  begin
    FUpdatingDisplays := True;
    try
      DisplayChoice.Items.Clear;
      DisplayChoice.Items.Add('Bureau complet');
      DisplayChoice.ItemIndex := 0;
      DisplayChoice.Enabled := False;
    finally
      FUpdatingDisplays := False;
    end;
  end;
  if BtnDetach <> nil then
    BtnDetach.Enabled := False;
  if BtnFusion <> nil then
    BtnFusion.Enabled := False;
  if BtnPlace <> nil then
    BtnPlace.Enabled := False;
  if (FTop <> nil) and FFullScreen.Active and not (csDestroying in ComponentState) then
    ToggleViewerFullScreen(Self, FTop, FFullScreen);
  if View <> nil then
  begin
    View.SetViewport(Default(TLdRect), False);
    View.Clear;
  end;
  FClipReading := False;
  FDesktopEpoch := 0;
  FLastShift := [];
  FSkipText := False;
  FillChar(FForwardedKeys, SizeOf(FForwardedKeys), 0);
  if Status <> nil then
    Status.Caption := 'Deconnecte' + RecordMessage;
  if AutoClip <> nil then
  begin
    AutoClip.Enabled := True;
    ClipboardAccess.Enabled := True;
    BtnRead.Enabled := True;
    BtnWrite.Enabled := True;
    RecordSession.Enabled := True;
    RecordMouse.Enabled := True;
    RecordKeys.Enabled := True;
    RecordText.Enabled := True;
    if BtnRecord <> nil then
    begin
      BtnRecord.Enabled := False;
      BtnRecord.Caption := 'Demarrer REC';
    end;
  end;
  if BtnShortcut <> nil then
    BtnShortcut.Enabled := False;
  if ShortcutChoice <> nil then
    ShortcutChoice.Enabled := False;
  if BtnConnect <> nil then
    BtnConnect.Enabled := True;
  if TunnelMode <> nil then
    TunnelMode.Enabled := True;
  if Control <> nil then
    Control.Enabled := True;
end;

procedure TViewer.BindView(V: TLdView);
begin
  V.OnMouseMove := @MouseMoveEvent;
  V.OnMouseDown := @MouseDownEvent;
  V.OnMouseUp := @MouseUpEvent;
  V.OnMouseWheel := @MouseWheelEvent;
  V.OnExit := @DeactivateView;
end;

function TViewer.FindDisplay(Id: QWord): Integer;
var
  I: Integer;
begin
  for I := 0 to High(FLayout.Items) do
    if FLayout.Items[I].Id = Id then
      Exit(I);
  Result := -1;
end;

procedure TViewer.CloseDetached;
var
  Detached: TDetachedViewer;
begin
  while Length(FDetached) > 0 do
  begin
    Detached := FDetached[High(FDetached)];
    SetLength(FDetached, Length(FDetached) - 1);
    Detached.Free;
  end;
end;

procedure TViewer.ApplyDisplaySelection;
var
  I, J, N: Integer;
  Area: TLdRect;
  Areas: TLdRects;
begin
  I := DisplayChoice.ItemIndex - 1;
  FCustomFusion := (I = Length(FLayout.Items)) and (Length(FFusionIds) > 0);
  if FCustomFusion then
  begin
    Areas := nil;
    for J := 0 to High(FFusionIds) do
      if DisplayArea(FLayout, FindDisplay(FFusionIds[J]), Area) then
      begin
        N := Length(Areas);
        SetLength(Areas, N + 1);
        Areas[N] := Area;
      end;
    View.SetViewports(Areas);
    FHasSelection := False;
    BtnDetach.Enabled := False;
    Exit;
  end;
  FHasSelection := DisplayArea(FLayout, I, Area);
  if FHasSelection then
    FSelectedId := FLayout.Items[I].Id;
  View.SetViewport(Area, FHasSelection);
  BtnDetach.Enabled := FHasSelection and (FLayoutKey <> '');
end;

procedure TViewer.DisplayChanged(Sender: TObject);
begin
  if FUpdatingDisplays or (FLayoutKey = '') then
    Exit;
  DeactivateView(Sender);
  ApplyDisplaySelection;
  if View.CanFocus then
    View.SetFocus;
end;

procedure TViewer.FusionClick(Sender: TObject);
var
  Dialog: TForm;
  Choices: TCheckListBox;
  Bar: TPanel;
  B: TButton;
  I, J, N: Integer;
  SavedLayout: RawByteString;
  Checked: Boolean;
begin
  if (FLayoutKey = '') or (Length(FLayout.Items) < 2) then
    Exit;
  DeactivateView(Sender);
  SavedLayout := FLayoutKey;
  Dialog := TForm.CreateNew(Self, 1);
  try
    Dialog.Caption := 'Fusion des ecrans distants';
    Dialog.Width := 520;
    Dialog.Height := 350;
    Dialog.Position := poScreenCenter;
    Bar := TPanel.Create(Dialog);
    Bar.Parent := Dialog;
    Bar.Align := alBottom;
    Bar.Height := 44;
    Bar.BevelOuter := bvNone;
    B := TButton.Create(Dialog);
    B.Parent := Bar;
    B.Caption := 'OK';
    B.SetBounds(8, 8, 100, 28);
    B.ModalResult := mrOk;
    B.Default := True;
    B := TButton.Create(Dialog);
    B.Parent := Bar;
    B.Caption := 'Annuler';
    B.SetBounds(118, 8, 100, 28);
    B.ModalResult := mrCancel;
    B.Cancel := True;
    Choices := TCheckListBox.Create(Dialog);
    Choices.Parent := Dialog;
    Choices.Align := alClient;
    for I := 0 to High(FLayout.Items) do
    begin
      Choices.Items.Add(DisplayChoice.Items[I + 1]);
      Checked := not FHasSelection and not FCustomFusion;
      if FHasSelection then
        Checked := FLayout.Items[I].Id = FSelectedId;
      if FCustomFusion then
        for J := 0 to High(FFusionIds) do
          if FFusionIds[J] = FLayout.Items[I].Id then
            Checked := True;
      Choices.Checked[I] := Checked;
    end;
    // Timers may continue processing while the dialog is modal. Never use
    // old indices after an epoch/layout change or disconnection.
    if (Dialog.ShowModal <> mrOk) or (SavedLayout <> FLayoutKey) then
      Exit;
    N := 0;
    for I := 0 to Choices.Items.Count - 1 do
      if Choices.Checked[I] then
        Inc(N);
    if N = 0 then
    begin
      MessageDlg('Selectionner au moins un ecran.', mtInformation, [mbOK], 0);
      Exit;
    end;
    SetLength(FFusionIds, N);
    J := 0;
    for I := 0 to Choices.Items.Count - 1 do
      if Choices.Checked[I] then
      begin
        FFusionIds[J] := FLayout.Items[I].Id;
        Inc(J);
      end;
    FHasSelection := False;
    FCustomFusion := True;
    FLayoutKey := '';
    RefreshDisplays;
  finally
    Dialog.Free;
  end;
end;

procedure TViewer.RefreshDisplays;
var
  L: TLdDisplayLayout;
  Key: RawByteString;
  Area: TLdRect;
  W, H, I, J: Integer;
  Item: TLdDisplay;
begin
  if (Session = nil) or not Session.DisplayLayout(L) or
     not View.FrameDimensions(W, H) or (W <> L.Width) or (H <> L.Height) or
     (View.FrameSequence < Session.DesktopEpoch) then
  begin
    // Keep windows attached by stable ID, but do not expose stale geometry
    // or forward input until a new full frame has actually been presented.
    if FLayoutKey <> '' then
      DeactivateView(Self);
    FLayoutKey := '';
    DisplayChoice.Enabled := False;
    BtnDetach.Enabled := False;
    BtnFusion.Enabled := False;
    BtnPlace.Enabled := False;
    Exit;
  end;
  Key := PackDisplayLayout(L);
  if (Key = '') or (Key = FLayoutKey) then
    Exit;
  DeactivateView(Self);
  FLayout := L;
  FLayoutKey := Key;
  FUpdatingDisplays := True;
  DisplayChoice.Items.BeginUpdate;
  try
    DisplayChoice.Items.Clear;
    DisplayChoice.Items.Add(Format('Bureau complet (%dx%d)', [L.Width, L.Height]));
    for I := 0 to High(L.Items) do
    begin
      Item := L.Items[I];
      DisplayChoice.Items.Add(Format('%d - %s (%dx%d, %d;%d)',
        [I + 1, Item.Name, Item.PixelWidth, Item.PixelHeight, Item.Bounds.X, Item.Bounds.Y]));
    end;
    if Length(FFusionIds) > 0 then
      DisplayChoice.Items.Add('Fusion personnalisee');
    J := -1;
    if FHasSelection then
      J := FindDisplay(FSelectedId)
    else if FCustomFusion and (Length(FFusionIds) > 0) then
      J := Length(L.Items);
    DisplayChoice.ItemIndex := J + 1;
    DisplayChoice.Enabled := True;
    BtnFusion.Enabled := Length(L.Items) > 1;
    BtnPlace.Enabled := (Length(L.Items) > 1) and (Screen.MonitorCount > 1);
  finally
    DisplayChoice.Items.EndUpdate;
    FUpdatingDisplays := False;
  end;
  ApplyDisplaySelection;
  for I := 0 to High(FDetached) do
  begin
    J := FindDisplay(FDetached[I].DisplayId);
    if DisplayArea(FLayout, J, Area) then
    begin
      FDetached[I].View.SetViewport(Area, True);
      FDetached[I].Caption := 'LazDesk - ' + FLayout.Items[J].Name;
    end
    else
    begin
      FDetached[I].View.SetViewport(Default(TLdRect), True);
      FDetached[I].Hide;
    end;
  end;
end;

procedure TViewer.DetachClick(Sender: TObject);
var
  I, J: Integer;
  Area: TLdRect;
  Detached: TDetachedViewer;
begin
  I := DisplayChoice.ItemIndex - 1;
  if (FLayoutKey = '') or not DisplayArea(FLayout, I, Area) then
    Exit;
  DeactivateView(Sender);
  Detached := nil;
  for J := 0 to High(FDetached) do
    if FDetached[J].DisplayId = FLayout.Items[I].Id then
    begin
      Detached := FDetached[J];
      Break;
    end;
  if Detached = nil then
  begin
    // Bound the number of native window/graphics resources.
    if Length(FDetached) >= 16 then
    begin
      MessageDlg('Limite de 16 fenetres detachees.', mtInformation, [mbOK], 0);
      Exit;
    end;
    Detached := TDetachedViewer.CreateFor(Self, FLayout.Items[I].Id);
    J := Length(FDetached);
    SetLength(FDetached, J + 1);
    FDetached[J] := Detached;
  end;
  Detached.Caption := 'LazDesk - ' + FLayout.Items[I].Name;
  Detached.View.SetViewport(Area, True);
  // The main window returns to the complete desktop. The detached view can
  // be moved to another local monitor and made fullscreen independently.
  DisplayChoice.ItemIndex := 0;
  ApplyDisplaySelection;
  Detached.Show;
  Detached.BringToFront;
  if Detached.View.CanFocus then
    Detached.View.SetFocus;
end;

procedure TViewer.PlaceClick(Sender: TObject);
var
  I, J, LocalIndex, MainIndex: Integer;
  Area: TLdRect;
  Detached: TDetachedViewer;
  R: TRect;
  Center: TPoint;
begin
  if (FLayoutKey = '') or (Screen.MonitorCount < 2) or (Length(FLayout.Items) < 2) then
    Exit;
  DeactivateView(Sender);
  if FFullScreen.Active then
    ToggleViewerFullScreen(Self, FTop, FFullScreen);
  MainIndex := 0;
  Center := Point(Left + Width div 2, Top + Height div 2);
  for I := 0 to Screen.MonitorCount - 1 do
  begin
    R := Screen.Monitors[I].BoundsRect;
    if (Center.X >= R.Left) and (Center.X < R.Right) and
       (Center.Y >= R.Top) and (Center.Y < R.Bottom) then
      MainIndex := I;
  end;
  // Assign the first remote display to the main viewer. One remote display
  // per remaining local monitor; any extra displays stay selectable.
  CloseDetached;
  DisplayChoice.ItemIndex := 1;
  ApplyDisplaySelection;
  LocalIndex := 0;
  for I := 1 to High(FLayout.Items) do
  begin
    while (LocalIndex < Screen.MonitorCount) and (LocalIndex = MainIndex) do
      Inc(LocalIndex);
    if (LocalIndex >= Screen.MonitorCount) or (Length(FDetached) >= 16) then
      Break;
    if not DisplayArea(FLayout, I, Area) then
      Continue;
    Detached := TDetachedViewer.CreateFor(Self, FLayout.Items[I].Id);
    J := Length(FDetached);
    SetLength(FDetached, J + 1);
    FDetached[J] := Detached;
    Detached.Caption := 'LazDesk - ' + FLayout.Items[I].Name;
    Detached.View.SetViewport(Area, True);
    R := Screen.Monitors[LocalIndex].BoundsRect;
    Detached.Position := poDesigned;
    Detached.SetBounds(R.Left + 16, R.Top + 16,
      R.Right - R.Left - 32, R.Bottom - R.Top - 64);
    Detached.Show;
    Inc(LocalIndex);
  end;
end;

procedure TViewer.Reattach(AWindow: TDetachedViewer);
var
  I: Integer;
begin
  DeactivateView(AWindow);
  if (Session = nil) or (FLayoutKey = '') then
    Exit;
  I := FindDisplay(AWindow.DisplayId);
  if I < 0 then
    Exit;
  DisplayChoice.ItemIndex := I + 1;
  ApplyDisplaySelection;
  Show;
  BringToFront;
  if View.CanFocus then
    View.SetFocus;
end;

procedure TViewer.FullScreenClick(Sender: TObject);
begin
  DeactivateView(Sender);
  ToggleViewerFullScreen(Self, FTop, FFullScreen);
  if View.CanFocus then
    View.SetFocus;
end;

function TViewer.FocusedView: TLdView;
var
  I: Integer;
begin
  Result := nil;
  if View.Focused then
    Exit(View);
  for I := 0 to High(FDetached) do
    if FDetached[I].Visible and FDetached[I].View.Focused then
      Exit(FDetached[I].View);
end;

function TViewer.ViewInputReady(V: TLdView): Boolean;
begin
  Result := (Session <> nil) and Session.ControlEnabled and (V <> nil) and (FLayoutKey <> '') and
    not Session.DesktopPaused and (V.FrameSequence <> 0) and
    (V.FrameSequence >= Session.DesktopEpoch);
end;

procedure TViewer.TunnelModeChanged(Sender: TObject);
begin
  TunnelID.Enabled := TunnelMode.Checked;
  CA.Enabled := not TunnelMode.Checked;
  NoTLS.Enabled := not TunnelMode.Checked;
  if TunnelMode.Checked then
  begin
    NoTLS.Checked := False;
    if Port.Text = '8443' then
      Port.Text := LD_TUNNEL_PORT;
  end
  else if Port.Text = LD_TUNNEL_PORT then
    Port.Text := '8443';
end;

function TViewer.ChooseRecording(out AFileName: string): Boolean;
var
  Dialog: TSaveDialog;
begin
  Result := False;
  AFileName := '';
  Dialog := TSaveDialog.Create(Self);
  try
    Dialog.Filter := 'LazDesk recording (*.ldrec)|*.ldrec';
    Dialog.DefaultExt := 'ldrec';
    Dialog.FileName := 'remote-session.ldrec';
    if not Dialog.Execute then
      Exit;
    AFileName := Dialog.FileName;
  finally
    Dialog.Free;
  end;
  if FileExists(AFileName) or FileExists(AFileName + '.part') then
  begin
    MessageDlg('Le fichier ou son fichier .part existe deja.', mtError, [mbOK], 0);
    Exit;
  end;
  if RecordMouse.Checked or RecordKeys.Checked or RecordText.Checked then
    if MessageDlg('Les pistes selectionnees peuvent contenir des informations sensibles. ' +
      'Enregistrement non chiffre. Continuer ?', mtConfirmation, [mbYes, mbNo], 0) <> mrYes then
      Exit;
  Result := True;
end;

procedure TViewer.StartRecording(const AFileName: string);
var
  RO: TLdRecordingOptions;
begin
  if (Session = nil) or (Session.ConnectionState <> vsConnected) or (FRecordingPath <> '') then
    raise ELazDesk.Create('Recording requires an open session');
  if (AFileName = '') or FileExists(AFileName) or FileExists(AFileName + '.part') then
    raise ELazDesk.Create('Recording path is empty or already exists');
  RO := DefaultRecordingOptions;
  if RecordMouse.Checked then
    Include(RO.Tracks, rtMouse);
  if RecordKeys.Checked then
    Include(RO.Tracks, rtKeyboard);
  if RecordText.Checked then
    Include(RO.Tracks, rtText);
  Session.StartRecordingFile(AFileName + '.part', RO);
  FRecordingPath := AFileName;
  BtnRecord.Caption := 'Arreter REC';
  RecordMouse.Enabled := False;
  RecordKeys.Enabled := False;
  RecordText.Enabled := False;
end;

procedure TViewer.RecordClick(Sender: TObject);
var
  RecordName, Msg: string;
begin
  if FRecordingDialog or (Session = nil) or (Session.ConnectionState <> vsConnected) then
    Exit;
  FRecordingDialog := True;
  BtnRecord.Enabled := False;
  try
    try
      if FRecordingPath <> '' then
      begin
        Msg := FinishRecording;
        BtnRecord.Caption := 'Demarrer REC';
        MessageDlg(Msg, mtInformation, [mbOK], 0);
      end
      else if ChooseRecording(RecordName) and (Session <> nil) and (Session.ConnectionState = vsConnected) then
        StartRecording(RecordName);
    except
      on E: Exception do
        MessageDlg(E.Message, mtError, [mbOK], 0);
    end;
  finally
    FRecordingDialog := False;
    BtnRecord.Enabled := (Session <> nil) and (Session.ConnectionState = vsConnected);
  end;
end;

procedure TViewer.ShortcutClick(Sender: TObject);
var
  S: TLdStatus;
begin
  if not ViewInputReady(View) or not (lpKeyboard in Session.Permissions) then
    Exit;
  // Clicking a toolbar must not leave the previously focused view's keys held.
  DeactivateView(Sender);
  case ShortcutChoice.ItemIndex of
    0: S := Session.SendShortcut([$11, $43]);
    1: S := Session.SendShortcut([$11, $56]);
    2: S := Session.SendShortcut([$11, $41]);
    3: S := Session.SendShortcut([$12, $09]);
    4: S := Session.SendShortcut([$11, $10, $1B]);
  else
    Exit;
  end;
  if S <> lsOk then
    Status.Caption := 'Raccourci: ' + StatusText(S);
end;

procedure TViewer.ConnectClick(Sender: TObject);
var
  T: ILdTransport;
  Connection: ILdConnection;
  Invite: ILdOpenDirectInvite;
  VO: TLdViewerOptions;
  P: TLdPermissions;
  C: TLdCodec;
  ID: QWord;
  RelaySecret, TunnelSecret: RawUtf8;
  SignCert, VerifyCert: ICryptCert;
  RecordName: string;
begin
  Disconnect;
  RecordName := '';
  if RecordSession.Checked and not ChooseRecording(RecordName) then
    Exit;
  // Ask for capabilities even in view-only mode; the separate intent flag
  // prevents input until the user actually enables control.
  P := [lpView, lpKeyboard, lpMouse];
  if ClipboardAccess.Checked or AutoClip.Checked then
    P := P + [lpClipboardRead, lpClipboardWrite];
  case Mode.ItemIndex of
    1:
      C := lcH264;
    2:
      C := lcRaw;
    3:
      C := lcRle;
  else
    C := lcJpeg;
  end;
  try
    FUseTLS := not NoTLS.Checked;
    FIsTunnel := TunnelMode.Checked;
    VO := DefaultViewerOptions;
    VO.Codec := C;
    VO.Requested := P;
    VO.AllowUnprotected := not FIsTunnel and not FUseTLS;
    VO.StartControl := Control.Checked;
    VO.AsyncDecoding := C <> lcH264;
    if GetEnvironmentVariable('LAZDESK_DEFER_PRESENTATION') = '0' then
      VO.PresentMaxFPS := 0;
    Session := TLdViewer.Create(CreateLclRenderer(View), VO);
    if FIsTunnel then
    begin
      if not TryStrToQWord(TunnelID.Text, ID) or (ID = 0) or
         (ID > High(TTunnelSession)) then
        raise ELazDesk.Create('Invalid relay session ID');
      RelaySecret := RawUtf8(GetEnvironmentVariable('LAZDESK_RELAY_SECRET'));
      TunnelSecret := RawUtf8(GetEnvironmentVariable('LAZDESK_TUNNEL_SECRET'));
      RequireHexSecret(RelaySecret, 'LAZDESK_RELAY_SECRET');
      RequireHexSecret(TunnelSecret, 'LAZDESK_TUNNEL_SECRET');
      if SameText(string(RelaySecret), string(TunnelSecret)) then
        raise ELazDesk.Create('Use independent relay and end-to-end secrets');
      LoadTunnelCertificatesFromEnvironment(SignCert, VerifyCert);
      Invite := StartOpenDirect(RawUtf8(Host.Text), RawUtf8(Port.Text), RelaySecret,
        TunnelSecret, False, TTunnelSession(ID), SignCert, VerifyCert);
      Require(Session.BeginConnect(Invite as ILdConnectionAttempt, RawByteString(Token.Text)),
        'OpenDirect connection');
      Invite := nil;
    end
    else
    begin
      T := ConnectWebSocket(Trim(Host.Text), Trim(Port.Text), Trim(CA.Text), FUseTLS);
      Connection := OwnTransport(T);
      Session.Connect(Connection, RawByteString(Token.Text));
      Connection := nil;
    end;
    FStartRecordPath := RecordName;
    AutoClip.Enabled := False;
    ClipboardAccess.Enabled := False;
    BtnRead.Enabled := False;
    BtnWrite.Enabled := False;
    RecordSession.Enabled := False;
    RecordMouse.Enabled := False;
    RecordKeys.Enabled := False;
    RecordText.Enabled := False;
    Token.Text := '';
    BtnConnect.Enabled := False;
    Control.Enabled := False;
    TunnelMode.Enabled := False;
    if FIsTunnel then
      Status.Caption := 'Connexion OpenDirect...'
    else
      Status.Caption := 'Authentification...';
    Status.ShowHint := False;
    View.SetFocus;
  except
    on E: Exception do
    begin
      Disconnect;
      Status.Caption := E.Message;
      MessageDlg(E.Message, mtError, [mbOK], 0);
    end;
  end;
end;

procedure TViewer.DisconnectClick(Sender: TObject);
begin
  Disconnect;
end;

procedure TViewer.Tick(Sender: TObject);
var
  S: TLdStatus;
  ClipValue: RawByteString;
  Receipt: TLdTextReceipt;
  ShortcutReceipt: TLdShortcutReceipt;
  ChannelName, ErrorMessage, RecordName: string;
  Stats: TLdClientStats;
begin
  if Session = nil then
    Exit;
  ErrorMessage := '';
  S := Session.Poll;
  if S = lsAgain then
  begin
    if Session.ConnectionState = vsConnecting then
      Status.Caption := 'Connexion OpenDirect...';
    Exit;
  end;
  if S <> lsOk then
  begin
    ErrorMessage := Session.LastError.Message;
    if ErrorMessage = '' then
      ErrorMessage := 'Session closed: ' + StatusText(S);
  end;
  if ErrorMessage <> '' then
  begin
    Disconnect;
    Status.Caption := ErrorMessage;
    Status.Hint := ErrorMessage;
    Status.ShowHint := True;
    Exit;
  end;
  if Session.ConnectionState = vsAuthenticating then
    Status.Caption := 'Authentification...';
  if Session.ConnectionState = vsConnected then
  begin
    if AutoClip.Checked and not Session.ClipboardSyncEnabled then
      try
        Session.EnableClipboardSync(TLdLclClipboard.Create, [csToRemote, csFromRemote]);
      except
        on E: Exception do
        begin
          AutoClip.Checked := False;
          Status.Hint := E.Message;
          Status.ShowHint := True;
        end;
      end;
    BtnRead.Enabled := not Session.ClipboardSyncEnabled;
    BtnWrite.Enabled := not Session.ClipboardSyncEnabled;
    if FStartRecordPath <> '' then
    begin
      RecordName := FStartRecordPath;
      FStartRecordPath := '';
      try
        StartRecording(RecordName);
      except
        on E: Exception do
        begin
          Status.Hint := E.Message;
          Status.ShowHint := True;
        end;
      end;
    end;
    BtnRecord.Enabled := not FRecordingDialog;
    RecordMouse.Enabled := (FRecordingPath = '') and not FRecordingDialog;
    RecordKeys.Enabled := (FRecordingPath = '') and not FRecordingDialog;
    RecordText.Enabled := (FRecordingPath = '') and not FRecordingDialog;
    if FIsTunnel then
      ChannelName := 'OpenDirect ECDHE/GCM'
    else if FUseTLS then
      ChannelName := 'TLS'
    else
      ChannelName := 'WS NON CHIFFRE';
    SyncControl;
    if Session.DesktopEpoch <> FDesktopEpoch then
    begin
      // Reset held keys even if a full frame arrived in the same poll.
      FDesktopEpoch := Session.DesktopEpoch;
      ReleaseLocalCapture;
      FLayoutKey := '';
      DisplayChoice.Enabled := False;
      BtnDetach.Enabled := False;
      BtnFusion.Enabled := False;
      BtnPlace.Enabled := False;
      FillChar(FForwardedKeys, SizeOf(FForwardedKeys), 0);
      FLastShift := [];
      FSkipText := False;
      if Session.DesktopPaused then
        View.Clear;
    end;
    RefreshDisplays;
    BtnShortcut.Enabled := ViewInputReady(View) and (lpKeyboard in Session.Permissions);
    ShortcutChoice.Enabled := BtnShortcut.Enabled;
    if Session.DesktopPaused then
      Status.Caption := ChannelName + ' - Video suspendue ou surface modifiee, attente de resynchronisation'
    else
      Status.Caption := ChannelName + ' - droits: ' + IntToStr(PermissionBits(Session.Permissions)) +
        ' - controle: ' + BoolToStr(Session.ControlEnabled, 'actif', 'inactif');
    while Session.TakeTextReceipt(Receipt) do
      if Receipt.Status <> lsOk then
      begin
        Status.Hint := Format('Unicode: %d/%d (%s)',
          [Receipt.Injected, Receipt.Requested, StatusText(Receipt.Status)]);
        Status.ShowHint := True;
        Status.Caption := Status.Hint;
      end;
    while Session.TakeShortcutReceipt(ShortcutReceipt) do
    begin
      Status.Hint := Format('Raccourci: %d/%d (%s)',
        [ShortcutReceipt.Applied, ShortcutReceipt.Requested, StatusText(ShortcutReceipt.Status)]);
      Status.ShowHint := True;
      Status.Caption := Status.Hint;
    end;
    Stats := Session.Stats;
    Status.Caption := Status.Caption + Format(' | %d images, dec. %.1f ms',
      [Stats.DecodedFrames, MeanMs(Stats.DecodeTime)]);
    if FRecordingPath <> '' then
    begin
      if Session.Recording then
        Status.Caption := Status.Caption + ' | REC ' + StatusText(Session.RecordingStatus)
      else
      begin
        Status.Caption := Status.Caption + ' | ' + FinishRecording;
        BtnRecord.Caption := 'Demarrer REC';
      end;
    end;
    if not Session.ClipboardSyncEnabled and Session.ClipboardReply(S, ClipValue) then
    begin
      if (S = lsOk) and FClipReading then
        Clipboard.AsText := string(ClipValue);
      FClipReading := False;
      Status.Caption := 'Presse-papiers: ' + StatusText(S);
    end;
  end;
end;

procedure TViewer.PresentTick(Sender: TObject);
var
  S: TLdStatus;
  ErrorMessage: string;
begin
  if Session = nil then
    Exit;
  S := Session.Present;
  if not (S in [lsOk, lsAgain, lsFull]) then
  begin
    ErrorMessage := Session.LastError.Message;
    if ErrorMessage = '' then
      ErrorMessage := 'Presentation: ' + StatusText(S);
    Disconnect;
    Status.Caption := ErrorMessage;
    Status.Hint := ErrorMessage;
    Status.ShowHint := True;
  end
  else
    RefreshDisplays;
end;

procedure TViewer.WindowBoundsChanged(Sender: TObject);
var
  V: TLdView;
begin
  if (csDestroying in ComponentState) or not (Sender is TForm) or
     (csDestroying in TForm(Sender).ComponentState) or
     (TForm(Sender).WindowState = wsMinimized) then
    Exit;
  if Sender = Self then
    V := View
  else if Sender is TDetachedViewer then
    V := TDetachedViewer(Sender).View
  else
    Exit;
  if (V <> nil) and (V.FrameSequence <> 0) then
    V.Invalidate;  // repaint existing pixels, no network resync
end;

procedure TViewer.SyncControl;
begin
  if (Session = nil) or (Session.ConnectionState <> vsConnected) then
    Exit;
  FUpdatingControl := True;
  try
    if not Session.ControlPending then
      Control.Checked := Session.ControlEnabled;
    Control.Enabled := not Session.ControlPending and
      ((Session.Permissions * [lpMouse, lpKeyboard]) <> []) and
      (not Session.DesktopPaused or Session.ControlEnabled);
  finally
    FUpdatingControl := False;
  end;
end;

procedure TViewer.ControlChanged(Sender: TObject);
var
  S: TLdStatus;
begin
  if FUpdatingControl or (Session = nil) or (Session.ConnectionState <> vsConnected) then
    Exit;
  DeactivateView(Sender);
  S := Session.RequestControl(Control.Checked);
  if S <> lsOk then
    Status.Caption := 'Controle: ' + StatusText(S);
  SyncControl;
end;

procedure TViewer.ReleaseLocalCapture;
var
  V: TLdView;
begin
  V := FCaptureView;
  FCaptureView := nil;
  FMouseButtons := [];
  if (V <> nil) and (GetCaptureControl = V) then
    SetCaptureControl(nil);
end;

procedure TViewer.ResolveDragView(var V: TLdView; var X, Y: Integer);
var
  P, L: TPoint;
  Hit: TControl;
  Candidate: TLdView;
  I: Integer;
  Known: Boolean;
begin
  if (FMouseButtons = []) or (V = nil) then
    Exit;
  P := V.ClientToScreen(Point(X, Y));
  Hit := FindControlAtPosition(P, False);
  if not (Hit is TLdView) then
    Exit;
  Candidate := TLdView(Hit);
  Known := Candidate = View;
  for I := 0 to High(FDetached) do
    if FDetached[I].Visible and (Candidate = FDetached[I].View) then
      Known := True;
  if not Known then
    Exit;
  L := Candidate.ScreenToClient(P);
  if (L.X < 0) or (L.Y < 0) or (L.X >= Candidate.Width) or
     (L.Y >= Candidate.Height) then
    Exit;
  V := Candidate;
  X := L.X;
  Y := L.Y;
end;

procedure TViewer.DeactivateView(Sender: TObject);
begin
  ReleaseLocalCapture;
  if Session <> nil then
    Session.ResetInput;
  FLocalF11Down := False;
  FLastShift := [];
  FSkipText := False;
  FillChar(FForwardedKeys, SizeOf(FForwardedKeys), 0);
end;

procedure TViewer.MouseMoveEvent(Sender: TObject; Shift: TShiftState; X, Y: Integer);
var
  E: TLdInputEvent;
  V: TLdView;
begin
  if not (Sender is TLdView) then
    Exit;
  V := TLdView(Sender);
  if (FMouseButtons <> []) and (Shift * [ssLeft, ssRight, ssMiddle] = []) then
    DeactivateView(Sender);  // lost native mouse-up
  ResolveDragView(V, X, Y);
  if not ViewInputReady(V) or ((FMouseButtons = []) and not V.Focused) or
     (GetTickCount64 - FLastMove < 15) then
    Exit;
  FLastMove := GetTickCount64;
  E := Default(TLdInputEvent);
  E.Kind := ikMove;
  if V.MapPoint(X, Y, False, E.X, E.Y) then
    Session.SendInput(E);
end;

procedure TViewer.MouseWheelEvent(Sender: TObject; Shift: TShiftState; WheelDelta: Integer;
  MousePos: TPoint; var Handled: Boolean);
var
  E: TLdInputEvent;
  V: TLdView;
  PointInView: TPoint;
begin
  Handled := False;
  if not (Sender is TLdView) then
    Exit;
  V := TLdView(Sender);
  if not ViewInputReady(V) or not V.Focused or (WheelDelta = 0) then
    Exit;
  PointInView := V.ScreenToClient(Mouse.CursorPos);
  E := Default(TLdInputEvent);
  E.Kind := ikMove;
  if not V.MapPoint(PointInView.X, PointInView.Y, False, E.X, E.Y) then
    Exit;
  if Session.SendInput(E) <> lsOk then
    Exit;
  E := Default(TLdInputEvent);
  E.Kind := ikWheel;
  if WheelDelta > 0 then
    E.Wheel := 1
  else
    E.Wheel := -1;
  Handled := Session.SendInput(E) = lsOk;
end;

procedure TViewer.MouseButtonEvent(V: TLdView; Button: TMouseButton; X, Y: Integer;
  Down: Boolean);
var
  E: TLdInputEvent;
  Origin: TLdView;
begin
  Origin := V;
  if Down = (Button in FMouseButtons) then
    Exit;
  if not Down then
    ResolveDragView(V, X, Y);
  if not ViewInputReady(V) then
  begin
    if not Down then
      DeactivateView(Origin);
    Exit;
  end;
  E := Default(TLdInputEvent);
  E.Kind := ikButton;
  E.Down := Down;
  case Button of
    mbLeft:
      E.Code := 1;
    mbRight:
      E.Code := 2;
    mbMiddle:
      E.Code := 3;
  else
    Exit;
  end;
  if V.MapPoint(X, Y, not Down, E.X, E.Y) and (Session.SendInput(E) = lsOk) then
  begin
    if Down then
    begin
      if FMouseButtons = [] then
      begin
        FCaptureView := Origin;
        SetCaptureControl(Origin);
      end;
      Include(FMouseButtons, Button);
    end
    else
    begin
      Exclude(FMouseButtons, Button);
      if FMouseButtons = [] then
        ReleaseLocalCapture;
    end;
  end
  else if not Down then
    DeactivateView(Origin);  // release a drag ending in a masked monitor / gap
end;

procedure TViewer.MouseDownEvent(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X,
  Y: Integer);
begin
  if not (Sender is TLdView) then
    Exit;
  if TLdView(Sender).CanFocus then
    TLdView(Sender).SetFocus;
  MouseButtonEvent(TLdView(Sender), Button, X, Y, True);
end;

procedure TViewer.MouseUpEvent(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X,
  Y: Integer);
begin
  if Sender is TLdView then
    MouseButtonEvent(TLdView(Sender), Button, X, Y, False);
end;

function TViewer.KeyboardAllowed: Boolean;
begin
  Result := ViewInputReady(FocusedView) and (lpKeyboard in Session.Permissions);
end;

function TViewer.TextShortcut(const Shift: TShiftState): Boolean;
begin
  Result := (ssMeta in Shift) or (ssCtrl in Shift) or (ssAlt in Shift);
  {$IFDEF WINDOWS}
  if (ssAlt in Shift) and (LdGetKeyState($a5) < 0) then
    Result := ssMeta in Shift;
  {$ELSE}
  // Some LCL widgetsets report AltGr as Ctrl+Alt; others expose right Alt.
  // Explicit remote-key mode remains available for Ctrl+Alt shortcuts.
  if (FForwardedKeys[$a5] <> 0) or
     ((ssCtrl in Shift) and (ssAlt in Shift)) then
    Result := ssMeta in Shift;
  {$ENDIF}
end;

procedure TViewer.UTF8KeyPressEvent(Sender: TObject; var UTF8Key: TUTF8Char);
var
  UTF8Bytes: RawByteString;
  S: TLdStatus;
begin
  if not KeyboardAllowed then
    Exit;
  if RemoteKeys.Checked or FSkipText or TextShortcut(FLastShift) then
  begin
    UTF8Key := '';
    Exit;
  end;
  // TUTF8Char is already UTF-8: avoid conversion to the ANSI code page.
  SetLength(UTF8Bytes, Length(UTF8Key));
  if UTF8Key <> '' then
    Move(UTF8Key[1], UTF8Bytes[1], Length(UTF8Bytes));
  S := Session.SendText(UTF8Bytes);
  if not (S in [lsOk, lsInvalid]) then
  begin
    Status.Hint := 'Unicode: ' + StatusText(S);
    Status.ShowHint := True;
    Status.Caption := Status.Hint;
  end;
  UTF8Key := '';
end;

procedure TViewer.KeyDownEvent(Sender: TObject; var Key: Word; Shift: TShiftState);
var
  E: TLdInputEvent;
  ForwardKey: Word;
begin
  // Plain F11 is local UI; Ctrl+F11 can still be forwarded to the remote OS.
  if (Key = VK_F11) and (Shift = []) then
  begin
    FLocalF11Down := True;
    Key := 0;
    Exit;
  end;
  if not KeyboardAllowed then
    Exit;
  FLastShift := Shift;
  FSkipText := False;
  if (Key = 0) or (Key > 255) then
    Exit;
  if not RemoteKeys.Checked and (FForwardedKeys[Key] = 0) and
     PrintableVirtualKey(Key) and not TextShortcut(Shift) then
    Exit;  // Leave Key intact so LCL generates its composed UTF-8 text.
  ForwardKey := Key;
  {$IFDEF WINDOWS}
  if (Key in [$12, $a5]) and (LdGetKeyState($a5) < 0) then
    ForwardKey := $a5;
  {$ENDIF}
  // The key-up must match the actual forwarded down, including auto-repeat.
  if FForwardedKeys[Key] <> 0 then
    ForwardKey := FForwardedKeys[Key];
  E := Default(TLdInputEvent);
  E.Kind := ikKey;
  E.Code := ForwardKey;
  E.Down := True;
  if Session.SendInput(E) = lsOk then
    FForwardedKeys[Key] := Byte(ForwardKey);
  FSkipText := True;
  Key := 0;
end;

procedure TViewer.KeyUpEvent(Sender: TObject; var Key: Word; Shift: TShiftState);
var
  E: TLdInputEvent;
  LocalKey: Word;
begin
  if (Key = VK_F11) and FLocalF11Down then
  begin
    FLocalF11Down := False;
    if Sender is TDetachedViewer then
      TDetachedViewer(Sender).ToggleFullScreen
    else
      FullScreenClick(Sender);
    Key := 0;
    Exit;
  end;
  if not KeyboardAllowed then
    Exit;
  FLastShift := Shift;
  if (Key = 0) or (Key > 255) then
    Exit;
  LocalKey := Key;
  {$IFDEF WINDOWS}
  // A widgetset may report VK_MENU on down and VK_RMENU on up.
  if (LocalKey in [$12, $a5]) and (FForwardedKeys[LocalKey] = 0) then
  begin
    if FForwardedKeys[$12] = $a5 then
      LocalKey := $12
    else if FForwardedKeys[$a5] = $a5 then
      LocalKey := $a5;
  end;
  {$ENDIF}
  if FForwardedKeys[LocalKey] <> 0 then
  begin
    E := Default(TLdInputEvent);
    E.Kind := ikKey;
    E.Code := FForwardedKeys[LocalKey];
    FForwardedKeys[LocalKey] := 0;
    Session.SendInput(E);
  end;
  // No key-up for a character sent as an atomic text event.
  Key := 0;
end;

procedure TViewer.ClipboardRead(Sender: TObject);
var
  S: TLdStatus;
begin
  if (Session <> nil) and (not Session.ClipboardSyncEnabled) then
  begin
    S := Session.RequestClipboardRead;
    if S = lsOk then
      FClipReading := True;
    Status.Caption := StatusText(S);
  end;
end;

procedure TViewer.ClipboardWrite(Sender: TObject);
var
  S: TLdStatus;
begin
  if (Session <> nil) and (not Session.ClipboardSyncEnabled) then
  begin
    S := Session.RequestClipboardWrite(RawByteString(Clipboard.AsText));
    if S = lsOk then
      FClipReading := False;
    Status.Caption := StatusText(S);
  end;
end;

var
  Viewer: TViewer;
begin
  Application.Initialize;
  Application.CreateForm(TViewer, Viewer);
  Application.Run;
end.

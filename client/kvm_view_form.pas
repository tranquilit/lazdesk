unit kvm_view_form;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, ExtCtrls, StdCtrls, Menus,
  Dialogs, Types, LCLType, LCLIntf, Math, GraphType,
  mormot.core.base, mormot.net.sock, mormot.net.client,
  mormot.net.ws.core, mormot.net.ws.client,
  kvm_wire, kvm_cli, kvm_jpeg_guard, kvm_extwire, kvm_codec, kvm_frame,
  kvm_rgb_bitmap, kvm_input_queue, kvm_security, kvm_tls_policy,
  kvm_video_worker, kvm_surface, kvm_client_log,
  kvm_clipboard_wire, kvm_clipboard_native, kvm_clipboard_client_worker,
  kvm_viewer_i18n
  {$IFDEF WINDOWS}, kvm_present_win{$ENDIF};

type
  TKvmMouseEcho = record
    X, Y: Word;
    Tick: QWord;
  end;

  TKvmRemoteMonitor = record
    X, Y, W, H: Integer;
  end;
  TKvmRemoteMonitors = array of TKvmRemoteMonitor;
  TKvmDisplayItem = record
    RemoteIndex: Integer;
    SourceRect, DestRect: TRect;
  end;
  TKvmDisplayItems = array of TKvmDisplayItem;
  TKvmIntegerArray = array of Integer;

  TKvmDetachedMonitorForm = class;

  TKvmViewForm = class(TForm)
  private
    FTop: TPanel; // Parent cache invisible pour l'etat des controles internes.
    FMainMenu: TMainMenu;
    FFileMenu, FViewMenu, FControlMenu: TMenuItem;
    FMenuConnectionSettings, FMenuConnect, FMenuDisconnect, FMenuQuit: TMenuItem;
    FMenuMonitors, FMenuFusion, FMenuFullscreen, FMenuRefresh: TMenuItem;
    FMenuControl, FMenuKeyboardMode, FMenuUnicodeKeys, FMenuRemoteKeys, FMenuText: TMenuItem;
    FMenuSpecialKeys: TMenuItem;
    FMenuLanguage, FMenuLanguageEN, FMenuLanguageFR: TMenuItem;
    FTranslations: TKvmViewerI18n;
    FMenuClipboard, FMenuClipToRemote, FMenuClipFromRemote: TMenuItem;
    FHost, FPort, FToken: TEdit;
    FLabelHost, FLabelPort, FLabelToken, FLabelClipboardHelp: TLabel;
    FConnect, FDisconnect, FRefresh, FText: TButton;
    FControl, FRemoteKeys: TCheckBox;
    FClipToRemote, FClipFromRemote: TCheckBox;
    FClipboardChanging: Boolean;
    FClipboardWorker: TKvmClipboardClientWorker;
    FAllowInsecure, FEnableH264, FTransportFault: Boolean;
    FInputs: TKvmInputQueue;
    FDesktopEpoch: Cardinal;
    FTls: TCheckBox;
    FTlsCaFile: string;
    FStatus: TLabel;
    FView: TPaintBox;
    FTimer: TTimer;
    FBitmap: TBitmap;
    {$IFDEF WINDOWS}FWinPresenter: TKvmWinPresenter;{$ENDIF}
    FDecoder: TKvmVideoWorker;
    FFront: TKvmPresentation;
    FUseRawImage, FWorkerFault, FPolling: Boolean;
    FRawImportMs, FPaintMs, FStatsTick: QWord;
    FPaintCount, FPresentCount: Cardinal;
    FSocket: THttpClientWebSockets;
    FLock: TRTLCriticalSection;
    FPendingTexts: array of string;
    FCursorVisible: Boolean;
    FCursorX, FCursorY: Word;
    FControlGranted: Boolean;
    FLastHeartbeat: QWord;
    FLastShift: TShiftState;
    FSuppressedKeys, FForwardedKeys: array[0..255] of Boolean;
    // A Windows AltGr key can arrive as VK_MENU rather than VK_RMENU.
    // Remember the actual VK sent so that the key-up matches its key-down.
    FForwardedVirtualKeys: array[0..255] of Byte;
    FMouseButtons: Byte;
    FWheelRemainder: Integer;
    FDesktopPaused: Boolean;
    FAuthorized, FRemoteControl, FKeyboardFocus, FClosing: Boolean;
    FLastMouseTick: QWord;
    FPendingMouseMove: Boolean;
    FPendingMouseX, FPendingMouseY: Word;
    FMouseEchoes: array[0..63] of TKvmMouseEcho;
    FMouseEchoNext: Integer;
    FRemoteCursorOverlay: Boolean;
    FRemoteLayoutW, FRemoteLayoutH: Integer;
    FRemoteMonitors: TKvmRemoteMonitors;
    FRemoteMonitorSelected: array of Boolean;
    FRemoteMonitorDetached: array of Boolean;
    FDetachedWindows: array of TKvmDetachedMonitorForm;
    FDeactivationPending: Boolean;
    FDeactivationTick: QWord;
    FPreferMaximized, FFullScreenMode, FSpanningMonitors: Boolean;
    FRestoreBounds: TRect;
    FRestoreWindowState: TWindowState;
    FRestoreValid: Boolean;
    FAutoConnect: Boolean;
    FAutoControl, FAutoControlPending: Boolean;
    FEmbeddedMode: Boolean;
    FOnStatusChange: TNotifyEvent;

    procedure ClipboardClick(Sender: TObject);
    procedure SyncClipboardOptions;
    procedure StopClipboardWorker;
    procedure ConnectClick(Sender: TObject);
    procedure ConnectionSettingsClick(Sender: TObject);
    procedure ControlMenuClick(Sender: TObject);
    procedure KeyboardMenuClick(Sender: TObject);
    procedure SpecialKeyClick(Sender: TObject);
    procedure LanguageMenuClick(Sender: TObject);
    procedure ApplyTranslations;
    function SessionStateDescription(Reason: Byte): string;
    procedure ClipboardMenuClick(Sender: TObject);
    procedure MonitorMenuClick(Sender: TObject);
    procedure FusionMenuClick(Sender: TObject);
    procedure SyncDetachedWindows;
    procedure FreeDetachedWindows;
    procedure DetachedWindowClosed(Detached: TKvmDetachedMonitorForm);
    procedure InvalidateAllViews;
    function MonitorForView(AView: TPaintBox): Integer;
    function SessionWindowActive: Boolean;
    procedure SessionWindowActivated(Sender: TObject);
    procedure ReleaseSessionCapture;
    procedure ResolveDragView(var AView: TPaintBox; var X,Y: Integer);
    procedure ReleaseInputsOnFocusLoss;
    procedure FullScreenMenuClick(Sender: TObject);
    procedure QuitClick(Sender: TObject);
    procedure ToggleFullScreen;
    procedure SyncMainMenu;
    procedure WindowResized(Sender: TObject);
    procedure WindowBoundsChanged(Sender: TObject);
    procedure LayoutOverlay;
    procedure ApplyMonitorLayout;
    procedure RebuildMonitorMenu;
    procedure SyncMonitorMenu;
    procedure UpdateMonitorSummary;
    procedure ParseMonitorLayout(const TextMsg: string);
    function SelectedRemoteMonitorCount: Integer;
    function FusedRemoteMonitorCount: Integer;
    procedure GetOrderedLocalMonitors(out Indices: TKvmIntegerArray);
    function LocalMonitorWorkRect(Index: Integer): TRect;
    function GetLocalSpanRect(const Indices: TKvmIntegerArray; Count: Integer;
      AFullScreen: Boolean; out SpanRect: TRect): Boolean;
    function BuildDisplayLayoutFor(AView: TPaintBox; out Items: TKvmDisplayItems): Boolean;
    function MapRemoteCursorToView(AView: TPaintBox; NX,NY: Word;
      out CX,CY: Integer; out Item: TKvmDisplayItem): Boolean;
    procedure DisconnectClick(Sender: TObject);
    procedure ControlClick(Sender: TObject);
    procedure TryAutoRequestControl;
    procedure WindowDeactivated(Sender: TObject);
    procedure RefreshClick(Sender: TObject);
    procedure TextClick(Sender: TObject);
    procedure ResetLocalInputs;
    procedure ApplyDesktopState(Available: Boolean; Reason: Byte; Epoch: Cardinal);
    procedure KeyboardModeClick(Sender: TObject);
    function OutgoingInputPacketValid(const Payload: RawByteString): Boolean;
    procedure TransmitPacket(const Payload: RawByteString);
    procedure DrainInputs;
    procedure StopVideoWorker;
    procedure DecodeReply(const Payload: RawByteString);
    procedure PresentSnapshot(const Snapshot: TKvmPresentation);
    procedure InvalidateCursor(X,Y: Word; AVisible: Boolean);
    procedure InvalidateCursorInView(AView: TPaintBox; X,Y: Word; AVisible: Boolean);
    procedure SyncViewCursor;
    procedure RecordLocalMouseEcho(X,Y: Word);
    function CursorMoveWasLocalEcho(X,Y: Word; NowTick: QWord): Boolean;
    procedure HideRemoteCursorOverlay;
    procedure InvalidateDamage(const Damage: TRect);
    procedure InvalidateDamageInView(AView: TPaintBox; const Damage: TRect);
    procedure IncomingFrame(Sender: TWebSocketProcess;
      const Frame: TWebSocketFrame);
    procedure PollTimer(Sender: TObject);
    procedure PaintView(Sender: TObject);
    procedure ViewMouseMove(Sender: TObject; Shift: TShiftState;
      X, Y: Integer);
    procedure ViewMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure ViewMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure ViewMouseWheel(Sender: TObject; Shift: TShiftState;
      WheelDelta: Integer; MousePos: TPoint; var Handled: Boolean);
    procedure RemoteUTF8KeyPress(Sender: TObject; var UTF8Key: TUTF8Char);
    procedure RemoteKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure RemoteKeyUp(Sender: TObject; var Key: Word; Shift: TShiftState);

    procedure SendPacket(const Payload: RawByteString);
    function ControlAllowed: Boolean;
    function GetVideoRect(AView: TPaintBox): TRect;
    function ToNormalized(AView: TPaintBox; X, Y: Integer; out NX, NY: Word): Boolean;
    function MouseButtonCode(Button: TMouseButton): Byte;
    procedure SetStatus(const TextA: string);
    procedure CloseSocket;
  public
    procedure ApplyOptions(const Options: TKvmClientOptions);
    // Host-facing methods for embedding this viewer into another LCL window.
    // Call EnableEmbeddedMode before showing the viewer or connecting.
    procedure EnableEmbeddedMode;
    procedure Connect;
    procedure Disconnect;
    procedure RequestControl(AEnabled: Boolean);
    procedure RefreshDesktop;
    procedure ReleaseLocalInputs;
    function Connected: Boolean;
    function Authenticated: Boolean;
    function ControlGranted: Boolean;
    function StatusText: string;
    function ViewerLanguage: string;
    procedure SetViewerLanguage(const Code: string);
    property OnStatusChange: TNotifyEvent read FOnStatusChange write FOnStatusChange;
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

  // A lightweight native window. The owner session remains the only socket,
  // decoder, framebuffer, and input queue for all local monitor windows.
  TKvmDetachedMonitorForm = class(TForm)
  private
    FSession: TKvmViewForm;
    FMonitorIndex: Integer;
    FView: TPaintBox;
    FFullScreen: Boolean;
    FRestoreRect: TRect;
    FRestoreState: TWindowState;
    procedure WindowClosing(Sender: TObject; var CloseAction: TCloseAction);
  public
    constructor CreateMonitor(ASession: TKvmViewForm; AIndex: Integer);
    procedure ToggleFullScreen;
    procedure RefreshCaption;
    property MonitorIndex: Integer read FMonitorIndex;
    property View: TPaintBox read FView;
  end;

implementation

const
  // 12 ms cap: mouse moves are coalesced by the UI instead of discarded.
  KVM_MOUSE_INTERVAL_MS = 12;
  // Let Windows complete the activation of the next window before releasing
  // held remote inputs. Switching between LazDesk windows is not focus loss.
  KVM_FOCUS_GRACE_MS = 60;
  KVM_MOUSE_ECHO_WINDOW_MS = 800;
  KVM_MOUSE_ECHO_TOLERANCE = 64;
  // IDs are assigned to the native Control -> Send special keys menu items.
  KVM_SPECIAL_SAS = 1;
  KVM_SPECIAL_F11 = 2;
  KVM_SPECIAL_START = 3;
  KVM_SPECIAL_CTRL_ESC = 4;
  KVM_SPECIAL_ALT_TAB = 5;
  KVM_SPECIAL_TASK_MANAGER = 6;
  KVM_SPECIAL_RUN = 7;
  KVM_SPECIAL_EXPLORER = 8;
  KVM_SPECIAL_DESKTOP = 9;
  KVM_SPECIAL_LOCK = 10;
  {$IFDEF WINDOWS}
  // Local pointer mirrors the exact native cursor shape selected by the remote app.
  KVM_LOCAL_NATIVE_CURSOR: TCursor = 1001;
  {$ENDIF}

{$IFDEF WINDOWS}
// VK_RMENU is the physical right Alt key. On Windows AltGr normally also
// reports Ctrl+Alt in TShiftState; this check distinguishes it from a genuine
// left-Ctrl + left-Alt shortcut without assuming every Ctrl+Alt is AltGr.
function KvmWinGetKeyState(VKey: Integer): SmallInt; stdcall;
  external 'user32.dll' name 'GetKeyState';
function KvmWinGetKeyboardLayout(ThreadId: Cardinal): PtrUInt; stdcall;
  external 'user32.dll' name 'GetKeyboardLayout';
function KvmWinMapVirtualKeyExW(Code, MapType: Cardinal; Layout: PtrUInt): Cardinal;
  stdcall; external 'user32.dll' name 'MapVirtualKeyExW';
{$ENDIF}

function KvmIsTextShortcut(const Shift: TShiftState): Boolean;
begin
  Result := (ssMeta in Shift) or (ssCtrl in Shift) or (ssAlt in Shift);
  {$IFDEF WINDOWS}
  if (ssAlt in Shift) and (KvmWinGetKeyState($a5) < 0) then
    Result := ssMeta in Shift; // genuine right Alt / AltGr produces text
  {$ELSE}
  // Non-Windows LCL does not expose the physical right-Alt state here.
  // Keep the existing best-effort AltGr behavior on these clients.
  if (ssCtrl in Shift) and (ssAlt in Shift) then
    Result := ssMeta in Shift;
  {$ENDIF}
end;

constructor TKvmDetachedMonitorForm.CreateMonitor(ASession: TKvmViewForm;
  AIndex: Integer);
var
  R: TRect;
  LocalIndex, W, H: Integer;
begin
  inherited CreateNew(ASession,1);
  FSession:=ASession;
  FMonitorIndex:=AIndex;
  Color:=clBlack;
  KeyPreview:=True;
  OnClose:=@WindowClosing;
  OnActivate:=@ASession.SessionWindowActivated;
  OnDeactivate:=@ASession.WindowDeactivated;
  OnKeyDown:=@ASession.RemoteKeyDown;
  OnKeyUp:=@ASession.RemoteKeyUp;
  OnUTF8KeyPress:=@ASession.RemoteUTF8KeyPress;
  FView:=TPaintBox.Create(Self);
  FView.Parent:=Self;
  FView.Align:=alClient;
  FView.OnPaint:=@ASession.PaintView;
  FView.OnMouseMove:=@ASession.ViewMouseMove;
  FView.OnMouseDown:=@ASession.ViewMouseDown;
  FView.OnMouseUp:=@ASession.ViewMouseUp;
  FView.OnMouseWheel:=@ASession.ViewMouseWheel;
  OnChangeBounds:=@ASession.WindowBoundsChanged;
  OnWindowStateChange:=@ASession.WindowBoundsChanged;
  RefreshCaption;

  Position:=poDesigned;
  if (Screen<>nil) and (Screen.MonitorCount>0) then
  begin
    // Start near the corresponding local display; the user is free to move it.
    LocalIndex:=AIndex mod Screen.MonitorCount;
    R:=ASession.LocalMonitorWorkRect(LocalIndex);
    W:=Min(1000,Max(320,R.Right-R.Left-80));
    H:=Min(700,Max(240,R.Bottom-R.Top-80));
    SetBounds(R.Left+(R.Right-R.Left-W) div 2,
      R.Top+(R.Bottom-R.Top-H) div 2,W,H);
  end
  else SetBounds(100,100,900,600);
end;

procedure TKvmDetachedMonitorForm.RefreshCaption;
begin
  if (FSession=nil) or (FMonitorIndex<0) or
     (FMonitorIndex>=Length(FSession.FRemoteMonitors)) then Exit;
  Caption:='LazDesk - '+Format(rsViewerMonitorItem,
    [FMonitorIndex+1,FSession.FRemoteMonitors[FMonitorIndex].W,
     FSession.FRemoteMonitors[FMonitorIndex].H]);
end;

procedure TKvmDetachedMonitorForm.ToggleFullScreen;
var
  I, CX, CY, LocalIndex: Integer;
  R: TRect;
begin
  if not FFullScreen then
  begin
    FRestoreRect:=BoundsRect;
    FRestoreState:=WindowState;
    LocalIndex:=0;
    CX:=Left+Width div 2;
    CY:=Top+Height div 2;
    if Screen<>nil then
      for I:=0 to Screen.MonitorCount-1 do
      begin
        R:=Screen.Monitors[I].BoundsRect;
        if (CX>=R.Left) and (CX<R.Right) and
           (CY>=R.Top) and (CY<R.Bottom) then
        begin LocalIndex:=I; Break; end;
      end;
    if (Screen=nil) or (Screen.MonitorCount=0) then Exit;
    R:=Screen.Monitors[LocalIndex].BoundsRect;
    WindowState:=wsNormal;
    BorderStyle:=bsNone;
    Position:=poDesigned;
    SetBounds(R.Left,R.Top,R.Right-R.Left,R.Bottom-R.Top);
    FFullScreen:=True;
  end
  else
  begin
    WindowState:=wsNormal;
    BorderStyle:=bsSizeable;
    Position:=poDesigned;
    SetBounds(FRestoreRect.Left,FRestoreRect.Top,
      FRestoreRect.Right-FRestoreRect.Left,
      FRestoreRect.Bottom-FRestoreRect.Top);
    WindowState:=FRestoreState;
    FFullScreen:=False;
  end;
  FView.Invalidate;
end;

procedure TKvmDetachedMonitorForm.WindowClosing(Sender: TObject;
  var CloseAction: TCloseAction);
begin
  // Closing a detached monitor reattaches it. It never closes the session.
  CloseAction:=caFree;
  if FSession<>nil then FSession.DetachedWindowClosed(Self);
end;

constructor TKvmViewForm.Create(AOwner: TComponent);
var
  L: TLabel;
  Sep: TMenuItem;

  procedure AddSpecialKeyItem(const Title: string; Shortcut: PtrInt);
  var Item: TMenuItem;
  begin
    Item:=TMenuItem.Create(FMainMenu);
    Item.Caption:=Title;
    Item.Tag:=Shortcut;
    Item.OnClick:=@SpecialKeyClick;
    FMenuSpecialKeys.Add(Item);
  end;
begin
  inherited CreateNew(AOwner, 1);
  InitCriticalSection(FLock);
  FTranslations:=TKvmViewerI18n.Create;
  Caption := 'LazDesk v9 | F11: Full screen';
  Width := 1080;
  Height := 730;
  Position := poScreenCenter;
  Color := clBlack;
  KeyPreview := True;
  OnUTF8KeyPress := @RemoteUTF8KeyPress;
  OnKeyDown := @RemoteKeyDown;
  OnKeyUp := @RemoteKeyUp;
  OnDeactivate := @WindowDeactivated;
  OnActivate := @SessionWindowActivated;
  OnResize := @WindowResized;

  FBitmap := TBitmap.Create;
  FUseRawImage := GetEnvironmentVariable('LAZDESK_RAW_IMAGE') <> '0';
  {$IFDEF WINDOWS}FWinPresenter:=TKvmWinPresenter.Create;{$ENDIF}
  FStatsTick := GetTickCount64;
  FInputs := TKvmInputQueue.Create; FEnableH264:=True;
  FSocket := nil;
  FClosing := False;
  FAuthorized := False;
  FRemoteControl := False;
  FControlGranted := False;
  FLastHeartbeat := 0;
  FLastShift := [];
  FillChar(FSuppressedKeys, SizeOf(FSuppressedKeys), 0);
  FillChar(FForwardedVirtualKeys, SizeOf(FForwardedVirtualKeys), 0);
  FCursorVisible := False;
  FRemoteCursorOverlay := False;
  FRemoteLayoutW := 0; FRemoteLayoutH := 0;
  SetLength(FRemoteMonitors,0); SetLength(FRemoteMonitorSelected,0);
  SetLength(FRemoteMonitorDetached,0); SetLength(FDetachedWindows,0);
  FPreferMaximized := False;
  FFullScreenMode := False;
  FSpanningMonitors := False;
  FRestoreValid := False;
  FRestoreBounds := Rect(0,0,0,0);
  FRestoreWindowState := wsNormal;
  FMouseEchoNext := 0;
  FillChar(FMouseEchoes,SizeOf(FMouseEchoes),0);
  FKeyboardFocus := False;
  FAutoConnect := False;
  FAutoControl := False; FAutoControlPending := False;
  FEmbeddedMode := False;
  FDesktopPaused := True;
  WebSocketsMaxFrameMB := 4;

  // Native LCL menu bar (Windows window chrome / macOS Cocoa menu bar).
  FMainMenu:=TMainMenu.Create(Self);

  FFileMenu:=TMenuItem.Create(FMainMenu);
  FFileMenu.Caption:='File';
  FMainMenu.Items.Add(FFileMenu);
  FMenuConnectionSettings:=TMenuItem.Create(FMainMenu);
  FMenuConnectionSettings.Caption:='Connection settings...';
  FMenuConnectionSettings.OnClick:=@ConnectionSettingsClick; FFileMenu.Add(FMenuConnectionSettings);
  Sep:=TMenuItem.Create(FMainMenu); Sep.Caption:='-'; FFileMenu.Add(Sep);
  FMenuConnect:=TMenuItem.Create(FMainMenu);
  FMenuConnect.Caption:='Connect'; FMenuConnect.OnClick:=@ConnectClick;
  FFileMenu.Add(FMenuConnect);
  FMenuDisconnect:=TMenuItem.Create(FMainMenu);
  FMenuDisconnect.Caption:='Disconnect'; FMenuDisconnect.Enabled:=False;
  FMenuDisconnect.OnClick:=@DisconnectClick; FFileMenu.Add(FMenuDisconnect);
  Sep:=TMenuItem.Create(FMainMenu); Sep.Caption:='-'; FFileMenu.Add(Sep);
  FMenuLanguage:=TMenuItem.Create(FMainMenu);
  FMenuLanguage.Caption:='Language'; FFileMenu.Add(FMenuLanguage);
  FMenuLanguageEN:=TMenuItem.Create(FMainMenu);
  FMenuLanguageEN.Caption:='English'; FMenuLanguageEN.RadioItem:=True;
  FMenuLanguageEN.GroupIndex:=42; FMenuLanguageEN.OnClick:=@LanguageMenuClick;
  FMenuLanguage.Add(FMenuLanguageEN);
  FMenuLanguageFR:=TMenuItem.Create(FMainMenu);
  FMenuLanguageFR.Caption:='Français'; FMenuLanguageFR.RadioItem:=True;
  FMenuLanguageFR.GroupIndex:=42; FMenuLanguageFR.OnClick:=@LanguageMenuClick;
  FMenuLanguage.Add(FMenuLanguageFR);
  Sep:=TMenuItem.Create(FMainMenu); Sep.Caption:='-'; FFileMenu.Add(Sep);
  FMenuQuit:=TMenuItem.Create(FMainMenu);
  FMenuQuit.Caption:='Exit'; FMenuQuit.OnClick:=@QuitClick; FFileMenu.Add(FMenuQuit);

  FViewMenu:=TMenuItem.Create(FMainMenu);
  FViewMenu.Caption:='View'; FMainMenu.Items.Add(FViewMenu);
  FMenuMonitors:=TMenuItem.Create(FMainMenu);
  FMenuMonitors.Caption:='Monitors'; FMenuMonitors.Enabled:=False;
  FViewMenu.Add(FMenuMonitors);
  FMenuRefresh:=TMenuItem.Create(FMainMenu);
  FMenuRefresh.Caption:='Refresh'; FMenuRefresh.Enabled:=False;
  FMenuRefresh.OnClick:=@RefreshClick; FViewMenu.Add(FMenuRefresh);
  Sep:=TMenuItem.Create(FMainMenu); Sep.Caption:='-'; FViewMenu.Add(Sep);
  FMenuFullscreen:=TMenuItem.Create(FMainMenu);
  FMenuFullscreen.Caption:='Full screen'+#9+'F11';
  FMenuFullscreen.OnClick:=@FullScreenMenuClick; FViewMenu.Add(FMenuFullscreen);

  FControlMenu:=TMenuItem.Create(FMainMenu);
  FControlMenu.Caption:='Control'; FMainMenu.Items.Add(FControlMenu);
  FMenuControl:=TMenuItem.Create(FMainMenu);
  FMenuControl.Caption:='Take control';
  FMenuControl.OnClick:=@ControlMenuClick; FControlMenu.Add(FMenuControl);
  FMenuKeyboardMode:=TMenuItem.Create(FMainMenu);
  FMenuKeyboardMode.Caption:='Keyboard mode'; FControlMenu.Add(FMenuKeyboardMode);
  FMenuUnicodeKeys:=TMenuItem.Create(FMainMenu);
  FMenuUnicodeKeys.Caption:='Automatic: Unicode text + shortcuts';
  FMenuUnicodeKeys.RadioItem:=True; FMenuUnicodeKeys.GroupIndex:=41;
  FMenuUnicodeKeys.OnClick:=@KeyboardMenuClick; FMenuKeyboardMode.Add(FMenuUnicodeKeys);
  FMenuRemoteKeys:=TMenuItem.Create(FMainMenu);
  FMenuRemoteKeys.Caption:='Physical keys: remote layout';
  FMenuRemoteKeys.RadioItem:=True; FMenuRemoteKeys.GroupIndex:=41;
  FMenuRemoteKeys.OnClick:=@KeyboardMenuClick; FMenuKeyboardMode.Add(FMenuRemoteKeys);
  FMenuText:=TMenuItem.Create(FMainMenu);
  FMenuText.Caption:='Type / paste Unicode text...'; FMenuText.Enabled:=False;
  FMenuText.OnClick:=@TextClick; FControlMenu.Add(FMenuText);
  FMenuSpecialKeys:=TMenuItem.Create(FMainMenu);
  FMenuSpecialKeys.Caption:='Send special keys';
  FMenuSpecialKeys.Enabled:=False;
  FControlMenu.Add(FMenuSpecialKeys);
  AddSpecialKeyItem('Ctrl+Alt+Del (Windows)',KVM_SPECIAL_SAS);
  Sep:=TMenuItem.Create(FMainMenu); Sep.Caption:='-'; FMenuSpecialKeys.Add(Sep);
  AddSpecialKeyItem('F11 (remote)',KVM_SPECIAL_F11);
  AddSpecialKeyItem('Windows key (Start)',KVM_SPECIAL_START);
  AddSpecialKeyItem('Ctrl+Esc (Start)',KVM_SPECIAL_CTRL_ESC);
  Sep:=TMenuItem.Create(FMainMenu); Sep.Caption:='-'; FMenuSpecialKeys.Add(Sep);
  AddSpecialKeyItem('Alt+Tab (switch window)',KVM_SPECIAL_ALT_TAB);
  AddSpecialKeyItem('Ctrl+Shift+Esc (Task Manager)',KVM_SPECIAL_TASK_MANAGER);
  AddSpecialKeyItem('Win+R (Run)',KVM_SPECIAL_RUN);
  AddSpecialKeyItem('Win+E (Explorer)',KVM_SPECIAL_EXPLORER);
  AddSpecialKeyItem('Win+D (desktop)',KVM_SPECIAL_DESKTOP);
  AddSpecialKeyItem('Win+L (lock remote session)',KVM_SPECIAL_LOCK);
  Sep:=TMenuItem.Create(FMainMenu); Sep.Caption:='-'; FControlMenu.Add(Sep);
  FMenuClipboard:=TMenuItem.Create(FMainMenu);
  FMenuClipboard.Caption:='Clipboard'; FControlMenu.Add(FMenuClipboard);
  FMenuClipToRemote:=TMenuItem.Create(FMainMenu);
  FMenuClipToRemote.Caption:='My clipboard -> remote';
  FMenuClipToRemote.OnClick:=@ClipboardMenuClick; FMenuClipboard.Add(FMenuClipToRemote);
  FMenuClipFromRemote:=TMenuItem.Create(FMainMenu);
  FMenuClipFromRemote.Caption:='Remote -> my clipboard';
  FMenuClipFromRemote.OnClick:=@ClipboardMenuClick; FMenuClipboard.Add(FMenuClipFromRemote);
  RebuildMonitorMenu;
  // Assign only after the full hierarchy exists: Cocoa builds its native
  // application menu from the form's populated TMainMenu.
  Menu:=FMainMenu;

  FTop := TPanel.Create(Self);
  FTop.Parent := Self;
  // The panel must NOT change the remote desktop geometry.
  // alTop would shrink the desktop area instead of overlaying controls.
  FTop.Align := alNone;
  FTop.SetBounds(0, 0, 1020, 186);
  FTop.BevelOuter := bvNone;
  FTop.Color := clBtnFace;
  FTop.Visible := False;

  L := TLabel.Create(Self);
  L.Parent := FTop;
  L.SetBounds(12, 6, 95, 17);
  L.Caption := 'Host / IP'; FLabelHost:=L;

  FHost := TEdit.Create(Self);
  FHost.Parent := FTop;
  FHost.SetBounds(12, 25, 170, 26);
  FHost.Text := '127.0.0.1';

  L := TLabel.Create(Self);
  L.Parent := FTop;
  L.SetBounds(194, 6, 70, 17);
  L.Caption := 'Port'; FLabelPort:=L;

  FPort := TEdit.Create(Self);
  FPort.Parent := FTop;
  FPort.SetBounds(194, 25, 65, 26);
  FPort.Text := '7900';

  L := TLabel.Create(Self);
  L.Parent := FTop;
  L.SetBounds(271, 6, 140, 17);
  L.Caption := 'Connection token'; FLabelToken:=L;

  FToken := TEdit.Create(Self);
  FToken.Parent := FTop;
  FToken.SetBounds(271, 25, 220, 26);
  FToken.PasswordChar := '*';

  FTls := TCheckBox.Create(Self);
  FTls.Parent := FTop;
  FTls.SetBounds(735, 6, 125, 18);
  FTls.Caption := 'WSS / TLS';
  FTls.Checked := False;

  FConnect := TButton.Create(Self);
  FConnect.Parent := FTop;
  FConnect.SetBounds(503, 23, 102, 29);
  FConnect.Caption := 'Connect';
  FConnect.OnClick := @ConnectClick;

  FDisconnect := TButton.Create(Self);
  FDisconnect.Parent := FTop;
  FDisconnect.SetBounds(613, 23, 110, 29);
  FDisconnect.Caption := 'Disconnect';
  FDisconnect.Enabled := False;
  FDisconnect.OnClick := @DisconnectClick;

  FControl := TCheckBox.Create(Self);
  FControl.Parent := FTop;
  FControl.SetBounds(735, 28, 240, 24);
  FControl.Caption := 'Take control';
  FControl.Enabled := False;
  FControl.Checked := False;

  FStatus := TLabel.Create(Self);
  FStatus.Parent := FTop;
  FStatus.SetBounds(12, 66, 730, 19);
  FStatus.Caption := 'Disconnected | fit to window';

  FRefresh := TButton.Create(Self);
  FRefresh.Parent := FTop;
  FRefresh.SetBounds(894, 61, 120, 28);
  FRefresh.Caption := 'Refresh';
  FRefresh.Enabled := False;
  FRefresh.OnClick := @RefreshClick;

  FText := TButton.Create(Self);
  FText.Parent := FTop; FText.SetBounds(756,61,130,28);
  FText.Caption := 'Text / IME'; FText.Enabled := False;
  FText.OnClick := @TextClick;

  FRemoteKeys:=TCheckBox.Create(Self);
  FRemoteKeys.Parent:=FTop; FRemoteKeys.SetBounds(12,96,600,22);
  FRemoteKeys.Caption:='Physical key mode (otherwise automatic Unicode)';

  FClipToRemote:=TCheckBox.Create(Self);
  FClipToRemote.Parent:=FTop; FClipToRemote.SetBounds(12,126,470,24);
  FClipToRemote.Caption:='My clipboard -> remote';
  FClipToRemote.Checked:=False; FClipToRemote.Enabled:=False;
  FClipToRemote.Hint:='Sync the current text and future copies (64 KiB max). Control required.';
  FClipToRemote.ShowHint:=True;
  FClipFromRemote:=TCheckBox.Create(Self);
  FClipFromRemote.Parent:=FTop; FClipFromRemote.SetBounds(510,126,490,24);
  FClipFromRemote.Caption:='Remote -> my clipboard';
  FClipFromRemote.Checked:=False; FClipFromRemote.Enabled:=False;
  FClipFromRemote.Hint:='Allow the remote desktop to replace my text clipboard. Control required.';
  FClipFromRemote.ShowHint:=True;
  L:=TLabel.Create(Self); L.Parent:=FTop; L.SetBounds(12,156,980,20);
  L.Caption:='Clipboard: Unicode text only. Both directions are independent and reset for each connection.';
  FLabelClipboardHelp:=L;


  FView := TPaintBox.Create(Self);
  FView.Parent := Self;
  FView.Align := alClient;
  FView.Cursor := crDefault;
  FView.OnPaint := @PaintView;
  FView.OnMouseMove := @ViewMouseMove;
  FView.OnMouseDown := @ViewMouseDown;
  FView.OnMouseUp := @ViewMouseUp;
  FView.OnMouseWheel := @ViewMouseWheel;
  OnChangeBounds := @WindowBoundsChanged;
  OnWindowStateChange := @WindowBoundsChanged;

  ApplyTranslations;
  SetStatus(rsViewerStatusInitial);
  SyncMainMenu;
  ResetLocalInputs;

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 10; // react sooner to complete batches and input ACKs
  FTimer.OnTimer := @PollTimer;
  FTimer.Enabled := True;
end;

procedure TKvmViewForm.EnableEmbeddedMode;
begin
  if FSocket <> nil then
    raise Exception.Create('EnableEmbeddedMode must be called before connecting.');
  if FEmbeddedMode then Exit;
  FreeDetachedWindows;
  FEmbeddedMode := True;
  FAutoConnect := False;
  FPreferMaximized := False;
  FFullScreenMode := False;
  FSpanningMonitors := False;
  FRestoreValid := False;
  Menu := nil;
  BorderStyle := bsNone;
  Position := poDesigned;
  // The host owns the top-level window, menus and geometry.
  // Do not invoke ApplyMonitorLayout here: we may not be parented yet.
end;

procedure TKvmViewForm.Connect;
begin
  if not FClosing and (FSocket = nil) then ConnectClick(nil);
end;

procedure TKvmViewForm.Disconnect;
begin
  if not FClosing then DisconnectClick(nil);
end;

procedure TKvmViewForm.RequestControl(AEnabled: Boolean);
begin
  if FClosing or not FAuthorized then Exit;
  if AEnabled and not FControl.Enabled then Exit;
  if FControl.Checked = AEnabled then Exit;
  FControl.Checked := AEnabled;
  ControlClick(nil);
end;

procedure TKvmViewForm.RefreshDesktop;
begin
  if not FClosing then RefreshClick(nil);
end;

procedure TKvmViewForm.ReleaseLocalInputs;
begin
  if not FClosing then ReleaseInputsOnFocusLoss;
end;

function TKvmViewForm.Connected: Boolean;
begin
  Result := FSocket <> nil;
end;

function TKvmViewForm.Authenticated: Boolean;
begin
  Result := FAuthorized;
end;

function TKvmViewForm.ControlGranted: Boolean;
begin
  Result := FAuthorized and FControlGranted and not FDesktopPaused;
end;

function TKvmViewForm.StatusText: string;
begin
  Result := FStatus.Caption;
end;

function TKvmViewForm.ViewerLanguage: string;
begin
  Result:=FTranslations.Language;
end;

procedure TKvmViewForm.SetViewerLanguage(const Code: string);
var
  I: Integer;
  OtherViewer: TKvmViewForm;
begin
  // Lazarus resourcestrings are process-wide. Refresh every open LazDesk
  // viewer after switching so embedded viewers do not retain stale captions.
  FTranslations.SetLanguage(Code);
  ApplyTranslations;
  SyncMainMenu;
  for I:=0 to Screen.CustomFormCount-1 do
    if Screen.CustomForms[I] is TKvmViewForm then
    begin
      OtherViewer:=TKvmViewForm(Screen.CustomForms[I]);
      if OtherViewer=Self then Continue;
      OtherViewer.ApplyTranslations;
      OtherViewer.SyncMainMenu;
    end;
  SetStatus(rsViewerStatusLanguageChanged);
end;

procedure TKvmViewForm.ApplyOptions(const Options: TKvmClientOptions);
begin
  FHost.Text := Options.Host;
  FPort.Text := IntToStr(Options.Port);
  FToken.Text := Options.Token;
  FAutoConnect := Options.AutoConnect;
  FAutoControl := Options.AutoControl;
  FAutoControlPending := False; // A fresh session arms this after ConnectClick.
  FPreferMaximized := Options.Maximized;
  if FEmbeddedMode then FPreferMaximized := False;
  ApplyMonitorLayout;
  FTls.Checked := Options.TLS;
  FTlsCaFile := Options.TLSCA;
  FAllowInsecure:=Options.AllowInsecure; FEnableH264:=Options.H264;
  FRemoteKeys.Checked:=Options.Keyboard='remote';
  SyncMainMenu;
end;

destructor TKvmViewForm.Destroy;
begin
  FClosing := True;
  if FTimer<>nil then FTimer.Enabled:=False;
  FreeDetachedWindows;
  if FView<>nil then CloseSocket
  else begin StopClipboardWorker; StopVideoWorker; FreeAndNil(FSocket); end;
  {$IFDEF WINDOWS}FWinPresenter.Free;{$ENDIF}
  FBitmap.Free; FInputs.Free; FTranslations.Free;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TKvmViewForm.SetStatus(const TextA: string);
begin
  // Status remains readable in the title even when the menu is hidden in full screen.
  if FStatus.Caption <> TextA then
    KvmClientLog('[client-status] ' + TextA);
  Caption := 'LazDesk | ' + Copy(TextA, 1, 80) + ' | ' +
    rsViewerWindowFullscreen;
  FStatus.Caption := TextA;
  FStatus.Hint := TextA + LineEnding + rsViewerHintLog + ': ' + KvmClientLogPath;
  FStatus.ShowHint := True;
  if Assigned(FOnStatusChange) then FOnStatusChange(Self);
end;

procedure TKvmViewForm.LayoutOverlay;
begin
  // No floating panel: the entire interface lives in the menu bar.
end;

procedure TKvmViewForm.WindowResized(Sender: TObject);
begin
  LayoutOverlay;
end;

procedure TKvmViewForm.WindowBoundsChanged(Sender: TObject);
var AView: TPaintBox;
begin
  if FClosing or not SurfaceValid(FFront.Surface) then Exit;
  if not (Sender is TForm) then Exit;
  if csDestroying in TForm(Sender).ComponentState then Exit;
  if TForm(Sender).WindowState=wsMinimized then Exit;
  if Sender=Self then AView:=FView
  else if Sender is TKvmDetachedMonitorForm then
    AView:=TKvmDetachedMonitorForm(Sender).View
  else Exit;
  // A local move/restore can expose pixels without any remote image damage.
  // Repaint the existing framebuffer; never request a network snapshot here.
  if AView<>nil then AView.Invalidate;
end;

function TKvmViewForm.FusedRemoteMonitorCount: Integer;
var I: Integer;
begin
  Result:=0;
  for I:=0 to High(FRemoteMonitorSelected) do
  begin
    if not FRemoteMonitorSelected[I] then Continue;
    if I>=Length(FRemoteMonitorDetached) then Inc(Result)
    else if not FRemoteMonitorDetached[I] then Inc(Result);
  end;
end;

function TKvmViewForm.MonitorForView(AView: TPaintBox): Integer;
var I: Integer;
begin
  Result:=-1; // the main view shows every selected, still-fused monitor
  if AView=FView then Exit;
  for I:=0 to High(FDetachedWindows) do
    if (FDetachedWindows[I]<>nil) and (FDetachedWindows[I].View=AView) then
      Exit(I);
  Result:=-2; // unknown / destroyed view
end;

procedure TKvmViewForm.FreeDetachedWindows;
var I: Integer;
begin
  for I:=0 to High(FDetachedWindows) do
    if FDetachedWindows[I]<>nil then
    begin
      if GetCaptureControl=FDetachedWindows[I].View then SetCaptureControl(nil);
      FreeAndNil(FDetachedWindows[I]);
    end;
  SetLength(FDetachedWindows,0);
end;

procedure TKvmViewForm.SyncDetachedWindows;
var I: Integer; WantWindow: Boolean;
begin
  if Length(FDetachedWindows)<>Length(FRemoteMonitors) then
  begin
    FreeDetachedWindows;
    SetLength(FDetachedWindows,Length(FRemoteMonitors));
  end;
  for I:=0 to High(FRemoteMonitors) do
  begin
    WantWindow:=not FClosing and not FEmbeddedMode and FAuthorized and
      FRemoteMonitorSelected[I] and FRemoteMonitorDetached[I];
    if not WantWindow and (FDetachedWindows[I]<>nil) then
      FreeAndNil(FDetachedWindows[I])
    else if WantWindow and (FDetachedWindows[I]=nil) then
    begin
      try
        FDetachedWindows[I]:=TKvmDetachedMonitorForm.CreateMonitor(Self,I);
        FDetachedWindows[I].Show;
      except
        on E: Exception do
        begin
          // A failed native window must not make a remote monitor disappear.
          FreeAndNil(FDetachedWindows[I]);
          FRemoteMonitorDetached[I]:=False;
          KvmClientLog('[client-layout] unable to detach monitor '+
            IntToStr(I+1)+': '+E.Message);
        end;
      end;
    end
    else if WantWindow then FDetachedWindows[I].RefreshCaption;
  end;
  SyncViewCursor;
end;

procedure TKvmViewForm.DetachedWindowClosed(Detached: TKvmDetachedMonitorForm);
var I: Integer;
begin
  if FClosing then Exit;
  I:=Detached.MonitorIndex;
  if (I<0) or (I>=Length(FDetachedWindows)) or
     (FDetachedWindows[I]<>Detached) then Exit;
  // LCL owns the pending caFree; never free the form inside its OnClose.
  // Window shutdown can drop Win32 capture before OnClose reaches us.
  if FMouseButtons<>0 then ReleaseInputsOnFocusLoss;
  if GetCaptureControl=Detached.View then SetCaptureControl(nil);
  FDetachedWindows[I]:=nil;
  FRemoteMonitorDetached[I]:=False;
  HideRemoteCursorOverlay;
  UpdateMonitorSummary;
  ApplyMonitorLayout;
  InvalidateAllViews;
end;

procedure TKvmViewForm.InvalidateAllViews;
var I: Integer;
begin
  if FView<>nil then FView.Invalidate;
  for I:=0 to High(FDetachedWindows) do
    if FDetachedWindows[I]<>nil then FDetachedWindows[I].View.Invalidate;
end;

function TKvmViewForm.SessionWindowActive: Boolean;
var I: Integer; ActiveWindow: TCustomForm;
begin
  Result:=False;
  if Screen=nil then Exit;
  ActiveWindow:=Screen.ActiveCustomForm;
  if ActiveWindow=Self then Exit(True);
  for I:=0 to High(FDetachedWindows) do
    if (FDetachedWindows[I]<>nil) and (ActiveWindow=FDetachedWindows[I]) then
      Exit(True);
end;

procedure TKvmViewForm.SessionWindowActivated(Sender: TObject);
begin
  FDeactivationPending:=False;
end;

procedure TKvmViewForm.ReleaseSessionCapture;
var I: Integer; Captured: TControl;
begin
  Captured:=GetCaptureControl;
  if Captured=FView then begin SetCaptureControl(nil); Exit; end;
  for I:=0 to High(FDetachedWindows) do
    if (FDetachedWindows[I]<>nil) and
       (Captured=FDetachedWindows[I].View) then
    begin SetCaptureControl(nil); Exit; end;
end;

procedure TKvmViewForm.ResolveDragView(var AView: TPaintBox;
  var X,Y: Integer);
var
  P, Local: TPoint;
  Hit: TControl;
  Candidate: TPaintBox;
begin
  if (FMouseButtons=0) or (AView=nil) then Exit;
  P:=AView.ClientToScreen(Point(X,Y));
  // During capture, Sender is the original paintbox, not necessarily the
  // window under the pointer. Use the actual visible LCL control (including
  // native window stacking), not the order of FDetachedWindows.
  Hit:=FindControlAtPosition(P,False);
  if not (Hit is TPaintBox) then Exit;
  Candidate:=TPaintBox(Hit);
  if MonitorForView(Candidate)=-2 then Exit;
  Local:=Candidate.ScreenToClient(P);
  if (Local.X<0) or (Local.Y<0) or
     (Local.X>=Candidate.Width) or (Local.Y>=Candidate.Height) then Exit;
  AView:=Candidate;
  X:=Local.X; Y:=Local.Y;
  // Keep capture on the original view so that mouse-up is still delivered.
end;

procedure TKvmViewForm.ReleaseInputsOnFocusLoss;
begin
  FDeactivationPending:=False;
  ReleaseSessionCapture;
  // No other LazDesk window is active: release remote keys and mouse buttons.
  if FAuthorized and FControlGranted then SendPacket('Z');
  ResetLocalInputs;
end;

function TKvmViewForm.SelectedRemoteMonitorCount: Integer;
var I: Integer;
begin
  Result:=0;
  for I:=0 to High(FRemoteMonitorSelected) do
    if FRemoteMonitorSelected[I] then Inc(Result);
end;

procedure TKvmViewForm.UpdateMonitorSummary;
begin
  SyncMonitorMenu;
  SyncMainMenu;
end;

procedure TKvmViewForm.ParseMonitorLayout(const TextMsg: string);
var
  Parts: TStringList; Temp: TKvmRemoteMonitors;
  OldSelected,OldDetached: array of Boolean;
  Count,BasisW,BasisH,I,At,X,Y,W,H: Integer; Preserve: Boolean;
begin
  Parts:=TStringList.Create;
  try
    Parts.Delimiter:=' '; Parts.StrictDelimiter:=True; Parts.DelimitedText:=TextMsg;
    if (Parts.Count<4) or (Parts[0]<>'MONITOR_LAYOUT') then Exit;
    Count:=StrToIntDef(Parts[1],0);
    BasisW:=StrToIntDef(Parts[2],0); BasisH:=StrToIntDef(Parts[3],0);
    if (Count<1) or (Count>64) or (BasisW<1) or (BasisH<1) or
       (BasisW>262144) or (BasisH>262144) or (Parts.Count<>4+Count*4) then Exit;
    SetLength(Temp,Count); At:=4;
    for I:=0 to Count-1 do
    begin
      X:=StrToIntDef(Parts[At],Low(Integer)); Inc(At);
      Y:=StrToIntDef(Parts[At],Low(Integer)); Inc(At);
      W:=StrToIntDef(Parts[At],0); Inc(At);
      H:=StrToIntDef(Parts[At],0); Inc(At);
      if (X<0) or (Y<0) or (W<1) or (H<1) or
         (Int64(X)+W>BasisW) or (Int64(Y)+H>BasisH) then Exit;
      Temp[I].X:=X; Temp[I].Y:=Y; Temp[I].W:=W; Temp[I].H:=H;
    end;
    Preserve:=Length(FRemoteMonitorSelected)=Count;
    if Preserve then
    begin
      OldSelected:=Copy(FRemoteMonitorSelected,0,Count);
      OldDetached:=Copy(FRemoteMonitorDetached,0,Count);
    end;
    // Changing topology invalidates old per-monitor window indices.
    if (Length(FDetachedWindows)<>Count) and (FMouseButtons<>0) then
      ReleaseInputsOnFocusLoss;
    if Length(FDetachedWindows)<>Count then FreeDetachedWindows;
    FRemoteMonitors:=Temp; FRemoteLayoutW:=BasisW; FRemoteLayoutH:=BasisH;
    SetLength(FRemoteMonitorSelected,Count);
    SetLength(FRemoteMonitorDetached,Count);
    for I:=0 to Count-1 do
    begin
      if Preserve then
      begin
        FRemoteMonitorSelected[I]:=OldSelected[I];
        FRemoteMonitorDetached[I]:=OldDetached[I];
      end
      else
      begin
        FRemoteMonitorSelected[I]:=True;
        FRemoteMonitorDetached[I]:=False;
      end;
    end;
    if SelectedRemoteMonitorCount=0 then
      for I:=0 to Count-1 do FRemoteMonitorSelected[I]:=True;
    RebuildMonitorMenu;
    UpdateMonitorSummary;
    SyncDetachedWindows;
    ApplyMonitorLayout;
    InvalidateAllViews;
  finally
    Parts.Free;
  end;
end;

procedure TKvmViewForm.RebuildMonitorMenu;
var
  Item,Sep: TMenuItem;
  I: Integer;
begin
  if FMenuMonitors=nil then Exit;
  FMenuFusion:=nil; // any previous submenu is freed below
  while FMenuMonitors.Count>0 do FMenuMonitors.Items[0].Free;
  if Length(FRemoteMonitors)=0 then
  begin
    Item:=TMenuItem.Create(FMainMenu);
    Item.Caption:=rsViewerMonitorNone; Item.Enabled:=False;
    FMenuMonitors.Add(Item);
    FMenuMonitors.Enabled:=False;
    Exit;
  end;
  Item:=TMenuItem.Create(FMainMenu);
  Item.Caption:=rsViewerMonitorAll; Item.Tag:=-1;
  Item.OnClick:=@MonitorMenuClick; FMenuMonitors.Add(Item);
  if Length(FRemoteMonitors)>1 then
  begin
    Sep:=TMenuItem.Create(FMainMenu); Sep.Caption:='-'; Sep.Tag:=-2;
    FMenuMonitors.Add(Sep);
  end;
  for I:=0 to High(FRemoteMonitors) do
  begin
    Item:=TMenuItem.Create(FMainMenu);
    Item.Caption:=Format(rsViewerMonitorItem,
      [I+1,FRemoteMonitors[I].W,FRemoteMonitors[I].H]);
    Item.Tag:=I; Item.OnClick:=@MonitorMenuClick;
    FMenuMonitors.Add(Item);
  end;
  Sep:=TMenuItem.Create(FMainMenu); Sep.Caption:='-';
  FMenuMonitors.Add(Sep);
  FMenuFusion:=TMenuItem.Create(FMainMenu);
  FMenuFusion.Caption:=rsViewerMenuFusion;
  FMenuMonitors.Add(FMenuFusion);
  for I:=0 to High(FRemoteMonitors) do
  begin
    Item:=TMenuItem.Create(FMainMenu);
    Item.Caption:=Format(rsViewerMonitorItem,
      [I+1,FRemoteMonitors[I].W,FRemoteMonitors[I].H]);
    Item.Tag:=I; Item.OnClick:=@FusionMenuClick;
    FMenuFusion.Add(Item);
  end;
  SyncMonitorMenu;
end;

procedure TKvmViewForm.SyncMonitorMenu;
var
  I,Index: Integer; Item: TMenuItem; AllSelected: Boolean;
begin
  if FMenuMonitors=nil then Exit;
  FMenuMonitors.Enabled:=FAuthorized and (Length(FRemoteMonitors)>0);
  AllSelected:=(Length(FRemoteMonitorSelected)>0) and
    (SelectedRemoteMonitorCount=Length(FRemoteMonitorSelected));
  for I:=0 to FMenuMonitors.Count-1 do
  begin
    Item:=FMenuMonitors.Items[I];
    if (Item.Caption='-') or (Item=FMenuFusion) then Continue;
    Index:=Item.Tag;
    if Index=-1 then Item.Checked:=AllSelected
    else if (Index>=0) and (Index<Length(FRemoteMonitorSelected)) then
      Item.Checked:=FRemoteMonitorSelected[Index];
  end;
  if FMenuFusion<>nil then
  begin
    FMenuFusion.Enabled:=FAuthorized and not FEmbeddedMode and
      (Length(FRemoteMonitors)>0);
    for I:=0 to FMenuFusion.Count-1 do
    begin
      Item:=FMenuFusion.Items[I];
      Item.Enabled:=(I<Length(FRemoteMonitorSelected)) and FRemoteMonitorSelected[I];
      Item.Checked:=(I<Length(FRemoteMonitorDetached)) and not FRemoteMonitorDetached[I];
    end;
  end;
end;

procedure TKvmViewForm.FusionMenuClick(Sender: TObject);
var I: Integer;
begin
  if not (Sender is TMenuItem) or not FAuthorized or FEmbeddedMode then Exit;
  I:=TMenuItem(Sender).Tag;
  if (I<0) or (I>=Length(FRemoteMonitorDetached)) or
     not FRemoteMonitorSelected[I] then Exit;
  if FMouseButtons<>0 then ReleaseInputsOnFocusLoss
  else ReleaseSessionCapture;
  FPendingMouseMove:=False;
  FRemoteMonitorDetached[I]:=not FRemoteMonitorDetached[I];
  HideRemoteCursorOverlay;
  SyncDetachedWindows;
  UpdateMonitorSummary;
  ApplyMonitorLayout;
  InvalidateAllViews;
end;

procedure TKvmViewForm.MonitorMenuClick(Sender: TObject);
var
  Item: TMenuItem; Index,I: Integer;
begin
  if not (Sender is TMenuItem) then Exit;
  Item:=TMenuItem(Sender); Index:=Item.Tag;
  if Index=-1 then
  begin
    for I:=0 to High(FRemoteMonitorSelected) do FRemoteMonitorSelected[I]:=True;
  end
  else if (Index>=0) and (Index<Length(FRemoteMonitorSelected)) then
  begin
    if FRemoteMonitorSelected[Index] and (SelectedRemoteMonitorCount<=1) then
    begin
      SetStatus(rsViewerStatusMonitorRequired);
      SyncMonitorMenu;
      Exit;
    end;
    FRemoteMonitorSelected[Index]:=not FRemoteMonitorSelected[Index];
  end
  else Exit;
  if FMouseButtons<>0 then ReleaseInputsOnFocusLoss;
  HideRemoteCursorOverlay;
  SyncDetachedWindows;
  SyncMonitorMenu;
  ApplyMonitorLayout;
  InvalidateAllViews;
end;

procedure TKvmViewForm.ToggleFullScreen;
begin
  if FEmbeddedMode then Exit; // host owns top-level window and shortcuts
  FFullScreenMode:=not FFullScreenMode;
  SyncMainMenu;
  ApplyMonitorLayout;
  if FView<>nil then FView.Invalidate;
end;

procedure TKvmViewForm.FullScreenMenuClick(Sender: TObject);
begin
  ToggleFullScreen;
end;

procedure TKvmViewForm.ConnectionSettingsClick(Sender: TObject);
var
  Dlg: TForm; L: TLabel; HostEdit,PortEdit,TokenEdit: TEdit;
  TlsCheck: TCheckBox; OkBtn,CancelBtn: TButton;
begin
  if FSocket<>nil then Exit;
  Dlg:=TForm.CreateNew(Self,1);
  try
    Dlg.Caption:=rsViewerDialogConnectionSettings;
    Dlg.Width:=470; Dlg.Height:=270; Dlg.Position:=poOwnerFormCenter;
    Dlg.BorderStyle:=bsDialog;
    L:=TLabel.Create(Dlg); L.Parent:=Dlg; L.SetBounds(16,18,100,18); L.Caption:=rsViewerLabelHost;
    HostEdit:=TEdit.Create(Dlg); HostEdit.Parent:=Dlg; HostEdit.SetBounds(145,14,290,26); HostEdit.Text:=FHost.Text;
    L:=TLabel.Create(Dlg); L.Parent:=Dlg; L.SetBounds(16,58,100,18); L.Caption:=rsViewerLabelPort;
    PortEdit:=TEdit.Create(Dlg); PortEdit.Parent:=Dlg; PortEdit.SetBounds(145,54,100,26); PortEdit.Text:=FPort.Text;
    L:=TLabel.Create(Dlg); L.Parent:=Dlg; L.SetBounds(16,98,120,18); L.Caption:=rsViewerDialogToken;
    TokenEdit:=TEdit.Create(Dlg); TokenEdit.Parent:=Dlg; TokenEdit.SetBounds(145,94,290,26);
    TokenEdit.Text:=FToken.Text; TokenEdit.PasswordChar:='*';
    TlsCheck:=TCheckBox.Create(Dlg); TlsCheck.Parent:=Dlg; TlsCheck.SetBounds(145,134,180,24);
    TlsCheck.Caption:=rsViewerLabelTls; TlsCheck.Checked:=FTls.Checked;
    OkBtn:=TButton.Create(Dlg); OkBtn.Parent:=Dlg; OkBtn.Caption:=rsViewerDialogSave; OkBtn.ModalResult:=mrOk;
    OkBtn.SetBounds(235,188,96,30);
    CancelBtn:=TButton.Create(Dlg); CancelBtn.Parent:=Dlg; CancelBtn.Caption:=rsViewerDialogCancel; CancelBtn.ModalResult:=mrCancel;
    CancelBtn.SetBounds(339,188,96,30);
    if Dlg.ShowModal<>mrOk then Exit;
    FHost.Text:=Trim(HostEdit.Text); FPort.Text:=Trim(PortEdit.Text);
    FToken.Text:=TokenEdit.Text; FTls.Checked:=TlsCheck.Checked;
    SyncMainMenu;
  finally
    Dlg.Free;
  end;
end;

procedure TKvmViewForm.ControlMenuClick(Sender: TObject);
begin
  if not FControl.Enabled then Exit;
  FControl.Checked:=not FControl.Checked;
  ControlClick(nil);
  SyncMainMenu;
end;

procedure TKvmViewForm.KeyboardMenuClick(Sender: TObject);
begin
  if Sender=FMenuUnicodeKeys then FRemoteKeys.Checked:=False
  else if Sender=FMenuRemoteKeys then FRemoteKeys.Checked:=True
  else Exit;
  KeyboardModeClick(nil);
  SyncMainMenu;
end;

procedure TKvmViewForm.SpecialKeyClick(Sender: TObject);
var
  Shortcut, Count: Integer;
  Keys: array[0..2] of Word;
begin
  // Menu clicks do not require the remote paint box to have keyboard focus.
  // They DO require the same control permission as normal typing.
  if not (Sender is TMenuItem) or not ControlAllowed then Exit;
  Shortcut:=TMenuItem(Sender).Tag;
  if Shortcut=KVM_SPECIAL_SAS then
  begin
    // Ctrl+Alt+Del is a Windows secure attention sequence. Plain SendInput
    // keys cannot produce it; ask the server to use the native SAS API.
    SendPacket('Q');
    Exit;
  end;

  Count:=0;
  case Shortcut of
    KVM_SPECIAL_F11: begin Keys[0]:=VK_F11; Count:=1; end;
    KVM_SPECIAL_START: begin Keys[0]:=$5b; Count:=1; end; // VK_LWIN
    KVM_SPECIAL_CTRL_ESC: begin Keys[0]:=$11; Keys[1]:=$1b; Count:=2; end;
    KVM_SPECIAL_ALT_TAB: begin Keys[0]:=$12; Keys[1]:=$09; Count:=2; end;
    KVM_SPECIAL_TASK_MANAGER:
      begin Keys[0]:=$11; Keys[1]:=$10; Keys[2]:=$1b; Count:=3; end;
    KVM_SPECIAL_RUN: begin Keys[0]:=$5b; Keys[1]:=Ord('R'); Count:=2; end;
    KVM_SPECIAL_EXPLORER: begin Keys[0]:=$5b; Keys[1]:=Ord('E'); Count:=2; end;
    KVM_SPECIAL_DESKTOP: begin Keys[0]:=$5b; Keys[1]:=Ord('D'); Count:=2; end;
    KVM_SPECIAL_LOCK:
      begin
        if MessageDlg(rsViewerDialogLockWarning,mtConfirmation,
          [mbYes,mbNo],0)<>mrYes then Exit;
        if not ControlAllowed then Exit;
        // Win+L is protected by Windows and is not a reliable SendInput
        // shortcut. Ask the host process to call LockWorkStation instead.
        SendPacket('J');
        Exit;
      end;
  else Exit;
  end;

  if Count=1 then
  begin
    // Keep the existing working F11 / Windows-key behavior unchanged.
    SendPacket(MakeKey(True,Keys[0]));
    SendPacket(MakeKey(False,Keys[0]));
  end
  else if Count>1 then
    // One packet -> one SendInput call on Windows. Individual key packets
    // could interleave with other input and lose Ctrl+Esc / Alt+Tab.
    SendPacket(MakeShortcut(Slice(Keys,Count)));
end;

procedure TKvmViewForm.ClipboardMenuClick(Sender: TObject);
begin
  if Sender=FMenuClipToRemote then
  begin
    if not FClipToRemote.Enabled then Exit;
    FClipToRemote.Checked:=not FClipToRemote.Checked;
  end
  else if Sender=FMenuClipFromRemote then
  begin
    if not FClipFromRemote.Enabled then Exit;
    FClipFromRemote.Checked:=not FClipFromRemote.Checked;
  end
  else Exit;
  ClipboardClick(nil);
  SyncMainMenu;
end;

procedure TKvmViewForm.QuitClick(Sender: TObject);
begin
  Close;
end;

function TKvmViewForm.SessionStateDescription(Reason: Byte): string;
begin
  case Reason of
    1: Result:=rsViewerSessionActive;
    2: Result:=rsViewerSessionLocked;
    3: Result:=rsViewerSessionInactive;
    4: Result:=rsViewerSessionChanged;
    5: Result:=rsViewerSessionCaptureLost;
    else Result:=rsViewerSessionUnknown;
  end;
end;

procedure TKvmViewForm.LanguageMenuClick(Sender: TObject);
begin
  if Sender=FMenuLanguageEN then SetViewerLanguage('en')
  else if Sender=FMenuLanguageFR then SetViewerLanguage('fr')
  else Exit;
  FTranslations.SavePreference;
end;

procedure TKvmViewForm.ApplyTranslations;
var I: Integer; Item: TMenuItem;
begin
  // Reapply all captions when the selected language changes; shortcuts and
  // command IDs remain independent of translated display strings.
  FFileMenu.Caption:=rsViewerMenuFile;
  FMenuConnectionSettings.Caption:=rsViewerMenuConnectionSettings;
  FMenuConnect.Caption:=rsViewerMenuConnect;
  FMenuDisconnect.Caption:=rsViewerMenuDisconnect;
  FMenuQuit.Caption:=rsViewerMenuQuit;
  FMenuLanguage.Caption:=rsViewerMenuLanguage;
  FMenuLanguageEN.Caption:=rsViewerMenuLanguageEn;
  FMenuLanguageFR.Caption:=rsViewerMenuLanguageFr;
  FViewMenu.Caption:=rsViewerMenuView;
  FMenuMonitors.Caption:=rsViewerMenuMonitors;
  FMenuRefresh.Caption:=rsViewerMenuRefresh;
  FMenuFullscreen.Caption:=rsViewerMenuFullscreen+#9+'F11';
  FControlMenu.Caption:=rsViewerMenuControl;
  FMenuControl.Caption:=rsViewerMenuTakeControl;
  FMenuKeyboardMode.Caption:=rsViewerMenuKeyboardMode;
  FMenuUnicodeKeys.Caption:=rsViewerMenuKeyboardUnicode;
  FMenuRemoteKeys.Caption:=rsViewerMenuKeyboardPhysical;
  FMenuText.Caption:=rsViewerMenuText;
  FMenuSpecialKeys.Caption:=rsViewerMenuSpecialKeys;
  for I:=0 to FMenuSpecialKeys.Count-1 do
  begin
    Item:=FMenuSpecialKeys.Items[I];
    case Item.Tag of
      KVM_SPECIAL_SAS: Item.Caption:=rsViewerSpecialSas;
      KVM_SPECIAL_F11: Item.Caption:=rsViewerSpecialF11;
      KVM_SPECIAL_START: Item.Caption:=rsViewerSpecialStart;
      KVM_SPECIAL_CTRL_ESC: Item.Caption:=rsViewerSpecialCtrlEsc;
      KVM_SPECIAL_ALT_TAB: Item.Caption:=rsViewerSpecialAltTab;
      KVM_SPECIAL_TASK_MANAGER: Item.Caption:=rsViewerSpecialTaskManager;
      KVM_SPECIAL_RUN: Item.Caption:=rsViewerSpecialRun;
      KVM_SPECIAL_EXPLORER: Item.Caption:=rsViewerSpecialExplorer;
      KVM_SPECIAL_DESKTOP: Item.Caption:=rsViewerSpecialDesktop;
      KVM_SPECIAL_LOCK: Item.Caption:=rsViewerSpecialLock;
    end;
  end;
  FMenuClipboard.Caption:=rsViewerMenuClipboard;
  FMenuClipToRemote.Caption:=rsViewerMenuClipboardTo;
  FMenuClipFromRemote.Caption:=rsViewerMenuClipboardFrom;
  FLabelHost.Caption:=rsViewerLabelHost;
  FLabelPort.Caption:=rsViewerLabelPort;
  FLabelToken.Caption:=rsViewerLabelToken;
  FTls.Caption:=rsViewerLabelTls;
  FConnect.Caption:=rsViewerMenuConnect;
  FDisconnect.Caption:=rsViewerMenuDisconnect;
  FControl.Caption:=rsViewerMenuTakeControl;
  FRefresh.Caption:=rsViewerMenuRefresh;
  FText.Caption:=rsViewerLabelTextIme;
  FRemoteKeys.Caption:=rsViewerLabelKeyboardPhysical;
  FClipToRemote.Caption:=rsViewerMenuClipboardTo;
  FClipFromRemote.Caption:=rsViewerMenuClipboardFrom;
  FClipToRemote.Hint:=rsViewerHintClipboardTo;
  FClipFromRemote.Hint:=rsViewerHintClipboardFrom;
  FLabelClipboardHelp.Caption:=rsViewerLabelClipboardHelp;
  RebuildMonitorMenu;
  for I:=0 to High(FDetachedWindows) do
    if FDetachedWindows[I]<>nil then FDetachedWindows[I].RefreshCaption;
end;

procedure TKvmViewForm.SyncMainMenu;
begin
  if FMenuConnectionSettings<>nil then FMenuConnectionSettings.Enabled:=(FSocket=nil);
  if FMenuConnect<>nil then FMenuConnect.Enabled:=(FConnect<>nil) and FConnect.Enabled;
  if FMenuDisconnect<>nil then FMenuDisconnect.Enabled:=(FDisconnect<>nil) and FDisconnect.Enabled;
  if FMenuRefresh<>nil then FMenuRefresh.Enabled:=(FRefresh<>nil) and FRefresh.Enabled;
  if FMenuFullscreen<>nil then FMenuFullscreen.Checked:=FFullScreenMode;
  if FMenuLanguageEN<>nil then FMenuLanguageEN.Checked:=FTranslations.Language='en';
  if FMenuLanguageFR<>nil then FMenuLanguageFR.Checked:=FTranslations.Language='fr';
  if FMenuControl<>nil then
  begin FMenuControl.Enabled:=FControl.Enabled; FMenuControl.Checked:=FControl.Checked; end;
  if FMenuUnicodeKeys<>nil then FMenuUnicodeKeys.Checked:=not FRemoteKeys.Checked;
  if FMenuRemoteKeys<>nil then FMenuRemoteKeys.Checked:=FRemoteKeys.Checked;
  if FMenuText<>nil then FMenuText.Enabled:=FText.Enabled;
  if FMenuSpecialKeys<>nil then FMenuSpecialKeys.Enabled:=ControlAllowed;
  if FMenuClipToRemote<>nil then
  begin FMenuClipToRemote.Enabled:=FClipToRemote.Enabled; FMenuClipToRemote.Checked:=FClipToRemote.Checked; end;
  if FMenuClipFromRemote<>nil then
  begin FMenuClipFromRemote.Enabled:=FClipFromRemote.Enabled; FMenuClipFromRemote.Checked:=FClipFromRemote.Checked; end;
  if FMenuClipboard<>nil then FMenuClipboard.Enabled:=FClipToRemote.Enabled or FClipFromRemote.Enabled;
  SyncMonitorMenu;
  // Never replace the host application's menu in embedded mode.
  if FEmbeddedMode then Menu := nil
  else if FMainMenu<>nil then
  begin
    {$IFDEF DARWIN}
    // Cocoa owns one global menu bar, including during our custom F11 mode.
    // Removing the form's menu here also removes it from the macOS top bar.
    Menu:=FMainMenu;
    {$ELSE}
    if FFullScreenMode then Menu:=nil else Menu:=FMainMenu;
    {$ENDIF}
  end;
end;

procedure TKvmViewForm.GetOrderedLocalMonitors(out Indices: TKvmIntegerArray);
var I,J,T: Integer; A,B: TRect;
begin
  SetLength(Indices,0);
  if Screen=nil then Exit;
  SetLength(Indices,Screen.MonitorCount);
  for I:=0 to High(Indices) do Indices[I]:=I;
  for I:=0 to High(Indices)-1 do
    for J:=I+1 to High(Indices) do
    begin
      A:=Screen.Monitors[Indices[I]].BoundsRect;
      B:=Screen.Monitors[Indices[J]].BoundsRect;
      if (B.Left<A.Left) or ((B.Left=A.Left) and (B.Top<A.Top)) then
      begin T:=Indices[I]; Indices[I]:=Indices[J]; Indices[J]:=T; end;
    end;
end;

function TKvmViewForm.LocalMonitorWorkRect(Index: Integer): TRect;
begin
  Result:=Screen.Monitors[Index].WorkareaRect;
  {$IFDEF WINDOWS}
  Result:=KvmSafeMonitorWorkRect(Screen.Monitors[Index].BoundsRect,Result);
  {$ENDIF}
end;

function TKvmViewForm.GetLocalSpanRect(const Indices: TKvmIntegerArray; Count: Integer;
  AFullScreen: Boolean; out SpanRect: TRect): Boolean;
var
  I: Integer;
  R,WorkUnion,BoundsUnion: TRect;
  SpanW,SpanH: Integer;
begin
  Result:=False; SpanRect:=Rect(0,0,0,0);
  if (Screen=nil) or (Count<1) or (Length(Indices)<Count) then Exit;

  BoundsUnion:=Screen.Monitors[Indices[0]].BoundsRect;
  if AFullScreen then WorkUnion:=BoundsUnion
  else WorkUnion:=LocalMonitorWorkRect(Indices[0]);
  for I:=1 to Count-1 do
  begin
    R:=Screen.Monitors[Indices[I]].BoundsRect;
    BoundsUnion.Left:=Min(BoundsUnion.Left,R.Left);
    BoundsUnion.Top:=Min(BoundsUnion.Top,R.Top);
    BoundsUnion.Right:=Max(BoundsUnion.Right,R.Right);
    BoundsUnion.Bottom:=Max(BoundsUnion.Bottom,R.Bottom);
    if not AFullScreen then
    begin
      R:=LocalMonitorWorkRect(Indices[I]);
      WorkUnion.Left:=Min(WorkUnion.Left,R.Left);
      WorkUnion.Top:=Min(WorkUnion.Top,R.Top);
      WorkUnion.Right:=Max(WorkUnion.Right,R.Right);
      WorkUnion.Bottom:=Max(WorkUnion.Bottom,R.Bottom);
    end;
  end;

  if AFullScreen then
    SpanRect:=BoundsUnion
  else
  begin
    // A single top-level window is rectangular.  The union of WorkareaRect
    // values is unsafe when only one monitor owns the Windows taskbar: the
    // larger Bottom/Top from another monitor makes the window cover that
    // taskbar.  Keep the long axis spanning all selected displays, but use
    // the common safe work-area band on the short axis.
    SpanW:=BoundsUnion.Right-BoundsUnion.Left;
    SpanH:=BoundsUnion.Bottom-BoundsUnion.Top;
    if SpanW>=SpanH then
    begin
      SpanRect.Left:=WorkUnion.Left;
      SpanRect.Right:=WorkUnion.Right;
      R:=LocalMonitorWorkRect(Indices[0]);
      SpanRect.Top:=R.Top;
      SpanRect.Bottom:=R.Bottom;
      for I:=1 to Count-1 do
      begin
        R:=LocalMonitorWorkRect(Indices[I]);
        SpanRect.Top:=Max(SpanRect.Top,R.Top);
        SpanRect.Bottom:=Min(SpanRect.Bottom,R.Bottom);
      end;
      if SpanRect.Bottom<=SpanRect.Top then SpanRect:=WorkUnion;
    end
    else
    begin
      SpanRect.Top:=WorkUnion.Top;
      SpanRect.Bottom:=WorkUnion.Bottom;
      R:=LocalMonitorWorkRect(Indices[0]);
      SpanRect.Left:=R.Left;
      SpanRect.Right:=R.Right;
      for I:=1 to Count-1 do
      begin
        R:=LocalMonitorWorkRect(Indices[I]);
        SpanRect.Left:=Max(SpanRect.Left,R.Left);
        SpanRect.Right:=Min(SpanRect.Right,R.Right);
      end;
      if SpanRect.Right<=SpanRect.Left then SpanRect:=WorkUnion;
    end;
  end;
  Result:=(SpanRect.Right>SpanRect.Left) and (SpanRect.Bottom>SpanRect.Top);
end;

procedure TKvmViewForm.ApplyMonitorLayout;
var
  SpanRect,R: TRect; LocalOrder: TKvmIntegerArray;
  J,SelectedCount,SpanCount,SelectedIndex,RemoteW,RemoteH,LocalW,LocalH: Integer;
  WantSpan,FitOneToOne,WasSpecial,WantSpecial,Restored: Boolean;
  CX,CY,TargetMonitor: Integer;
  procedure SaveRestoreState;
  begin
    if FRestoreValid then Exit;
    FRestoreBounds:=BoundsRect;
    FRestoreWindowState:=WindowState;
    FRestoreValid:=True;
  end;
  procedure RestoreNormalState;
  begin
    BorderStyle:=bsSizeable;
    Position:=poDesigned;
    WindowState:=wsNormal;
    if FRestoreValid then
    begin
      SetBounds(FRestoreBounds.Left,FRestoreBounds.Top,
        FRestoreBounds.Right-FRestoreBounds.Left,FRestoreBounds.Bottom-FRestoreBounds.Top);
      if FPreferMaximized or (FRestoreWindowState=wsMaximized) then
        WindowState:=wsMaximized;
      FRestoreValid:=False;
    end
    else if FPreferMaximized then
      WindowState:=wsMaximized
    else
      WindowState:=wsNormal;
  end;
begin
  // An embedded viewer is a child control, not an independently movable
  // desktop window: render all selected remote monitors inside its own bounds.
  if FEmbeddedMode then
  begin
    FSpanningMonitors := False;
    FFullScreenMode := False;
    FRestoreValid := False;
    LayoutOverlay;
    SyncMainMenu;
    Exit;
  end;
  SelectedCount:=FusedRemoteMonitorCount;

  // Multi-monitor display is independent from fullscreen. With two or more
  // selected remote monitors, span the corresponding local work areas while
  // keeping ordinary window chrome. Fullscreen is explicit (F11 / View).
  WantSpan:=(SelectedCount>1) and (Screen<>nil) and (Screen.MonitorCount>1);
  WantSpecial:=WantSpan or FFullScreenMode;
  WasSpecial:=FSpanningMonitors or FRestoreValid;
  if WantSpecial and not WasSpecial then SaveRestoreState;

  if WantSpan then
  begin
    GetOrderedLocalMonitors(LocalOrder);
    SpanCount:=Min(SelectedCount,Length(LocalOrder));
    if SpanCount<1 then WantSpan:=False
    else
    begin
      if not GetLocalSpanRect(LocalOrder,SpanCount,FFullScreenMode,SpanRect) then
      begin
        WantSpan:=False;
        FSpanningMonitors:=False;
      end
      else
      begin
      FSpanningMonitors:=True;
      WindowState:=wsNormal;
      if FFullScreenMode then BorderStyle:=bsNone else BorderStyle:=bsSizeable;
      Position:=poDesigned;
      SetBounds(SpanRect.Left,SpanRect.Top,SpanRect.Right-SpanRect.Left,
        SpanRect.Bottom-SpanRect.Top);
      if FFullScreenMode then
        KvmClientLog(Format('[client-layout] full screen across %d local display(s) for %d remote monitor(s)',
          [SpanCount,SelectedCount]))
      else
        KvmClientLog(Format('[client-layout] window extended across %d local display(s) for %d remote monitor(s)',
          [SpanCount,SelectedCount]));
      end;
    end;
  end;

  if not WantSpan then
  begin
    FSpanningMonitors:=False;
    if FFullScreenMode and (Screen<>nil) and (Screen.MonitorCount>0) then
    begin
      SaveRestoreState;
      TargetMonitor:=0;
      CX:=Left+(Width div 2); CY:=Top+(Height div 2);
      for J:=0 to Screen.MonitorCount-1 do
      begin
        R:=Screen.Monitors[J].BoundsRect;
        if (CX>=R.Left) and (CX<R.Right) and (CY>=R.Top) and (CY<R.Bottom) then
        begin TargetMonitor:=J; Break; end;
      end;
      R:=Screen.Monitors[TargetMonitor].BoundsRect;
      WindowState:=wsNormal; BorderStyle:=bsNone; Position:=poDesigned;
      SetBounds(R.Left,R.Top,R.Right-R.Left,R.Bottom-R.Top);
      KvmClientLog(Format('[client-layout] explicit full screen on local monitor %d',[TargetMonitor+1]));
    end
    else
    begin
      Restored:=FRestoreValid;
      if Restored then RestoreNormalState
      else
      begin
        BorderStyle:=bsSizeable;
        Position:=poScreenCenter;
      end;

      FitOneToOne:=False; RemoteW:=0; RemoteH:=0;
      if FPreferMaximized and (SelectedCount=1) and (Screen<>nil) and
         (Screen.MonitorCount>0) and (Length(FRemoteMonitors)>0) then
      begin
        SelectedIndex:=-1;
        for J:=0 to High(FRemoteMonitorSelected) do
          if FRemoteMonitorSelected[J] and not FRemoteMonitorDetached[J] then
          begin SelectedIndex:=J; Break; end;
        if SelectedIndex>=0 then
        begin
          if SurfaceValid(FFront.Surface) and (FRemoteLayoutW>0) and (FRemoteLayoutH>0) then
          begin
            RemoteW:=Max(1,Integer((Int64(FRemoteMonitors[SelectedIndex].W)*FFront.Surface.Width) div FRemoteLayoutW));
            RemoteH:=Max(1,Integer((Int64(FRemoteMonitors[SelectedIndex].H)*FFront.Surface.Height) div FRemoteLayoutH));
          end
          else
          begin
            RemoteW:=FRemoteMonitors[SelectedIndex].W;
            RemoteH:=FRemoteMonitors[SelectedIndex].H;
          end;
          R:=LocalMonitorWorkRect(0);
          LocalW:=R.Right-R.Left; LocalH:=R.Bottom-R.Top;
          FitOneToOne:=(RemoteW<=LocalW) and (RemoteH<=LocalH);
        end;
      end;
      if FitOneToOne then
      begin
        WindowState:=wsNormal; BorderStyle:=bsSizeable; Position:=poScreenCenter;
        ClientWidth:=Max(640,RemoteW); ClientHeight:=Max(480,RemoteH);
        KvmClientLog(Format('[client-layout] remote monitor %dx%d displayed at 100%% without maximization',
          [RemoteW,RemoteH]));
      end
      else if not Restored then
      begin
        if FPreferMaximized then WindowState:=wsMaximized else WindowState:=wsNormal;
      end;
    end;
  end;
  LayoutOverlay;
  SyncMainMenu;
end;

function TKvmViewForm.BuildDisplayLayoutFor(AView: TPaintBox;
  out Items: TKvmDisplayItems): Boolean;
var
  Selected: TKvmIntegerArray; LocalOrder: TKvmIntegerArray;
  I,N,SrcW,SrcH,SlotW,SlotH,DestW,DestH: Integer;
  Src,Slot,Bounds,LocalBounds,RawSlot: TRect; Scale: Double; First: Boolean;
  ViewOrigin: TPoint;
  RemoteOnly: Integer;
  function SourceForRemote(Index: Integer): TRect;
  var M: TKvmRemoteMonitor;
  begin
    M:=FRemoteMonitors[Index];
    Result.Left:=Integer((Int64(M.X)*FFront.Surface.Width) div FRemoteLayoutW);
    Result.Top:=Integer((Int64(M.Y)*FFront.Surface.Height) div FRemoteLayoutH);
    Result.Right:=Integer(((Int64(M.X)+Int64(M.W))*FFront.Surface.Width+FRemoteLayoutW-1) div FRemoteLayoutW);
    Result.Bottom:=Integer(((Int64(M.Y)+Int64(M.H))*FFront.Surface.Height+FRemoteLayoutH-1) div FRemoteLayoutH);
    Result.Left:=EnsureRange(Result.Left,0,FFront.Surface.Width-1);
    Result.Top:=EnsureRange(Result.Top,0,FFront.Surface.Height-1);
    Result.Right:=EnsureRange(Result.Right,Result.Left+1,FFront.Surface.Width);
    Result.Bottom:=EnsureRange(Result.Bottom,Result.Top+1,FFront.Surface.Height);
  end;
begin
  Result:=False; SetLength(Items,0);
  if AView=nil then Exit;
  RemoteOnly:=MonitorForView(AView);
  if RemoteOnly=-2 then Exit;
  if not SurfaceValid(FFront.Surface) or (AView.Width<1) or (AView.Height<1) then Exit;
  if (Length(FRemoteMonitors)=0) or (FRemoteLayoutW<1) or (FRemoteLayoutH<1) then
  begin
    SetLength(Items,1); Items[0].RemoteIndex:=0;
    Items[0].SourceRect:=Rect(0,0,FFront.Surface.Width,FFront.Surface.Height);
    SrcW:=FFront.Surface.Width; SrcH:=FFront.Surface.Height;
    Scale:=Min(1.0,Min(AView.Width/SrcW,AView.Height/SrcH));
    DestW:=Max(1,Round(SrcW*Scale)); DestH:=Max(1,Round(SrcH*Scale));
    Items[0].DestRect:=Rect((AView.Width-DestW) div 2,(AView.Height-DestH) div 2,
      (AView.Width-DestW) div 2+DestW,(AView.Height-DestH) div 2+DestH);
    Exit(True);
  end;
  // Independent window: only its remote monitor, scaled to this window.
  // The source surface stays shared; no additional decode or transport.
  if RemoteOnly>=0 then
  begin
    if (RemoteOnly>=Length(FRemoteMonitors)) or
       not FRemoteMonitorSelected[RemoteOnly] or
       not FRemoteMonitorDetached[RemoteOnly] then Exit;
    Src:=SourceForRemote(RemoteOnly);
    SrcW:=Src.Right-Src.Left; SrcH:=Src.Bottom-Src.Top;
    Scale:=Min(AView.Width/SrcW,AView.Height/SrcH);
    DestW:=Max(1,Round(SrcW*Scale)); DestH:=Max(1,Round(SrcH*Scale));
    SetLength(Items,1);
    Items[0].RemoteIndex:=RemoteOnly;
    Items[0].SourceRect:=Src;
    Items[0].DestRect:=Rect((AView.Width-DestW) div 2,
      (AView.Height-DestH) div 2,
      (AView.Width-DestW) div 2+DestW,
      (AView.Height-DestH) div 2+DestH);
    Exit(True);
  end;
  N:=FusedRemoteMonitorCount; if N<1 then Exit;
  SetLength(Selected,N); N:=0;
  for I:=0 to High(FRemoteMonitorSelected) do
    if FRemoteMonitorSelected[I] and not FRemoteMonitorDetached[I] then
    begin Selected[N]:=I; Inc(N); end;
  SetLength(Items,N);

  // When there are enough local displays and the window spans them, map one
  // selected remote monitor to one local display. This removes holes such as
  // selecting remote 1 + 3 while omitting 2.
  GetOrderedLocalMonitors(LocalOrder);
  if FSpanningMonitors and (N<=Length(LocalOrder)) then
  begin
    // Map each monitor's real screen rectangle directly into FView client
    // coordinates. This is deliberately not a proportional remap of the whole
    // span: Windows may expose title bars, borders or an auto-hidden taskbar on
    // top of the form. Direct screen -> client mapping keeps video out of those
    // covered pixels and makes the remote bottom edge visible.
    if not GetLocalSpanRect(LocalOrder,N,FFullScreenMode,LocalBounds) then Exit;
    ViewOrigin:=AView.ClientToScreen(Point(0,0));
    for I:=0 to N-1 do
    begin
      Src:=SourceForRemote(Selected[I]);
      if FFullScreenMode then RawSlot:=Screen.Monitors[LocalOrder[I]].BoundsRect
      else
      begin
        RawSlot:=LocalMonitorWorkRect(LocalOrder[I]);
        RawSlot.Left:=Max(RawSlot.Left,LocalBounds.Left);
        RawSlot.Top:=Max(RawSlot.Top,LocalBounds.Top);
        RawSlot.Right:=Min(RawSlot.Right,LocalBounds.Right);
        RawSlot.Bottom:=Min(RawSlot.Bottom,LocalBounds.Bottom);
      end;
      Slot.Left:=EnsureRange(RawSlot.Left-ViewOrigin.X,0,AView.Width);
      Slot.Top:=EnsureRange(RawSlot.Top-ViewOrigin.Y,0,AView.Height);
      Slot.Right:=EnsureRange(RawSlot.Right-ViewOrigin.X,0,AView.Width);
      Slot.Bottom:=EnsureRange(RawSlot.Bottom-ViewOrigin.Y,0,AView.Height);
      if (Slot.Right<=Slot.Left) or (Slot.Bottom<=Slot.Top) then Exit;
      SrcW:=Src.Right-Src.Left; SrcH:=Src.Bottom-Src.Top;
      SlotW:=Max(1,Slot.Right-Slot.Left); SlotH:=Max(1,Slot.Bottom-Slot.Top);
      Scale:=Min(1.0,Min(SlotW/SrcW,SlotH/SrcH));
      DestW:=Max(1,Round(SrcW*Scale)); DestH:=Max(1,Round(SrcH*Scale));
      Items[I].RemoteIndex:=Selected[I]; Items[I].SourceRect:=Src;
      Items[I].DestRect:=Rect(Slot.Left+(SlotW-DestW) div 2,
        Slot.Top+(SlotH-DestH) div 2,
        Slot.Left+(SlotW-DestW) div 2+DestW,
        Slot.Top+(SlotH-DestH) div 2+DestH);
    end;
    Exit(True);
  end;

  // Windowed / fewer local screens: preserve the selected remote topology and
  // leave omitted monitors black. Scale down only; never enlarge above 100%.
  First:=True;
  for I:=0 to N-1 do
  begin
    Src:=SourceForRemote(Selected[I]); Items[I].RemoteIndex:=Selected[I];
    Items[I].SourceRect:=Src;
    if First then begin Bounds:=Src; First:=False; end
    else
    begin
      Bounds.Left:=Min(Bounds.Left,Src.Left); Bounds.Top:=Min(Bounds.Top,Src.Top);
      Bounds.Right:=Max(Bounds.Right,Src.Right); Bounds.Bottom:=Max(Bounds.Bottom,Src.Bottom);
    end;
  end;
  SrcW:=Bounds.Right-Bounds.Left; SrcH:=Bounds.Bottom-Bounds.Top;
  Scale:=Min(1.0,Min(AView.Width/SrcW,AView.Height/SrcH));
  DestW:=Max(1,Round(SrcW*Scale)); DestH:=Max(1,Round(SrcH*Scale));
  Slot:=Rect((AView.Width-DestW) div 2,(AView.Height-DestH) div 2,
    (AView.Width-DestW) div 2+DestW,(AView.Height-DestH) div 2+DestH);
  for I:=0 to N-1 do
  begin
    Src:=Items[I].SourceRect;
    Items[I].DestRect.Left:=Slot.Left+Round((Src.Left-Bounds.Left)*Scale);
    Items[I].DestRect.Top:=Slot.Top+Round((Src.Top-Bounds.Top)*Scale);
    Items[I].DestRect.Right:=Slot.Left+Round((Src.Right-Bounds.Left)*Scale);
    Items[I].DestRect.Bottom:=Slot.Top+Round((Src.Bottom-Bounds.Top)*Scale);
  end;
  Result:=True;
end;

function TKvmViewForm.MapRemoteCursorToView(AView: TPaintBox; NX,NY: Word; out CX,CY: Integer;
  out Item: TKvmDisplayItem): Boolean;
var Items: TKvmDisplayItems; I,SX,SY,SW,SH,DW,DH: Integer;
begin
  Result:=False; CX:=0; CY:=0; FillChar(Item,SizeOf(Item),0);
  if not BuildDisplayLayoutFor(AView,Items) then Exit;
  SX:=Integer((Int64(NX)*(FFront.Surface.Width-1)) div 65535);
  SY:=Integer((Int64(NY)*(FFront.Surface.Height-1)) div 65535);
  for I:=0 to High(Items) do
    if (SX>=Items[I].SourceRect.Left) and (SX<Items[I].SourceRect.Right) and
       (SY>=Items[I].SourceRect.Top) and (SY<Items[I].SourceRect.Bottom) then
    begin
      Item:=Items[I]; SW:=Item.SourceRect.Right-Item.SourceRect.Left;
      SH:=Item.SourceRect.Bottom-Item.SourceRect.Top;
      DW:=Item.DestRect.Right-Item.DestRect.Left; DH:=Item.DestRect.Bottom-Item.DestRect.Top;
      if (SW<1) or (SH<1) or (DW<1) or (DH<1) then Exit;
      if SW>1 then CX:=Item.DestRect.Left+Integer(((Int64(SX)-Int64(Item.SourceRect.Left))*(DW-1)) div (SW-1))
      else CX:=Item.DestRect.Left;
      if SH>1 then CY:=Item.DestRect.Top+Integer(((Int64(SY)-Int64(Item.SourceRect.Top))*(DH-1)) div (SH-1))
      else CY:=Item.DestRect.Top;
      Exit(True);
    end;
end;

procedure TKvmViewForm.StopClipboardWorker;
var Worker: TKvmClipboardClientWorker;
begin
  EnterCriticalSection(FLock);
  try Worker:=FClipboardWorker; FClipboardWorker:=nil;
  finally LeaveCriticalSection(FLock); end;
  if Worker<>nil then begin Worker.Stop; Worker.Free; end;
end;

procedure TKvmViewForm.SyncClipboardOptions;
var Allowed: Boolean; Mask: Byte;
begin
  if (FClipToRemote=nil) or (FClipFromRemote=nil) then Exit;
  Allowed:=ControlAllowed and (FClipboardWorker<>nil);
  FClipboardChanging:=True;
  try
    FClipToRemote.Enabled:=Allowed; FClipFromRemote.Enabled:=Allowed;
    if not Allowed then
    begin FClipToRemote.Checked:=False; FClipFromRemote.Checked:=False; end;
  finally FClipboardChanging:=False; end;
  Mask:=0;
  if Allowed and FClipToRemote.Checked then Mask:=Mask or KVM_CLIP_WRITE;
  if Allowed and FClipFromRemote.Checked then Mask:=Mask or KVM_CLIP_READ;
  if FClipboardWorker<>nil then FClipboardWorker.Configure(Mask,FDesktopEpoch);
  SyncMainMenu;
end;

procedure TKvmViewForm.ClipboardClick(Sender: TObject);
begin
  if FClipboardChanging then Exit;
  SyncClipboardOptions;
  if not ControlAllowed then Exit;
  SetStatus(Format(rsViewerStatusClipboardDirection,
    [BoolToStr(FClipToRemote.Checked,True),BoolToStr(FClipFromRemote.Checked,True)]));
end;

procedure TKvmViewForm.StopVideoWorker;
var Worker: TKvmVideoWorker;
begin
  // Detach before joining: IncomingFrame cannot enqueue into a freed worker.
  EnterCriticalSection(FLock);
  try Worker:=FDecoder; FDecoder:=nil;
  finally LeaveCriticalSection(FLock); end;
  if Worker<>nil then begin Worker.Stop; Worker.Free; end;
end;

procedure TKvmViewForm.DecodeReply(const Payload: RawByteString);
var Frame: TWebSocketFrame;
begin
  // Called by video/clipboard workers. CloseSocket joins BOTH before freeing
  // FSocket; mORMot2 SendFrame serializes writes with its own output lock.
  if (FSocket=nil) or (FSocket.WebSockets=nil) then Exit;
  Frame.opcode:=focBinary; Frame.content:=[]; Frame.tix:=0;
  Frame.payload:=Copy(Payload,1,Length(Payload));
  try
    if FSocket.WebSockets.SendFrame(Frame) then Exit;
  except end;
  EnterCriticalSection(FLock);
  try FWorkerFault:=True; finally LeaveCriticalSection(FLock); end;
end;

procedure TKvmViewForm.CloseSocket;
begin
  FreeDetachedWindows;
  SetLength(FRemoteMonitorDetached,0);
  FDeactivationPending:=False;
  StopClipboardWorker; // no native clipboard or send callbacks after this join
  // Best-effort release. The server also has disconnect/heartbeat cleanup.
  if FAuthorized and (FControlGranted or FControl.Checked) and (FSocket <> nil) then
    SendPacket('L');
  StopVideoWorker; // stops ACK sends before freeing the WebSocket
  // Freeing the mORMot client waits for its WebSocket processing thread.
  FreeAndNil(FSocket); FTransportFault:=False;
  if FInputs<>nil then FInputs.Reset; FDesktopEpoch:=0;
  ClearSurface(FFront.Surface);
  ClearCursorShape(FFront.CursorShape);
  FStatsTick := GetTickCount64;
  FRawImportMs:=0; FPaintMs:=0; FPaintCount:=0; FPresentCount:=0;
  FAuthorized := False;
  FRemoteControl := False;
  FControlGranted := False;
  FAutoControlPending := False;
  if GetCaptureControl = FView then SetCaptureControl(nil);
  FCursorVisible := False;
  FRemoteCursorOverlay := False;
  FRemoteLayoutW := 0; FRemoteLayoutH := 0;
  SetLength(FRemoteMonitors,0); SetLength(FRemoteMonitorSelected,0);
  RebuildMonitorMenu;
  UpdateMonitorSummary;
  if not FClosing then ApplyMonitorLayout;
  FMouseEchoNext := 0;
  FillChar(FMouseEchoes,SizeOf(FMouseEchoes),0);
  FKeyboardFocus := False;
  FControl.Checked := False;
  FControl.Enabled := False;
  FRefresh.Enabled := False;
  FText.Enabled := False;
  FDesktopPaused := True;
  SyncClipboardOptions;
  ResetLocalInputs;
  FBitmap.SetSize(0, 0);
  {$IFDEF WINDOWS}if FWinPresenter<>nil then begin FWinPresenter.Reset; FWinPresenter.ClearCursor; end;{$ENDIF}
  SyncViewCursor;
  FConnect.Enabled := True;
  FDisconnect.Enabled := False;
  FHost.Enabled := True;
  FPort.Enabled := True;
  FToken.Enabled := True;
  FTls.Enabled := True;
  EnterCriticalSection(FLock);
  try
    SetLength(FPendingTexts, 0);
    FWorkerFault:=False;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TKvmViewForm.ConnectClick(Sender: TObject);
var
  Proto: TWebSocketProtocolChat;
  Frame: TWebSocketFrame;
  PortNum: Integer;
  TLSContext: TNetTlsContext;
  TLSContextRef: PNetTlsContext;
  Capability: RawByteString;
begin
  if FSocket <> nil then Exit;
  PortNum := StrToIntDef(FPort.Text, 0);
  if (PortNum < 1) or (PortNum > 65535) or
     (Trim(FHost.Text) = '') or not ValidKvmToken(FToken.Text) then
  begin
    MessageDlg(rsViewerDialogInvalidConnection,
      mtWarning, [mbOK], 0);
    Exit;
  end;

  if not FTls.Checked and not FAllowInsecure and not KvmLoopbackHost(FHost.Text) then
  begin
    SetStatus(rsViewerStatusTlsRequired);
    Exit;
  end;
  // The legacy mORMot2 overload expects only a host, not a full ws(s) URL.
  if (Pos('/', FHost.Text)>0) or (Pos('\', FHost.Text)>0) then
  begin
    SetStatus(rsViewerStatusInvalidWs);
    Exit;
  end;
  FAutoControlPending := FAutoControl;
  SetStatus(rsViewerStatusConnecting);
  FConnect.Enabled := False;
  SyncMainMenu;
  // The installed mORMot2 exposes the host/port WebSocketsConnect overload.
  // Pass the TLS context only for WSS; it must stay alive during Connect().
  TLSContextRef := nil;
  if FTls.Checked then
  begin
    if (FTlsCaFile<>'') and not FileExists(FTlsCaFile) then
    begin
      SetStatus(Format(rsViewerStatusCaMissing,[FTlsCaFile]));
      FConnect.Enabled := True;
      SyncMainMenu;
      Exit;
    end;
    PrepareClientTls(FTlsCaFile,TLSContext);
    TLSContextRef := @TLSContext;
  end;
  try
    FDecoder:=TKvmVideoWorker.Create(FEnableH264,@DecodeReply);
    Capability:='jpeg';
    if FDecoder.H264Available then Capability:='h264';
    if FDecoder.NativeAvailable then
      KvmClientLog('[client-video] TurboJPEG on worker; ACK after CPU composition')
    else KvmClientLog('[client-video] Fallback to FCL JPEG worker (no GUI decoding)');
    Proto := TWebSocketProtocolChat.Create(KVM_SUBPROTOCOL, KVM_WS_PATH,
      @IncomingFrame);
    // mORMot2 handles Proto destruction, including on failure. The legacy
    // overload does not return the detailed HTTP upgrade error message.
    FSocket := THttpClientWebSockets.WebSocketsConnect(
      RawUtf8(FHost.Text), RawUtf8(FPort.Text), Proto,
      nil, '', KVM_WS_PATH, '', FTls.Checked, TLSContextRef);
    if FSocket = nil then
      raise Exception.Create('WebSocket connection failed (network, TLS or HTTP upgrade).');

    Frame.opcode := focText;
    Frame.content := [];
    Frame.tix := 0;
    FSocket.WebSockets.Settings^.LoopDelay := 5;
    FSocket.WebSockets.Settings^.SendDelay := 1;
    FSocket.WebSockets.Settings^.ClientAutoUpgrade := False; // require a fresh AUTH
    Frame.payload := 'AUTH ' + RawByteString(AnsiString(FToken.Text))+' '+Capability;
    if not FSocket.WebSockets.SendFrame(Frame) then
      raise Exception.Create('Could not send the token.');

    FClipboardWorker:=TKvmClipboardClientWorker.Create(@CreateClipboardBackend,@DecodeReply);
    FDisconnect.Enabled := True;
    SyncMainMenu;
    FHost.Enabled := False;
    FPort.Enabled := False;
    FToken.Enabled := False;
    FTls.Enabled := False;
    SetStatus(rsViewerStatusSocketOpen);
  except
    on E: Exception do
    begin
      CloseSocket;
      SetStatus(Format(rsViewerStatusConnectFailed,[E.Message]));
    end;
  end;
end;

procedure TKvmViewForm.DisconnectClick(Sender: TObject);
begin
  CloseSocket;
  SetStatus(rsViewerStatusDisconnected);
  FView.Invalidate;
end;

procedure TKvmViewForm.ControlClick(Sender: TObject);
begin
  SyncClipboardOptions;
  FText.Enabled := False;
  if GetCaptureControl = FView then SetCaptureControl(nil);
  ResetLocalInputs;
  if not FAuthorized or not FRemoteControl or (FDesktopPaused and FControl.Checked) then
  begin
    FControl.Checked := False;
    Exit;
  end;
  FAutoControlPending:=False; // An explicit choice supersedes startup auto-control.
  if FControl.Checked then
  begin
    FControlGranted := False;
    SendPacket('G'); // Request control permission from the SERVER.
    SetStatus(rsViewerStatusControlRequest);
  end
  else
  begin
    FControlGranted := False;
    SendPacket('L'); // Server releases all held inputs on relinquish.
    SetStatus(rsViewerStatusControlReleased);
  end;
  FControl.Enabled := FAuthorized and FRemoteControl and (not FDesktopPaused or FControl.Checked);
  SyncViewCursor;
  SyncMainMenu;
end;

procedure TKvmViewForm.TryAutoRequestControl;
var
  SavedClick: TNotifyEvent;
begin
  // Never take control on merely opening the socket, with a view-only token,
  // or while logind/the server says the desktop is locked or unavailable.
  // The server is the sole authority: 'G' is a request, not a grant.
  if not FAutoControlPending or not FAuthorized or not FRemoteControl or
     FDesktopPaused or not FControl.Enabled or
     (FSocket=nil) or (FSocket.WebSockets=nil) then Exit;
  FAutoControlPending := False; // one request per connection, no busy retry loop
  // Updating Checked from Pascal may fire OnClick on some widgetsets.
  // Suppress the event and invoke the existing request path exactly once.
  SavedClick := FControl.OnClick;
  FControl.OnClick := nil;
  try
    FControl.Checked := True;
  finally
    FControl.OnClick := SavedClick;
  end;
  ControlClick(nil);
end;

procedure TKvmViewForm.WindowDeactivated(Sender: TObject);
begin
  if FClosing then Exit;
  // The next active form may be another monitor of *this* session.
  // Defer the release to the polling timer, after Windows changes focus.
  FDeactivationPending:=True;
  FDeactivationTick:=GetTickCount64;
end;

procedure TKvmViewForm.RefreshClick(Sender: TObject);
begin
  if FAuthorized then SendPacket('R');
end;

procedure TKvmViewForm.ResetLocalInputs;
begin
  FillChar(FSuppressedKeys, SizeOf(FSuppressedKeys), 0);
  FillChar(FForwardedKeys, SizeOf(FForwardedKeys), 0);
  FillChar(FForwardedVirtualKeys, SizeOf(FForwardedVirtualKeys), 0);
  FMouseButtons := 0; FWheelRemainder := 0; FLastShift := [];
  FPendingMouseMove := False; FLastMouseTick := 0;
  FMouseEchoNext := 0; FillChar(FMouseEchoes,SizeOf(FMouseEchoes),0);
  ReleaseSessionCapture;
  FKeyboardFocus := False;
end;

procedure TKvmViewForm.ApplyDesktopState(Available: Boolean; Reason: Byte; Epoch: Cardinal);
var EpochChanged, WasPaused: Boolean; SavedClick: TNotifyEvent;
begin
  if (FDesktopPaused=(not Available)) and (FDesktopEpoch=Epoch) then Exit;
  EpochChanged:=FDesktopEpoch<>Epoch;
  WasPaused:=FDesktopPaused;
  FDesktopEpoch:=Epoch;
  FDesktopPaused := not Available;
  if not Available or EpochChanged then
  begin
    ResetLocalInputs; FControlGranted := False;
    if Reason=KVM_SESSION_CHANGED then
    begin
      // A different interactive session never inherits control intent.
      FAutoControlPending:=False;
      SavedClick:=FControl.OnClick; FControl.OnClick:=nil;
      try FControl.Checked:=False; finally FControl.OnClick:=SavedClick; end;
    end;
    // Keep the user's choice during UAC/temporary unavailability. Allow
    // opting out while paused, but no keyboard/mouse/clipboard injection.
    FControl.Enabled := FAuthorized and FRemoteControl and FControl.Checked;
    FText.Enabled := False;
    FCursorVisible := False; FRemoteCursorOverlay:=False; FBitmap.SetSize(0,0);
    ClearSurface(FFront.Surface);
    ClearCursorShape(FFront.CursorShape);
    {$IFDEF WINDOWS}if FWinPresenter<>nil then FWinPresenter.ClearCursor;{$ENDIF}
    SyncViewCursor;
    FInputs.CancelQueued;
    if Reason=KVM_SESSION_CHANGED then
      SetStatus(Format(rsViewerStatusControlRevoked,[SessionStateDescription(Reason)]))
    else if not Available then
      SetStatus(Format(rsViewerStatusControlPaused,[SessionStateDescription(Reason)]));
  end;
  if Available then
  begin
    FControl.Enabled := FAuthorized and FRemoteControl;
    SetStatus(rsViewerStatusDesktopAvailable);
    // Revalidate once after a desktop epoch change. This also works with
    // older servers that revoke control on UAC. Never resume view-only mode.
    if (WasPaused or EpochChanged) and FControl.Enabled and FControl.Checked then
      ControlClick(nil);
  end;
  SyncClipboardOptions;
  InvalidateAllViews;
end;

procedure TKvmViewForm.TextClick(Sender: TObject);
var Value: string; Packet,Utf8Bytes: RawByteString;
begin
  if not ControlAllowed then Exit;
  // Local input method performs composition in a normal LCL edit field.
  // A commit is not an IME event stream or a clipboard synchronization.
  SendPacket('Z'); ResetLocalInputs;
  Value := '';
  if not InputQuery(rsViewerDialogTextTitle,
    rsViewerDialogTextMessage,
    Value) then Exit;
  // Lazarus LCL strings are already UTF-8. Copy their bytes without an
  // intermediate AnsiString code-page conversion.
  SetLength(Utf8Bytes,Length(Value));
  if Length(Value)>0 then Move(Value[1],Utf8Bytes[1],Length(Value));
  Packet := MakeTextUtf8(Utf8Bytes);
  if Packet = '' then
    SetStatus(rsViewerStatusTextRejected)
  else if ControlAllowed then SendPacket(Packet);
end;

procedure TKvmViewForm.IncomingFrame(Sender: TWebSocketProcess;
  const Frame: TWebSocketFrame);
var N: Integer; TextMsg: string;
begin
  if FClosing then Exit;
  case Frame.opcode of
    focBinary:
      begin
        EnterCriticalSection(FLock);
        try
          if (Length(Frame.payload)>0) and (Frame.payload[1]='c') then
          begin
            if (FClipboardWorker=nil) or not FClipboardWorker.EnqueueReply(Frame.payload) then
              FWorkerFault:=True;
          end
          else if FDecoder<>nil then FDecoder.Enqueue(Frame.payload);
        finally LeaveCriticalSection(FLock); end;
      end;
    focText, focConnectionClose:
      begin
        if Frame.opcode = focConnectionClose then
        begin
          // A WebSocket close frame may carry a 16-bit status code in network order.
          // Do not attribute the closure to the server without further evidence.
          if Length(Frame.payload) >= 2 then
            TextMsg := 'CLOSED ' + IntToStr(Ord(Frame.payload[1])*256 + Ord(Frame.payload[2]))
          else
            TextMsg := 'CLOSED (no code)';
        end
        else if Length(Frame.payload) <= 512 then TextMsg := string(AnsiString(Frame.payload))
        else TextMsg := 'LOCAL PROTOCOL: text response too long (' + IntToStr(Length(Frame.payload)) + ' octets)';
        EnterCriticalSection(FLock);
        try
          N := Length(FPendingTexts);
          if N < 32 then
          begin
            SetLength(FPendingTexts, N + 1);
            FPendingTexts[N] := TextMsg;
          end
          else if Copy(TextMsg,1,6) = 'CLOSED' then
          begin
            SetLength(FPendingTexts, 1);
            FPendingTexts[0] := 'CLOSED';
          end;
        finally
          LeaveCriticalSection(FLock);
        end;
      end;
  end;
end;

procedure TKvmViewForm.RecordLocalMouseEcho(X,Y: Word);
var At: Integer;
begin
  At:=FMouseEchoNext;
  FMouseEchoes[At].X:=X;
  FMouseEchoes[At].Y:=Y;
  FMouseEchoes[At].Tick:=GetTickCount64;
  FMouseEchoNext:=(FMouseEchoNext+1) mod Length(FMouseEchoes);
end;

function TKvmViewForm.CursorMoveWasLocalEcho(X,Y: Word; NowTick: QWord): Boolean;
var I,DX,DY: Integer; T: QWord;
begin
  Result:=False;
  for I:=Low(FMouseEchoes) to High(FMouseEchoes) do
  begin
    T:=FMouseEchoes[I].Tick;
    if (T=0) or (NowTick<T) or (NowTick-T>KVM_MOUSE_ECHO_WINDOW_MS) then Continue;
    DX:=Abs(Integer(X)-Integer(FMouseEchoes[I].X));
    DY:=Abs(Integer(Y)-Integer(FMouseEchoes[I].Y));
    if (DX<=KVM_MOUSE_ECHO_TOLERANCE) and (DY<=KVM_MOUSE_ECHO_TOLERANCE) then
    begin
      // Consume the echo so a later independent movement back to the same
      // coordinate is not accidentally classified as ours.
      FMouseEchoes[I].Tick:=0;
      Exit(True);
    end;
  end;
end;

procedure TKvmViewForm.HideRemoteCursorOverlay;
begin
  if FRemoteCursorOverlay and FCursorVisible then
    InvalidateCursor(FCursorX,FCursorY,True);
  FRemoteCursorOverlay:=False;
end;

procedure TKvmViewForm.SyncViewCursor;
var I: Integer; C: TCursor;
begin
  C:=crDefault;
  {$IFDEF WINDOWS}
  if ControlAllowed and (FFront.CursorShape.Revision<>0) and
     (FWinPresenter<>nil) and
     (FWinPresenter.CursorRevision=FFront.CursorShape.Revision) and
     InstallLocalNativeCursor(KVM_LOCAL_NATIVE_CURSOR,FFront.CursorShape) then
    C:=KVM_LOCAL_NATIVE_CURSOR;
  {$ENDIF}
  if FView<>nil then FView.Cursor:=C;
  for I:=0 to High(FDetachedWindows) do
    if FDetachedWindows[I]<>nil then FDetachedWindows[I].View.Cursor:=C;
end;

procedure TKvmViewForm.InvalidateCursor(X,Y: Word; AVisible: Boolean);
var I: Integer;
begin
  InvalidateCursorInView(FView,X,Y,AVisible);
  for I:=0 to High(FDetachedWindows) do
    if FDetachedWindows[I]<>nil then
      InvalidateCursorInView(FDetachedWindows[I].View,X,Y,AVisible);
end;

procedure TKvmViewForm.InvalidateCursorInView(AView: TPaintBox;
  X,Y: Word; AVisible: Boolean);
var Area: TRect; CX,CY,CW,CH,HX,HY,DW,DH,SW,SH: Integer; Item: TKvmDisplayItem;
begin
  if not AVisible or (AView=nil) or (AView.Parent=nil) then Exit;
  if not MapRemoteCursorToView(AView,X,Y,CX,CY,Item) then Exit;
  DW:=Item.DestRect.Right-Item.DestRect.Left;
  DH:=Item.DestRect.Bottom-Item.DestRect.Top;
  SW:=Item.SourceRect.Right-Item.SourceRect.Left;
  SH:=Item.SourceRect.Bottom-Item.SourceRect.Top;
  {$IFDEF WINDOWS}
  if (FFront.CursorShape.Revision<>0) and (SW>0) and (SH>0) then
  begin
    CW:=Max(1,Integer((Int64(FFront.CursorShape.Width)*DW+SW-1) div SW));
    CH:=Max(1,Integer((Int64(FFront.CursorShape.Height)*DH+SH-1) div SH));
    HX:=Integer((Int64(FFront.CursorShape.HotX)*DW+SW div 2) div SW);
    HY:=Integer((Int64(FFront.CursorShape.HotY)*DH+SH div 2) div SH);
    Area:=Rect(Max(0,CX-HX-2),Max(0,CY-HY-2),
      Min(AView.Width,CX-HX+CW+2),Min(AView.Height,CY-HY+CH+2));
  end
  else
  {$ENDIF}
    Area:=Rect(Max(0,CX-12),Max(0,CY-12),
      Min(AView.Width,CX+13),Min(AView.Height,CY+13));
  OffsetRect(Area,AView.Left,AView.Top);
  LCLIntf.InvalidateRect(AView.Parent.Handle,@Area,False);
end;

procedure TKvmViewForm.InvalidateDamage(const Damage: TRect);
var I: Integer;
begin
  InvalidateDamageInView(FView,Damage);
  for I:=0 to High(FDetachedWindows) do
    if FDetachedWindows[I]<>nil then
      InvalidateDamageInView(FDetachedWindows[I].View,Damage);
end;

procedure TKvmViewForm.InvalidateDamageInView(AView: TPaintBox;
  const Damage: TRect);
var Items: TKvmDisplayItems; I,DW,DH,SW,SH: Integer; Hit,Area: TRect;
begin
  if (AView=nil) or (AView.Parent=nil) or not SurfaceValid(FFront.Surface) then Exit;
  if (Damage.Right<=Damage.Left) or (Damage.Bottom<=Damage.Top) then
  begin AView.Invalidate; Exit; end;
  if not BuildDisplayLayoutFor(AView,Items) then begin AView.Invalidate; Exit; end;
  for I:=0 to High(Items) do
  begin
    Hit.Left:=Max(Damage.Left,Items[I].SourceRect.Left);
    Hit.Top:=Max(Damage.Top,Items[I].SourceRect.Top);
    Hit.Right:=Min(Damage.Right,Items[I].SourceRect.Right);
    Hit.Bottom:=Min(Damage.Bottom,Items[I].SourceRect.Bottom);
    if (Hit.Right<=Hit.Left) or (Hit.Bottom<=Hit.Top) then Continue;
    SW:=Items[I].SourceRect.Right-Items[I].SourceRect.Left;
    SH:=Items[I].SourceRect.Bottom-Items[I].SourceRect.Top;
    DW:=Items[I].DestRect.Right-Items[I].DestRect.Left;
    DH:=Items[I].DestRect.Bottom-Items[I].DestRect.Top;
    if (SW<1) or (SH<1) or (DW<1) or (DH<1) then Continue;
    Area.Left:=Items[I].DestRect.Left+Integer(((Int64(Hit.Left)-Int64(Items[I].SourceRect.Left))*DW) div SW);
    Area.Top:=Items[I].DestRect.Top+Integer(((Int64(Hit.Top)-Int64(Items[I].SourceRect.Top))*DH) div SH);
    Area.Right:=Items[I].DestRect.Left+Integer(((Int64(Hit.Right)-Int64(Items[I].SourceRect.Left))*DW+SW-1) div SW);
    Area.Bottom:=Items[I].DestRect.Top+Integer(((Int64(Hit.Bottom)-Int64(Items[I].SourceRect.Top))*DH+SH-1) div SH);
    Area.Left:=Max(0,Area.Left-1); Area.Top:=Max(0,Area.Top-1);
    Area.Right:=Min(AView.Width,Area.Right+1); Area.Bottom:=Min(AView.Height,Area.Bottom+1);
    OffsetRect(Area,AView.Left,AView.Top);
    LCLIntf.InvalidateRect(AView.Parent.Handle,@Area,False);
  end;
end;

procedure TKvmViewForm.PresentSnapshot(const Snapshot: TKvmPresentation);
var Raw: TRawImage; Tick,NowTick: QWord; ImageChanged, CursorChanged, GeometryChanged,
    CursorShapeChanged, CursorPositionChanged, CursorVisibilityChanged,
    ExternalCursorMove, OldOverlayVisible, NewOverlayVisible: Boolean;
    Damage: TRect;
begin
  if not Snapshot.Available or (Snapshot.Epoch<>FDesktopEpoch) or
     FDesktopPaused or not SurfaceValid(Snapshot.Surface) then Exit;
  GeometryChanged:=(FFront.Epoch<>Snapshot.Epoch) or not SurfaceValid(FFront.Surface) or
    (FFront.Surface.Width<>Snapshot.Surface.Width) or
    (FFront.Surface.Height<>Snapshot.Surface.Height);
  ImageChanged:=(FFront.ImageRevision<>Snapshot.ImageRevision) or GeometryChanged;
  CursorShapeChanged:=FFront.CursorShape.Revision<>Snapshot.CursorShape.Revision;
  CursorVisibilityChanged:=FCursorVisible<>Snapshot.CursorVisible;
  // A hidden->visible transition is not by itself considered movement. The
  // external overlay appears only after a real position change was observed.
  CursorPositionChanged:=FCursorVisible and Snapshot.CursorVisible and
    ((FCursorX<>Snapshot.CursorX) or (FCursorY<>Snapshot.CursorY));
  CursorChanged:=CursorVisibilityChanged or CursorPositionChanged or
    (Snapshot.CursorVisible and CursorShapeChanged);
  NowTick:=GetTickCount64;
  ExternalCursorMove:=CursorPositionChanged and
    not CursorMoveWasLocalEcho(Snapshot.CursorX,Snapshot.CursorY,NowTick);

  if (FFront.Surface.Width<>Snapshot.Surface.Width) or
     (FFront.Surface.Height<>Snapshot.Surface.Height) then
    SetStatus(Format(rsViewerStatusRemoteDesktop,
      [Snapshot.Surface.Width,Snapshot.Surface.Height]));

  OldOverlayVisible:=FRemoteCursorOverlay and FCursorVisible;
  if OldOverlayVisible and CursorChanged then
    InvalidateCursor(FCursorX,FCursorY,True);

  FFront:=Snapshot;
  if GeometryChanged then ApplyMonitorLayout;
  FCursorX:=Snapshot.CursorX; FCursorY:=Snapshot.CursorY;
  FCursorVisible:=Snapshot.CursorVisible;
  {$IFDEF WINDOWS}
  if CursorShapeChanged and (FWinPresenter<>nil) then
  begin
    if FFront.CursorShape.Revision=0 then FWinPresenter.ClearCursor
    else if not FWinPresenter.UpdateCursor(FFront.CursorShape) then FWinPresenter.ClearCursor;
  end;
  {$ENDIF}

  if not FCursorVisible then
  begin
    FRemoteCursorOverlay:=False;
  end
  else if CursorPositionChanged then
  begin
    if ExternalCursorMove then
    begin
      // The server cursor moved without matching any recently transmitted
      // mouse position from this client: keep the true remote position visible
      // until this client moves/clicks again or the server hides the cursor.
      FRemoteCursorOverlay:=True;
    end
    else
    begin
      // Echo of our own injected movement: the local OS cursor is already at
      // the intended position, so painting a second remote cursor is noise.
      FRemoteCursorOverlay:=False;
    end;
  end;

  SyncViewCursor;
  NewOverlayVisible:=FRemoteCursorOverlay and FCursorVisible;
  Inc(FPresentCount);
  if not ImageChanged then
  begin
    // Cursor-only batches never reimport the framebuffer.
    if CursorChanged and NewOverlayVisible then
      InvalidateCursor(FCursorX,FCursorY,True);
    Exit;
  end;
  Damage:=FFront.Damage;
  if GeometryChanged or (Damage.Right<=Damage.Left) or (Damage.Bottom<=Damage.Top) then
    Damage:=Rect(0,0,FFront.Surface.Width,FFront.Surface.Height);
  Tick:=GetTickCount64;
  {$IFDEF WINDOWS}
  if FUseRawImage then
  begin
    if (FWinPresenter=nil) or not FWinPresenter.Update(FFront.Surface,Damage) then
      raise Exception.Create('Failed to update Windows DIB');
  end
  else
  {$ENDIF}
  begin
    Raw.Init;
    Raw.Description.Init_BPP32_B8G8R8_BIO_TTB(FFront.Surface.Width,FFront.Surface.Height);
    Raw.Data:=PByte(Pointer(FFront.Surface.Pixels));
    Raw.DataSize:=Length(FFront.Surface.Pixels);
    FBitmap.LoadFromRawImage(Raw,False);
  end;
  Inc(FRawImportMs,GetTickCount64-Tick);
  if GeometryChanged then InvalidateAllViews else InvalidateDamage(Damage);
  if CursorChanged and NewOverlayVisible then
    InvalidateCursor(FCursorX,FCursorY,True);
end;

procedure TKvmViewForm.PollTimer(Sender: TObject);
var
  TextMsgs: array of string;
  TextMsg, FatalError, ClipboardNotice: string;
  DisableClipboard: Byte;
  Events: TKvmPacketList;
  Snapshot: TKvmPresentation;
  Stats: TKvmDecodeStats;
  I: Integer;
  HasSnapshot, Available: Boolean;
  Epoch: Cardinal; Reason, InputStatus: Byte; Applied: Word;
  NowTick: QWord;
begin
  if FPolling or FClosing then Exit;
  FPolling:=True;
  try
    if FDeactivationPending then
    begin
      if SessionWindowActive then FDeactivationPending:=False
      else if GetTickCount64-FDeactivationTick>=KVM_FOCUS_GRACE_MS then
        ReleaseInputsOnFocusLoss;
    end;
    if FTransportFault then
    begin
      CloseSocket; SetStatus(rsViewerStatusSendInterrupted); Exit;
    end;
    if FAutoConnect then begin FAutoConnect:=False; ConnectClick(nil); end;
    HasSnapshot:=False; FatalError:='';
    EnterCriticalSection(FLock);
    try
      TextMsgs:=FPendingTexts; FPendingTexts:=nil;
      if FWorkerFault then FatalError:='Network communication interrupted or invalid clipboard reply';
    finally LeaveCriticalSection(FLock); end;
    if FatalError<>'' then
    begin CloseSocket; SetStatus(FatalError); Exit; end;
  for I := 0 to High(TextMsgs) do
  begin
    TextMsg := TextMsgs[I];
    if TextMsg = 'OK CTRL' then
    begin
      FAuthorized := True;
      FRemoteControl := True;
      FControl.Enabled := not FDesktopPaused;
      FRefresh.Enabled := True;
      SetStatus(rsViewerStatusConnectedControl);
      SyncMainMenu;
    end
    else if TextMsg = 'OK VIEW' then
    begin
      FAuthorized := True;
      FRemoteControl := False;
      FControl.Enabled := False;
      FRefresh.Enabled := True;
      SetStatus(rsViewerStatusConnectedView);
      SyncMainMenu;
    end
    else if TextMsg = 'CTRL GRANTED' then
    begin
      FControlGranted := not FDesktopPaused and FControl.Checked;
      FText.Enabled := ControlAllowed;
      if FControlGranted then SetStatus(rsViewerStatusControlGranted);
      SyncMainMenu;
    end
    else if TextMsg = 'CTRL BUSY' then
    begin
      FControlGranted := False;
      FText.Enabled := False;
      FControl.Checked := False;
      FControl.Enabled := FAuthorized and FRemoteControl and not FDesktopPaused;
      ResetLocalInputs;
      SetStatus(rsViewerStatusControlBusy);
      SyncMainMenu;
    end
    else if TextMsg = 'CTRL RELEASED' then
    begin
      FControlGranted := False;
      FText.Enabled := False;
      ResetLocalInputs;
      SyncMainMenu;
    end
    else if Copy(TextMsg,1,15) = 'MONITOR_LAYOUT ' then
      ParseMonitorLayout(TextMsg)
    else if TextMsg = 'SAS REQUESTED' then
      SetStatus(rsViewerStatusSasRequested)
    else if TextMsg = 'SAS UNAVAILABLE' then
      SetStatus(rsViewerStatusSasUnavailable)
    else if TextMsg = 'SAS DENIED' then
      SetStatus(rsViewerStatusSasDenied)
    else if TextMsg = 'SAS PRIVILEGES' then
      SetStatus(rsViewerStatusSasPrivileges)
    else if TextMsg = 'LOCK REQUESTED' then
      SetStatus(rsViewerStatusLockRequested)
    else if TextMsg = 'LOCK UNAVAILABLE' then
      SetStatus(rsViewerStatusLockUnavailable)
    else if TextMsg = 'LOCK FAILED' then
      SetStatus(rsViewerStatusLockFailed)
    else if TextMsg = 'LOCK DENIED' then
      SetStatus(rsViewerStatusLockDenied)
    else if TextMsg = 'ERR INPUT' then
      SetStatus(rsViewerStatusInputUnsupported)
    else if (TextMsg = 'ERR AUTH') or (TextMsg = 'ERR LIMIT') or
            (Copy(TextMsg,1,6) = 'CLOSED') or (TextMsg = 'ERR TIMEOUT') or
            (TextMsg = 'ERR PROTOCOL') or (Copy(TextMsg,1,15) = 'LOCAL PROTOCOL:') then
    begin
      // Keep the diagnostic after CloseSocket(), which resets all GUI state.
      KvmClientLog('[client-ws] ' + TextMsg);
      CloseSocket;
      if TextMsg = 'ERR AUTH' then
        SetStatus(rsViewerStatusAuthDenied)
      else if TextMsg = 'ERR LIMIT' then
        SetStatus(rsViewerStatusClientLimit)
      else if TextMsg = 'ERR TIMEOUT' then
        SetStatus(rsViewerStatusTimeout)
      else if TextMsg = 'ERR PROTOCOL' then
        SetStatus(rsViewerStatusProtocolError)
      else if Copy(TextMsg,1,15) = 'LOCAL PROTOCOL:' then
        SetStatus(Format(rsViewerStatusLocalReceive,[Copy(TextMsg,17,200)]))
      else
        SetStatus(Format(rsViewerStatusSocketClosed,[TextMsg]));
      Exit;
    end;
  end;

    SyncViewCursor;
    if not FAuthorized then Exit;
    if FDecoder<>nil then
      FDecoder.DrainUI(Events,Snapshot,HasSnapshot,FatalError);
    if FatalError<>'' then
    begin
      KvmClientLog('[client-video] worker error: '+FatalError);
      CloseSocket; SetStatus(Format(rsViewerStatusVideoError,[FatalError])); Exit;
    end;
    // Desktop transitions and input receipts are never coalesced/dropped.
    for I:=0 to High(Events) do
      case Events[I][1] of
        'D':
          if ReadDesktopState(Events[I],Available,Reason,Epoch) then
            ApplyDesktopState(Available,Reason,Epoch)
          else begin CloseSocket; SetStatus(rsViewerStatusInvalidSession); Exit; end;
        'I':
          begin
            if not FInputs.Receipt(Events[I],InputStatus,Applied) then
            begin CloseSocket; SetStatus(rsViewerStatusInvalidAck); Exit; end;
            if InputStatus=KVM_INPUT_STALE then
            begin CloseSocket; SetStatus(rsViewerStatusInputDesync); Exit; end;
            if InputStatus<>KVM_INPUT_OK then
            begin
              FInputs.CancelQueued;
              // A rejected Unicode commit is recoverable: the receipt has
              // already cleared the in-flight serial, so keep the KVM session
              // and control ownership alive.  Only a partial OS injection may
              // have changed modifier state and therefore still releases control.
              if InputStatus=KVM_INPUT_PARTIAL then
              begin TransmitPacket('Z'); ResetLocalInputs; end;
              SetStatus(Format(rsViewerStatusInputPartial,[InputStatus,Applied]));
            end;
            DrainInputs;
          end;
      end;
    TryAutoRequestControl; // AUTH and desktop state have both been processed.
    SyncClipboardOptions;
    if (FClipboardWorker<>nil) and FClipboardWorker.TakeNotice(DisableClipboard,ClipboardNotice) then
    begin
      FClipboardChanging:=True;
      try
        if (DisableClipboard and KVM_CLIP_WRITE)<>0 then FClipToRemote.Checked:=False;
        if (DisableClipboard and KVM_CLIP_READ)<>0 then FClipFromRemote.Checked:=False;
      finally FClipboardChanging:=False; end;
      SyncClipboardOptions;
      if ClipboardNotice<>'' then SetStatus(ClipboardNotice);
    end;

    if HasSnapshot then
      try PresentSnapshot(Snapshot);
      except on E: Exception do
        begin CloseSocket; SetStatus(Format(rsViewerStatusDisplayFailed,[E.Message])); Exit; end; end;
    if FPendingMouseMove and ControlAllowed and
       (GetTickCount64-FLastMouseTick>=KVM_MOUSE_INTERVAL_MS) then
    begin
      FPendingMouseMove:=False; FLastMouseTick:=GetTickCount64;
      SendPacket(MakeMouse(0,0,FPendingMouseX,FPendingMouseY));
    end;
    if FInputs.TimedOut(GetTickCount64) then
    begin CloseSocket; SetStatus(rsViewerStatusInputAckMissing); Exit; end;
    if GetTickCount64-FLastHeartbeat>=3000 then
    begin FLastHeartbeat:=GetTickCount64; SendPacket('P'); end;
    NowTick:=GetTickCount64;
    if (NowTick-FStatsTick>=5000) and (FDecoder<>nil) then
    begin
      FDecoder.TakeStats(Stats);
      KvmClientLog('[client-video] ACK/s='+
        FormatFloat('0.0',Stats.AckCount*1000.0/(NowTick-FStatsTick))+
        ' JPEG/s='+FormatFloat('0.0',Stats.JpegCount*1000.0/(NowTick-FStatsTick))+
        ' decode worker ms='+IntToStr(Int64(Stats.DecodeMs))+
        ' copie CPU ms='+IntToStr(Int64(Stats.CopyMs))+
        ' copie CPU octets='+IntToStr(Int64(Stats.CopiedBytes))+
        ' commit+ACK ms='+IntToStr(Int64(Stats.CommitMs))+
        ' import LCL ms='+IntToStr(Int64(FRawImportMs))+
        ' PaintBox ms='+IntToStr(Int64(FPaintMs))+
        ' PaintBox/s='+FormatFloat('0.0',FPaintCount*1000.0/(NowTick-FStatsTick))+
        ' presentations='+IntToStr(FPresentCount)+
        ' presentations fusionnees='+IntToStr(Int64(Stats.Coalesced))+
        ' file max octets='+IntToStr(Int64(Stats.QueueHighBytes))+
        ' TurboJPEG='+IntToStr(Int64(Stats.NativeCount))+
        ' FCL='+IntToStr(Int64(Stats.FallbackCount))+
        ' NACK='+IntToStr(Int64(Stats.NackCount)));
      FStatsTick:=NowTick; FRawImportMs:=0; FPaintMs:=0;
      FPaintCount:=0; FPresentCount:=0;
    end;
  finally FPolling:=False; end;
end;

function TKvmViewForm.GetVideoRect(AView: TPaintBox): TRect;
var Items: TKvmDisplayItems; I: Integer;
begin
  Result:=Rect(0,0,0,0);
  if not BuildDisplayLayoutFor(AView,Items) or (Length(Items)=0) then Exit;
  Result:=Items[0].DestRect;
  for I:=1 to High(Items) do
  begin
    Result.Left:=Min(Result.Left,Items[I].DestRect.Left);
    Result.Top:=Min(Result.Top,Items[I].DestRect.Top);
    Result.Right:=Max(Result.Right,Items[I].DestRect.Right);
    Result.Bottom:=Max(Result.Bottom,Items[I].DestRect.Bottom);
  end;
end;

procedure TKvmViewForm.PaintView(Sender: TObject);
var
  Items: TKvmDisplayItems; Item: TKvmDisplayItem; I,CX,CY: Integer;
  HalfSize,CursorW,CursorH,VideoW,VideoH,SourceW,SourceH: Integer;
  PaintTick: QWord;
  AView: TPaintBox;
begin
  if not (Sender is TPaintBox) then Exit;
  AView:=TPaintBox(Sender);
  AView.Canvas.Brush.Color:=clBlack;
  AView.Canvas.FillRect(AView.ClientRect);
  if (FFront.Surface.Width<1) or (FFront.Surface.Height<1) then
  begin
    AView.Canvas.Font.Color:=clWhite;
    AView.Canvas.TextOut(20,20,rsViewerViewWaiting);
    Exit;
  end;
  if not BuildDisplayLayoutFor(AView,Items) then
  begin
    if (AView=FView) and (FusedRemoteMonitorCount=0) and
       (SelectedRemoteMonitorCount>0) then
    begin
      AView.Canvas.Font.Color:=clWhite;
      AView.Canvas.TextOut(20,20,rsViewerViewAllDetached);
    end;
    Exit;
  end;
  PaintTick:=GetTickCount64;
  for I:=0 to High(Items) do
  begin
    Item:=Items[I];
    {$IFDEF WINDOWS}
    if FUseRawImage then
    begin
      if (FWinPresenter=nil) or not FWinPresenter.PaintRegion(AView.Canvas.Handle,
        Item.DestRect.Left,Item.DestRect.Top,
        Item.DestRect.Right-Item.DestRect.Left,Item.DestRect.Bottom-Item.DestRect.Top,
        Item.SourceRect.Left,Item.SourceRect.Top,
        Item.SourceRect.Right-Item.SourceRect.Left,Item.SourceRect.Bottom-Item.SourceRect.Top) then
        KvmClientLog('[client-video] Windows DIB region failed');
    end
    else
    {$ENDIF}
      AView.Canvas.CopyRect(Item.DestRect,FBitmap.Canvas,Item.SourceRect);
  end;
  Inc(FPaintMs,GetTickCount64-PaintTick); Inc(FPaintCount);
  if not FCursorVisible or not FRemoteCursorOverlay then Exit;
  if not MapRemoteCursorToView(AView,FCursorX,FCursorY,CX,CY,Item) then Exit;
  {$IFDEF WINDOWS}
  if (FWinPresenter<>nil) and (FFront.CursorShape.Revision<>0) then
  begin
    VideoW:=Item.DestRect.Right-Item.DestRect.Left;
    VideoH:=Item.DestRect.Bottom-Item.DestRect.Top;
    SourceW:=Item.SourceRect.Right-Item.SourceRect.Left;
    SourceH:=Item.SourceRect.Bottom-Item.SourceRect.Top;
    CursorW:=Max(1,Integer((Int64(FFront.CursorShape.Width)*VideoW+SourceW div 2) div SourceW));
    CursorH:=Max(1,Integer((Int64(FFront.CursorShape.Height)*VideoH+SourceH div 2) div SourceH));
    if FWinPresenter.PaintCursor(AView.Canvas.Handle,CX,CY,CursorW,CursorH) then Exit;
  end;
  {$ENDIF}
  HalfSize:=9;
  AView.Canvas.Pen.Style:=psSolid; AView.Canvas.Pen.Color:=clBlack; AView.Canvas.Pen.Width:=3;
  AView.Canvas.MoveTo(Max(Item.DestRect.Left,CX-HalfSize),CY);
  AView.Canvas.LineTo(Min(Item.DestRect.Right-1,CX+HalfSize+1),CY);
  AView.Canvas.MoveTo(CX,Max(Item.DestRect.Top,CY-HalfSize));
  AView.Canvas.LineTo(CX,Min(Item.DestRect.Bottom-1,CY+HalfSize+1));
  AView.Canvas.Pen.Color:=clYellow; AView.Canvas.Pen.Width:=1;
  AView.Canvas.MoveTo(Max(Item.DestRect.Left,CX-HalfSize),CY);
  AView.Canvas.LineTo(Min(Item.DestRect.Right-1,CX+HalfSize+1),CY);
  AView.Canvas.MoveTo(CX,Max(Item.DestRect.Top,CY-HalfSize));
  AView.Canvas.LineTo(CX,Min(Item.DestRect.Bottom-1,CY+HalfSize+1));
end;

function TKvmViewForm.ToNormalized(AView: TPaintBox; X,Y: Integer; out NX,NY: Word): Boolean;
var
  Items: TKvmDisplayItems; I,Best,PX,PY,DX,DY,SrcX,SrcY,SW,SH,DW,DH: Integer;
  Dist,BestDist: Int64;
begin
  Result:=False; NX:=0; NY:=0;
  if not BuildDisplayLayoutFor(AView,Items) then Exit;
  Best:=-1; PX:=X; PY:=Y;
  for I:=0 to High(Items) do
    if (X>=Items[I].DestRect.Left) and (X<Items[I].DestRect.Right) and
       (Y>=Items[I].DestRect.Top) and (Y<Items[I].DestRect.Bottom) then
    begin Best:=I; Break; end;
  if (Best<0) and (FMouseButtons<>0) then
  begin
    BestDist:=High(Int64);
    for I:=0 to High(Items) do
    begin
      DX:=EnsureRange(X,Items[I].DestRect.Left,Items[I].DestRect.Right-1);
      DY:=EnsureRange(Y,Items[I].DestRect.Top,Items[I].DestRect.Bottom-1);
      Dist:=(Int64(DX)-Int64(X))*(Int64(DX)-Int64(X))+
            (Int64(DY)-Int64(Y))*(Int64(DY)-Int64(Y));
      if Dist<BestDist then begin BestDist:=Dist; Best:=I; PX:=DX; PY:=DY; end;
    end;
  end;
  if Best<0 then Exit;
  SW:=Items[Best].SourceRect.Right-Items[Best].SourceRect.Left;
  SH:=Items[Best].SourceRect.Bottom-Items[Best].SourceRect.Top;
  DW:=Items[Best].DestRect.Right-Items[Best].DestRect.Left;
  DH:=Items[Best].DestRect.Bottom-Items[Best].DestRect.Top;
  if (SW<1) or (SH<1) or (DW<1) or (DH<1) then Exit;
  if DW>1 then SrcX:=Items[Best].SourceRect.Left+
    Integer(((Int64(PX)-Int64(Items[Best].DestRect.Left))*Int64(SW-1)) div Int64(DW-1))
  else SrcX:=Items[Best].SourceRect.Left;
  if DH>1 then SrcY:=Items[Best].SourceRect.Top+
    Integer(((Int64(PY)-Int64(Items[Best].DestRect.Top))*Int64(SH-1)) div Int64(DH-1))
  else SrcY:=Items[Best].SourceRect.Top;
  if FFront.Surface.Width>1 then NX:=Word((Int64(SrcX)*65535) div Int64(FFront.Surface.Width-1));
  if FFront.Surface.Height>1 then NY:=Word((Int64(SrcY)*65535) div Int64(FFront.Surface.Height-1));
  Result:=True;
end;

function TKvmViewForm.ControlAllowed: Boolean;
begin
  Result := not FDesktopPaused and FAuthorized and FRemoteControl and FControlGranted and FControl.Checked and
    (FSocket <> nil) and (FSocket.WebSockets <> nil);
end;

function TKvmViewForm.OutgoingInputPacketValid(const Payload: RawByteString): Boolean;
var
  Serial: Cardinal;
  MouseAction,Button: Byte;
  MX,MY,VKey: Word;
  Pressed: Boolean;
  Wheel: SmallInt;
  Points: TKvmCodePoints;
  Keys: TKvmShortcutKeys;
begin
  Result:=False;
  if Payload='' then Exit;
  case Payload[1] of
    'P','R','G','L','Z','Q','J': Result:=Length(Payload)=1;
    'A': Result:=ReadBatchAck(Payload,Serial);
    'N': Result:=ReadBatchNack(Payload,Serial);
    'M': Result:=ReadMouse(Payload,MouseAction,Button,MX,MY);
    'K': Result:=ReadKey(Payload,Pressed,VKey);
    'Y': Result:=ReadShortcut(Payload,Keys);
    'W': Result:=ReadWheel(Payload,Wheel);
    // Only versioned X requests may leave the local input queue.
    'X': Result:=ReadTextRequest(Payload,Serial,Points);
  end;
end;

procedure TKvmViewForm.TransmitPacket(const Payload: RawByteString);
var
  Frame: TWebSocketFrame;
  MouseAction,Button: Byte;
  MX,MY: Word;
begin
  if (Payload = '') or not FAuthorized or (FSocket = nil) or
     (FSocket.WebSockets = nil) then Exit;
  // Never let a malformed local input reach the server. In particular this
  // protects the local Unicode-text path: the server only sees a validated
  // receipt-tracked X request (local U commits never leave this process).
  if not OutgoingInputPacketValid(Payload) then
  begin
    KvmClientLog('[client-input] invalid outgoing packet blocked before WebSocket (type='+
      IntToStr(Ord(Payload[1]))+', longueur='+IntToStr(Length(Payload))+')');
    if Payload[1]='X' then FInputs.Reset;
    SetStatus(rsViewerStatusInputBlocked);
    Exit;
  end;
  Frame.opcode := focBinary;
  Frame.content := [];
  Frame.tix := 0;
  Frame.payload := Payload;
  try
    if FSocket.WebSockets.SendFrame(Frame) then
    begin
      // Record only mouse positions that really reached the socket. A cursor
      // update returning to one of these positions is an echo of this client,
      // not an independent remote pointer movement.
      if ReadMouse(Payload,MouseAction,Button,MX,MY) then RecordLocalMouseEcho(MX,MY);
    end
    else
      FTransportFault:=True;
  except
    FTransportFault:=True; // UI timer closes without recursively calling CloseSocket here.
  end;
end;

procedure TKvmViewForm.SendPacket(const Payload: RawByteString);
begin
  if (Payload='') or not FAuthorized or FTransportFault then Exit;
  if Payload[1] in ['K','M','W','U','Q','J','Y'] then
  begin
    if not ControlAllowed then Exit;
    if not FInputs.Push(Payload) then
    begin
      FInputs.CancelQueued; TransmitPacket('Z'); ResetLocalInputs;
      SetStatus(rsViewerStatusInputQueueFull); Exit;
    end;
    DrainInputs;
  end
  else begin
    if Payload[1] in ['L','Z'] then FInputs.CancelQueued;
    TransmitPacket(Payload);
  end;
end;

procedure TKvmViewForm.DrainInputs;
var Packet: RawByteString;
begin
  while not FTransportFault and ControlAllowed and FInputs.Take(GetTickCount64,Packet) do TransmitPacket(Packet);
end;

procedure TKvmViewForm.KeyboardModeClick(Sender: TObject);
begin
  if FAuthorized and FControlGranted then SendPacket('Z');
  ResetLocalInputs;
  if FRemoteKeys.Checked then
    SetStatus(rsViewerStatusKeyboardPhysical)
  else
    SetStatus(rsViewerStatusKeyboardAuto);
  SyncMainMenu;
end;

function TKvmViewForm.MouseButtonCode(Button: TMouseButton): Byte;
begin
  case Button of
    mbLeft: Result := 1;
    mbRight: Result := 2;
    mbMiddle: Result := 3;
  else
    Result := 0;
  end;
end;

procedure TKvmViewForm.ViewMouseMove(Sender: TObject; Shift: TShiftState;
  X, Y: Integer);
var
  NX, NY: Word;
  NowTicks: QWord;
  AView: TPaintBox;
begin
  if not (Sender is TPaintBox) then Exit;
  AView:=TPaintBox(Sender);
  ResolveDragView(AView,X,Y);
  // Recover if the widgetset lost mouse-up while switching native windows.
  if (Shift*[ssLeft,ssRight,ssMiddle]=[]) then
  begin
    if FMouseButtons<>0 then ReleaseInputsOnFocusLoss
    else ReleaseSessionCapture;
  end;
  if not ControlAllowed or not ToNormalized(AView, X, Y, NX, NY) then
  begin
    FPendingMouseMove:=False;
    Exit;
  end;
  HideRemoteCursorOverlay;
  // Keep the most recent position rather than dropping movements entirely.
  FPendingMouseX := NX; FPendingMouseY := NY;
  FPendingMouseMove := True;
  NowTicks := GetTickCount64;
  if (FLastMouseTick <> 0) and
     (NowTicks-FLastMouseTick < KVM_MOUSE_INTERVAL_MS) then Exit;
  FPendingMouseMove := False;
  FLastMouseTick := NowTicks;
  SendPacket(MakeMouse(0, 0, NX, NY));
end;

procedure TKvmViewForm.ViewMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  NX, NY: Word;
  AView: TPaintBox;
begin
  if not (Sender is TPaintBox) then Exit;
  AView:=TPaintBox(Sender);
  if not ControlAllowed or not ToNormalized(AView, X, Y, NX, NY) then Exit;
  HideRemoteCursorOverlay;
  if MouseButtonCode(Button) = 0 then Exit;
  FMouseButtons := FMouseButtons or (1 shl (MouseButtonCode(Button)-1));
  FKeyboardFocus := True;
  SetCaptureControl(AView);
  // The button packet contains the exact position; discard an old move.
  FPendingMouseMove := False;
  // Remove focus from login edits; keyboard events go to the form.
  if AView=FView then ActiveControl:=nil
  else if AView.Parent is TCustomForm then
    TCustomForm(AView.Parent).ActiveControl:=nil;
  SendPacket(MakeMouse(1, MouseButtonCode(Button), NX, NY));
end;

procedure TKvmViewForm.ViewMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  NX, NY: Word;
  Code: Byte;
  AView: TPaintBox;
begin
  if not (Sender is TPaintBox) then Exit;
  Code:=MouseButtonCode(Button);
  if Code=0 then Exit;
  if (FMouseButtons and (1 shl (Code-1)))=0 then
  begin
    if FMouseButtons=0 then ReleaseSessionCapture;
    Exit;
  end;
  AView:=TPaintBox(Sender);
  ResolveDragView(AView,X,Y);
  // ToNormalized already clamps an active drag to the nearest image.
  // If the image disappeared (e.g. all monitors detached), never leave
  // the remote button or native capture held merely because mapping failed.
  if not ControlAllowed or not ToNormalized(AView, X, Y, NX, NY) then
  begin
    ReleaseInputsOnFocusLoss;
    Exit;
  end;
  HideRemoteCursorOverlay;
  FPendingMouseMove := False;
  SendPacket(MakeMouse(2, Code, NX, NY));
  FMouseButtons := FMouseButtons and not (1 shl (Code-1));
  if FMouseButtons=0 then ReleaseSessionCapture;
end;

procedure TKvmViewForm.ViewMouseWheel(Sender: TObject; Shift: TShiftState;
  WheelDelta: Integer; MousePos: TPoint; var Handled: Boolean);
var
  Notches: Integer;
begin
  if not ControlAllowed then Exit;
  Inc(FWheelRemainder, EnsureRange(WheelDelta,-1440,1440));
  Notches := FWheelRemainder div 120;
  Notches := EnsureRange(Notches, -12, 12);
  Handled := True;
  if Notches = 0 then Exit;
  Dec(FWheelRemainder, Notches*120);
  SendPacket(MakeWheel(Notches));
  Handled := True;
end;

function IsPrintableVirtualKey(K: Word): Boolean;
{$IFDEF WINDOWS}
var
  Mapped: Cardinal;
{$ENDIF}
begin
  // Never suppress keys with control/navigation semantics: OnUTF8KeyPress
  // rejects their control characters, and they must reach the remote host.
  if K in [$08, $09, $0d, $1b, $2e] then Exit(False);
  {$IFDEF WINDOWS}
  // Ask the ACTUAL local Windows keyboard layout whether this VK makes a
  // character, instead of maintaining a US-only table of OEM key numbers.
  // Type=2 (MAPVK_VK_TO_CHAR); the high bit marks a dead key and must be
  // removed. Windows generates the actual shifted/AltGr text in the LCL
  // OnUTF8KeyPress callback, never from this unshifted lookup.
  Mapped := KvmWinMapVirtualKeyExW(K, 2, KvmWinGetKeyboardLayout(0)) and $7fffffff;
  if (Mapped >= 32) and (Mapped <> 127) then Exit(True);
  {$ENDIF}
  // Fallback for other LCL clients and unusual Windows keyboard drivers.
  // Includes French AZERTY VK_OEM_8 ($df), the ISO VK_OEM_102 ($e2),
  // Brazilian ABNT keys and Japanese OEM_AX ($e1).
  Result := (K = $20) or (K in [$30..$39, $41..$5a, $60..$6f,
    $ba..$c2, $db..$df, $e1..$e2]);
end;

procedure TKvmViewForm.RemoteUTF8KeyPress(Sender: TObject;
  var UTF8Key: TUTF8Char);
var
  Packet,Utf8Bytes: RawByteString;
begin
  if not ControlAllowed or not FKeyboardFocus then Exit;
  if FRemoteKeys.Checked then begin UTF8Key:=''; Exit; end;
  if (Sender=Self) and ((ActiveControl=FHost) or
     (ActiveControl=FPort) or (ActiveControl=FToken)) then Exit;
  // Shortcuts remain virtual-key events. Windows AltGr is the physical
  // right Alt key, not an arbitrary Ctrl+Alt combination.
  if KvmIsTextShortcut(FLastShift) then Exit;
  // TUTF8Char is a short string in the LCL. Copy exactly the bytes delivered
  // by the widgetset; do not pass through the process ANSI code page.
  SetLength(Utf8Bytes,Length(UTF8Key));
  if Length(UTF8Key)>0 then Move(UTF8Key[1],Utf8Bytes[1],Length(UTF8Key));
  Packet := MakeTextUtf8(Utf8Bytes);
  if Packet = '' then Exit;
  SendPacket(Packet);
  UTF8Key := '';
end;

procedure TKvmViewForm.RemoteKeyDown(Sender: TObject;
  var Key: Word; Shift: TShiftState);
var
  Shortcut: Boolean;
  ForwardKey: Word;
begin
  // F11 is reserved by the CLIENT for full screen; other function keys go to the remote host.
  if Key = VK_F11 then
  begin
    if Sender is TKvmDetachedMonitorForm then
    begin
      TKvmDetachedMonitorForm(Sender).ToggleFullScreen;
      Key:=0;
      Exit;
    end;
    if not FEmbeddedMode then
    begin
      ToggleFullScreen;
      Key := 0;
      Exit;
    end;
  end;
  FLastShift := Shift;
  if not ControlAllowed or not FKeyboardFocus then Exit;
  if (Sender=Self) and ((ActiveControl=FHost) or
     (ActiveControl=FPort) or (ActiveControl=FToken)) then Exit;
  if (Key=0) or (Key>255) then Exit;
  Shortcut := KvmIsTextShortcut(Shift);
  if not FRemoteKeys.Checked and IsPrintableVirtualKey(Key) and not Shortcut then
  begin
    FSuppressedKeys[Key] := True;
    Exit; // Wait for OnUTF8KeyPress: AZERTY, accents and Unicode.
  end;
  ForwardKey := Key;
  {$IFDEF WINDOWS}
  // Windows AltGr is *right* Alt, often reported to the LCL form as
  // generic VK_MENU ($12). Send VK_RMENU ($a5) to distinguish it from
  // genuine left Alt / Ctrl+Alt. Linux maps VK_RMENU to XKB Level3.
  // In particular, do not guess AltGr from Ctrl+Alt alone.
  if (Key in [$12,$a5]) and (KvmWinGetKeyState($a5) < 0) then
    ForwardKey := $a5;
  {$ENDIF}
  // Auto-repeat must retain the VK of the first key-down, even if the
  // widgetset reports a different modifier state during the repeat.
  if FForwardedKeys[Key] and (FForwardedVirtualKeys[Key] <> 0) then
    ForwardKey := FForwardedVirtualKeys[Key];
  FForwardedKeys[Key] := True;
  FForwardedVirtualKeys[Key] := Byte(ForwardKey);
  SendPacket(MakeKey(True, ForwardKey));
  Key := 0;
end;

procedure TKvmViewForm.RemoteKeyUp(Sender: TObject;
  var Key: Word; Shift: TShiftState);
begin
  if Key = VK_F11 then
  begin
    if (Sender is TKvmDetachedMonitorForm) or not FEmbeddedMode then
    begin
      Key := 0;
      Exit;
    end;
  end;
  FLastShift := Shift;
  if not ControlAllowed or not FKeyboardFocus then Exit;
  if (Sender=Self) and ((ActiveControl=FHost) or
     (ActiveControl=FPort) or (ActiveControl=FToken)) then Exit;
  if (Key=0) or (Key>255) then Exit;
  {$IFDEF WINDOWS}
  // Some Windows widgetsets report a generic VK_MENU key-down but a
  // VK_RMENU key-up (or vice versa). Release the actual forwarded VK.
  if (Key in [$12,$a5]) and not FForwardedKeys[Key] then
  begin
    if FForwardedKeys[$12] and (FForwardedVirtualKeys[$12]=$a5) then
      Key := $12
    else if FForwardedKeys[$a5] and (FForwardedVirtualKeys[$a5]=$a5) then
      Key := $a5;
  end;
  {$ENDIF}
  // A key first suppressed as text may later repeat as a Ctrl shortcut.
  // Always release a forwarded down, even when the suppression flag is set.
  if FForwardedKeys[Key] then
  begin
    if FForwardedVirtualKeys[Key] <> 0 then
      SendPacket(MakeKey(False, FForwardedVirtualKeys[Key]))
    else
      SendPacket(MakeKey(False, Key));
  end;
  FForwardedVirtualKeys[Key] := 0;
  FForwardedKeys[Key] := False; FSuppressedKeys[Key] := False;
  Key := 0;
end;

end.

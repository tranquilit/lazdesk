program server_gui;

{$mode objfpc}{$H+}{$B-}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, Controls, ExtCtrls, StdCtrls, ComCtrls, Spin, Dialogs,
  Classes, SysUtils, Clipbrd,
  mormot.core.base, mormot.net.tunnel,
  lazdesk.core, lazdesk.capture, lazdesk.desktop, lazdesk.desktop.worker,
  lazdesk.platform.native, lazdesk.pipeline, lazdesk.renderer.lcl,
  lazdesk.cursor, lazdesk.input, lazdesk.clipboard, lazdesk.codec,
  lazdesk.codec.jpeg, lazdesk.codec.h264, lazdesk.security,
  lazdesk.security.mormot, lazdesk.transport, lazdesk.transport.websocket,
  lazdesk.tunnel.websocket, lazdesk.session, lazdesk.recording,
  lazdesk.recording.session, lazdesk.metrics, lazdesk.serialization,
  server_gui_support;

type
  TServerGuiForm = class(TForm)
  private
    fBusy, fDirty, fWaitingTunnel, fAppliedUnverified, fRecordedFrame: Boolean;
    fOptions: TLdCaptureOptions;
    fSource, fFeed: ILdCapture;
    fFeedObject: TGuiCaptureFeed; // borrowed from fFeed
    fGuard: ILdDesktopGuard;
    fCursorProvider: ILdCursorProvider;
    fInput: ILdInputInjector;
    fClipboard: ILdClipboard;
    fPending: ILdCapturePending;
    fPipeline: TLdPipeline;
    fPreviewSink: ILdFrameSink;
    fServer: TLdRemoteServer;
    fTunnel: TLdWebSocketTunnel;
    fTunnelSecret: RawUtf8;
    fRecorder: ILdSessionRecorder;
    fShareNumber: Cardinal;
    fRecordFile: string;
    fNextFrame, fNextCursor, fNextStats, fTunnelDeadline: QWord;
    fLastPresented: QWord;
    fPreviewLayout: TLdDisplayLayout;
    fPreviewLayoutData: RawByteString;
    fBackend, fMonitor, fPreviewMonitor, fCodec, fJpegBackend, fTransport, fRecordCodec: TComboBox;
    fFPS, fQuality, fThreads, fTileSize, fMinFPS, fMinQuality, fKbps,
      fPort, fRelayPort, fRecordQuality: TSpinEdit;
    fControl, fShared, fClip, fSeparate, fAsyncCapture, fAsyncEncode, fDamage,
      fTiles, fUnverified, fNoGuard, fLivePreview, fJpegPreview, fRecordDelta,
      fRecordMouse, fRecordKeys, fRecordText: TCheckBox;
    fBind, fCert, fKey, fRelay, fH264Encoder, fH264Device, fToken, fSessionID,
      fRecordPath, fMarker: TEdit;
    fApply, fStopCapture, fRefresh, fStartShare, fStopShare, fCopyToken,
      fBrowse, fStartRecord, fStopRecord, fAddMarker: TButton;
    fStatus, fStatistics: TLabel;
    fView: TLdView;
    fTimer: TTimer;
    fPages: TPageControl;
    fCapturePage, fNetworkPage, fRecordingPage: TTabSheet;
    procedure RefreshMonitors;
    function Synthetic: Boolean;
    function PortalSource: Boolean;
    procedure BackendChanged(Sender: TObject);
    procedure MonitorChanged(Sender: TObject);
    procedure CaptureChanged(Sender: TObject);
    procedure PreviewChanged(Sender: TObject);
    procedure PreviewMonitorChanged(Sender: TObject);
    procedure UpdatePreviewLayout(const ALayout: TLdDisplayLayout);
    procedure RefreshClick(Sender: TObject);
    procedure ApplyClick(Sender: TObject);
    procedure StopCaptureClick(Sender: TObject);
    procedure StartShareClick(Sender: TObject);
    procedure StopShareClick(Sender: TObject);
    procedure CopyTokenClick(Sender: TObject);
    procedure BrowseClick(Sender: TObject);
    procedure StartRecordClick(Sender: TObject);
    procedure StopRecordClick(Sender: TObject);
    procedure MarkerClick(Sender: TObject);
    procedure Tick(Sender: TObject);
    procedure FormClosing(Sender: TObject; var CanClose: Boolean);
    procedure UpdateControls;
    procedure ApplyCapture;
    procedure ReleaseCapture;
    procedure StartShare;
    procedure StopShare;
    procedure AttachRecorder;
    procedure StartRecording;
    procedure FinishRecording;
    procedure UpdateStats;
    procedure ClearPreview;
    procedure SetStatus(const S: string);
    function NewNetworkEncoder: ILdEncoder;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

var
  ServerForm: TServerGuiForm;

procedure SessionDiagnostic(const Message: string);
begin
  if ServerForm <> nil then ServerForm.SetStatus('Session: ' + Message);
end;

procedure SyntheticWorkerFactory(const Options: TLdCaptureOptions;
  NeedClipboard: Boolean; out Services: TLdDesktopServices);
begin
  Services := Default(TLdDesktopServices);
  Services.Capture := CreateCapture(Options);
end;

constructor TServerGuiForm.Create(AOwner: TComponent);
var
  OptionsPanel, Actions, Footer: TPanel;

  procedure LabelAt(AParent: TWinControl; AX, AY: Integer; const S: string);
  var L: TLabel;
  begin
    L := TLabel.Create(AParent);
    L.Parent := AParent;
    L.SetBounds(AX, AY, 100, 18);
    L.AutoSize := True;
    L.Caption := S;
  end;

  function ComboAt(AParent: TWinControl; AX, AY, AW: Integer;
    const Values: array of string): TComboBox;
  var I: Integer;
  begin
    Result := TComboBox.Create(AParent);
    Result.Parent := AParent;
    Result.SetBounds(AX, AY, AW, 26);
    Result.Style := csDropDownList;
    for I := Low(Values) to High(Values) do Result.Items.Add(Values[I]);
    if Result.Items.Count > 0 then Result.ItemIndex := 0;
  end;

  function NumberAt(AParent: TWinControl; AX, AY, AW, AMin, AMax,
    AValue: Integer): TSpinEdit;
  begin
    Result := TSpinEdit.Create(AParent);
    Result.Parent := AParent;
    Result.SetBounds(AX, AY, AW, 26);
    Result.MaxValue := AMax;
    Result.MinValue := AMin;
    Result.Value := AValue;
  end;

  function EditAt(AParent: TWinControl; AX, AY, AW: Integer;
    const S: string): TEdit;
  begin
    Result := TEdit.Create(AParent);
    Result.Parent := AParent;
    Result.SetBounds(AX, AY, AW, 26);
    Result.Text := S;
  end;

  function CheckAt(AParent: TWinControl; AX, AY, AW: Integer;
    const S: string; AChecked: Boolean = False): TCheckBox;
  begin
    Result := TCheckBox.Create(AParent);
    Result.Parent := AParent;
    Result.SetBounds(AX, AY, AW, 24);
    Result.Caption := S;
    Result.Checked := AChecked;
  end;

  function ButtonAt(AParent: TWinControl; AX, AY, AW: Integer;
    const S: string; AHandler: TNotifyEvent): TButton;
  begin
    Result := TButton.Create(AParent);
    Result.Parent := AParent;
    Result.SetBounds(AX, AY, AW, 30);
    Result.Caption := S;
    Result.OnClick := AHandler;
  end;

  function Page(const S: string): TTabSheet;
  begin
    Result := TTabSheet.Create(fPages);
    Result.PageControl := fPages;
    Result.Caption := S;
  end;

begin
  inherited CreateNew(AOwner, 1);
  fBusy := True;
  Caption := 'LazDesk Next - configurable server example';
  Width := 1080;
  Height := 780;
  Constraints.MinWidth := 1040;
  Constraints.MinHeight := 620;
  Position := poScreenCenter;
  OnCloseQuery := @FormClosing;

  OptionsPanel := TPanel.Create(Self);
  OptionsPanel.Parent := Self;
  OptionsPanel.Align := alTop;
  OptionsPanel.Height := 320;
  OptionsPanel.BevelOuter := bvNone;
  fPages := TPageControl.Create(OptionsPanel);
  fPages.Parent := OptionsPanel;
  fPages.Align := alClient;
  fCapturePage := Page('Capture and media');
  fNetworkPage := Page('Transport and permissions');
  fRecordingPage := Page('Recording');
  fPages.ActivePage := fCapturePage;

  LabelAt(fCapturePage, 12, 9, 'Backend');
  fBackend := ComboAt(fCapturePage, 12, 29, 160, ['auto']);
  {$IFDEF WINDOWS}
  fBackend.Items.Add('gdi');
  fBackend.Items.Add('dxgi');
  {$ENDIF}
  {$IFDEF LINUX}
  fBackend.Items.Add('x11');
  fBackend.Items.Add('wayland');
  {$ENDIF}
  {$IFDEF DARWIN}
  fBackend.Items.Add('sck');
  {$ENDIF}
  fBackend.Items.Add('synthetic');
  fBackend.Items.Add('synthetic-dual');
  LabelAt(fCapturePage, 184, 9, 'Captured monitor');
  fMonitor := ComboAt(fCapturePage, 184, 29, 445, []);
  fRefresh := ButtonAt(fCapturePage, 640, 26, 95, 'Refresh', @RefreshClick);
  LabelAt(fCapturePage, 750, 9, 'Capture FPS');
  fFPS := NumberAt(fCapturePage, 750, 29, 95, 1, 60, 10);
  fSeparate := CheckAt(fCapturePage, 855, 29, 145, 'Separate cursor', True);

  LabelAt(fCapturePage, 12, 68, 'Network codec');
  fCodec := ComboAt(fCapturePage, 12, 88, 125, ['JPEG', 'RAW', 'RLE', 'H264']);
  LabelAt(fCapturePage, 149, 68, 'JPEG backend');
  fJpegBackend := ComboAt(fCapturePage, 149, 88, 135, ['pascal', 'auto', 'turbojpeg']);
  LabelAt(fCapturePage, 296, 68, 'JPEG quality');
  fQuality := NumberAt(fCapturePage, 296, 88, 85, 1, 100, 80);
  LabelAt(fCapturePage, 393, 68, 'JPEG threads');
  fThreads := NumberAt(fCapturePage, 393, 88, 85, 1, 8, 3);
  LabelAt(fCapturePage, 490, 68, 'Tile size');
  fTileSize := NumberAt(fCapturePage, 490, 88, 90, 64, 1024, 256);
  LabelAt(fCapturePage, 592, 68, 'Min FPS (0=off)');
  fMinFPS := NumberAt(fCapturePage, 592, 88, 105, 0, 60, 0);
  LabelAt(fCapturePage, 710, 68, 'Min JPEG quality (0=off)');
  fMinQuality := NumberAt(fCapturePage, 710, 88, 105, 0, 100, 0);

  LabelAt(fCapturePage, 12, 124, 'H264 encoder');
  fH264Encoder := EditAt(fCapturePage, 12, 144, 180, 'auto');
  LabelAt(fCapturePage, 205, 124, 'H264 device (optional)');
  fH264Device := EditAt(fCapturePage, 205, 144, 265, '');
  LabelAt(fCapturePage, 484, 124, 'H264 kbps');
  fKbps := NumberAt(fCapturePage, 484, 144, 96, 128, 100000, 4000);
  fAsyncCapture := CheckAt(fCapturePage, 597, 144, 200, 'Native capture worker');
  fAsyncEncode := CheckAt(fCapturePage, 810, 144, 185, 'Async network encode', True);

  fDamage := CheckAt(fCapturePage, 12, 184, 170, 'Differential video', True);
  fTiles := CheckAt(fCapturePage, 190, 184, 150, 'Versioned tiles', True);
  fLivePreview := CheckAt(fCapturePage, 350, 184, 170, 'Live preview (mirror)', True);
  fJpegPreview := CheckAt(fCapturePage, 540, 184, 265, 'JPEG preview (extra encode/decode)');
  fUnverified := CheckAt(fCapturePage, 12, 221, 470, 'Allow unavailable session verification (not a denial)');
  fNoGuard := CheckAt(fCapturePage, 500, 221, 360, 'Disable Linux logind guard (explicit override)');
  {$IFNDEF LINUX}fNoGuard.Visible := False;{$ENDIF}
  LabelAt(fCapturePage, 12, 264, 'Preview only');
  fPreviewMonitor := ComboAt(fCapturePage, 112, 258, 295, ['Entire captured surface']);
  LabelAt(fCapturePage, 430, 264, 'Preview-only selection never changes the shared source.');

  LabelAt(fNetworkPage, 12, 9, 'Transport');
  fTransport := ComboAt(fNetworkPage, 12, 29, 200,
    ['WebSocket TLS', 'WebSocket cleartext (test)', 'OpenDirect via relay']);
  LabelAt(fNetworkPage, 225, 9, 'Listen address');
  fBind := EditAt(fNetworkPage, 225, 29, 200, '127.0.0.1');
  LabelAt(fNetworkPage, 438, 9, 'Listen port');
  fPort := NumberAt(fNetworkPage, 438, 29, 95, 1, 65535, 8443);
  LabelAt(fNetworkPage, 548, 9, 'Relay host');
  fRelay := EditAt(fNetworkPage, 548, 29, 275, '127.0.0.1');
  LabelAt(fNetworkPage, 836, 9, 'Relay port');
  fRelayPort := NumberAt(fNetworkPage, 836, 29, 95, 1, 65535, 8444);
  LabelAt(fNetworkPage, 12, 68, 'TLS certificate file');
  fCert := EditAt(fNetworkPage, 12, 88, 470, '');
  LabelAt(fNetworkPage, 500, 68, 'TLS private key file');
  fKey := EditAt(fNetworkPage, 500, 88, 465, '');
  fControl := CheckAt(fNetworkPage, 12, 126, 160, 'Remote control');
  fShared := CheckAt(fNetworkPage, 190, 126, 170, 'Shared control');
  fClip := CheckAt(fNetworkPage, 375, 126, 170, 'Remote clipboard');
  LabelAt(fNetworkPage, 12, 165, 'Session ID (OpenDirect)');
  fSessionID := EditAt(fNetworkPage, 12, 185, 210, '');
  fSessionID.ReadOnly := True;
  LabelAt(fNetworkPage, 235, 165, 'Authentication token (masked)');
  fToken := EditAt(fNetworkPage, 235, 185, 480, '');
  fToken.ReadOnly := True;
  fToken.PasswordChar := '*';
  fCopyToken := ButtonAt(fNetworkPage, 727, 182, 125, 'Copy token', @CopyTokenClick);
  LabelAt(fNetworkPage, 12, 230, 'OpenDirect: set LAZDESK_RELAY_SECRET and LAZDESK_TUNNEL_SECRET in the process environment.');
  LabelAt(fNetworkPage, 12, 254, 'TLS key password: LAZDESK_TLS_PASSWORD. Token copy may expose it to other clipboard readers.');

  LabelAt(fRecordingPage, 12, 9, 'New recording file (unencrypted)');
  fRecordPath := EditAt(fRecordingPage, 12, 29, 770, ExpandFileName('server-demo.ldrec'));
  fBrowse := ButtonAt(fRecordingPage, 794, 26, 115, 'Browse...', @BrowseClick);
  LabelAt(fRecordingPage, 12, 68, 'Recording codec');
  fRecordCodec := ComboAt(fRecordingPage, 12, 88, 200, ['JPEG Pascal', 'RAW', 'RLE']);
  LabelAt(fRecordingPage, 224, 68, 'JPEG quality');
  fRecordQuality := NumberAt(fRecordingPage, 224, 88, 90, 1, 100, 80);
  fRecordDelta := CheckAt(fRecordingPage, 330, 88, 180, 'Differential video', True);
  fRecordMouse := CheckAt(fRecordingPage, 12, 128, 190, 'Remote mouse events');
  fRecordKeys := CheckAt(fRecordingPage, 220, 128, 190, 'Remote keyboard');
  fRecordText := CheckAt(fRecordingPage, 420, 128, 210, 'Remote Unicode / receipts');
  LabelAt(fRecordingPage, 12, 169, 'Marker');
  fMarker := EditAt(fRecordingPage, 12, 189, 650, 'Demo step');
  fMarker.MaxLength := 1000;
  fAddMarker := ButtonAt(fRecordingPage, 675, 186, 120, 'Add marker', @MarkerClick);
  LabelAt(fRecordingPage, 12, 235, 'Records the actual capture, including native cursor when available; remote events are opt-in.');
  LabelAt(fRecordingPage, 12, 259, 'No global input hooks. Captured pixels may contain confidential text even with input tracks off.');

  Actions := TPanel.Create(Self);
  Actions.Parent := Self;
  Actions.Align := alTop;
  Actions.Height := 46;
  Actions.BevelOuter := bvNone;
  fApply := ButtonAt(Actions, 8, 7, 180, 'Apply / start preview', @ApplyClick);
  fStopCapture := ButtonAt(Actions, 196, 7, 130, 'Stop capture', @StopCaptureClick);
  fStartShare := ButtonAt(Actions, 334, 7, 125, 'Start sharing', @StartShareClick);
  fStopShare := ButtonAt(Actions, 467, 7, 125, 'Stop sharing', @StopShareClick);
  fStartRecord := ButtonAt(Actions, 610, 7, 145, 'Start recording', @StartRecordClick);
  fStopRecord := ButtonAt(Actions, 763, 7, 145, 'Stop / save REC', @StopRecordClick);

  Footer := TPanel.Create(Self);
  Footer.Parent := Self;
  Footer.Align := alBottom;
  Footer.Height := 66;
  Footer.BevelOuter := bvNone;
  fStatus := TLabel.Create(Footer);
  fStatus.Parent := Footer;
  fStatus.Align := alTop;
  fStatus.AutoSize := False;
  fStatus.Height := 35;
  fStatus.WordWrap := True;
  fStatistics := TLabel.Create(Footer);
  fStatistics.Parent := Footer;
  fStatistics.Align := alClient;
  fStatistics.AutoSize := False;
  fStatistics.WordWrap := True;
  fView := TLdView.Create(Self);
  fView.Parent := Self;
  fView.Align := alClient;

  fTimer := TTimer.Create(Self);
  fTimer.Enabled := False;
  fTimer.Interval := 15;
  fTimer.OnTimer := @Tick;

  fBackend.OnChange := @BackendChanged;
  fMonitor.OnChange := @MonitorChanged;
  fFPS.OnChange := @CaptureChanged;
  fSeparate.OnChange := @CaptureChanged;
  fAsyncCapture.OnChange := @CaptureChanged;
  fUnverified.OnChange := @CaptureChanged;
  fNoGuard.OnChange := @CaptureChanged;
  fControl.OnChange := @CaptureChanged;
  fClip.OnChange := @CaptureChanged;
  fJpegPreview.OnChange := @CaptureChanged;
  fJpegBackend.OnChange := @CaptureChanged;
  fQuality.OnChange := @CaptureChanged;
  fLivePreview.OnChange := @PreviewChanged;
  fPreviewMonitor.OnChange := @PreviewMonitorChanged;
  RefreshMonitors;
  fBusy := False;
  SetStatus('Ready. Choose capture settings and click Apply / start preview.');
  UpdateControls;
end;

destructor TServerGuiForm.Destroy;
begin
  if fTimer <> nil then fTimer.Enabled := False;
  try
    ReleaseCapture;
  finally
    inherited Destroy;
  end;
end;

procedure TServerGuiForm.SetStatus(const S: string);
begin
  if fStatus <> nil then fStatus.Caption := S;
end;

function TServerGuiForm.Synthetic: Boolean;
begin
  Result := (fBackend.Text = 'synthetic') or (fBackend.Text = 'synthetic-dual');
end;

function TServerGuiForm.PortalSource: Boolean;
begin
  Result := (fBackend.Text = 'wayland') or ((fBackend.Text = 'auto') and
    SameText(GetEnvironmentVariable('XDG_SESSION_TYPE'), 'wayland'));
end;

procedure TServerGuiForm.RefreshMonitors;
var
  Provider: ILdDisplayProvider;
  Displays: TLdDisplays;
  I: Integer;
begin
  fMonitor.Items.Clear;
  if Synthetic then
    fMonitor.Items.Add('0: Synthetic surface')
  else if PortalSource then
    fMonitor.Items.Add('Select authorized surface in portal')
  else
    try
      Provider := CreateNativeDisplays;
      if Provider.Displays(Displays) = lsOk then
        for I := 0 to High(Displays) do
          with Displays[I] do
            fMonitor.Items.Add(Format('%d: %s (%d x %d)', [I, Name, PixelWidth, PixelHeight]));
    except
      on E: Exception do SetStatus('Monitor enumeration: ' + E.Message);
    end;
  if fMonitor.Items.Count = 0 then fMonitor.Items.Add('0: Default native source');
  fMonitor.ItemIndex := 0;
end;

procedure TServerGuiForm.BackendChanged(Sender: TObject);
begin
  if fBusy then Exit;
  fBusy := True;
  try
    RefreshMonitors;
  finally
    fBusy := False;
  end;
  CaptureChanged(Sender);
end;

procedure TServerGuiForm.MonitorChanged(Sender: TObject);
begin
  if fBusy then Exit;
  CaptureChanged(Sender);
  if (fSource <> nil) and (fServer = nil) and (fRecorder = nil) then
    ApplyClick(Sender);
end;

procedure TServerGuiForm.CaptureChanged(Sender: TObject);
begin
  if fBusy then Exit;
  if fSource <> nil then
  begin
    fDirty := True;
    SetStatus('Capture settings changed. Apply before sharing or recording.');
  end;
  UpdateControls;
end;

procedure TServerGuiForm.PreviewChanged(Sender: TObject);
begin
  if not fLivePreview.Checked then ClearPreview;
end;

procedure TServerGuiForm.PreviewMonitorChanged(Sender: TObject);
var Area: TLdRect;
begin
  if DisplayArea(fPreviewLayout, fPreviewMonitor.ItemIndex - 1, Area) then
    fView.SetViewport(Area, True)
  else
    fView.SetViewport(Default(TLdRect), False);
end;

procedure TServerGuiForm.UpdatePreviewLayout(const ALayout: TLdDisplayLayout);
var
  Data: RawByteString;
  I: Integer;
begin
  Data := PackDisplayLayout(ALayout);
  if Data = fPreviewLayoutData then Exit;
  fPreviewLayoutData := Data;
  fPreviewLayout := ALayout;
  fPreviewMonitor.Items.BeginUpdate;
  try
    fPreviewMonitor.Items.Clear;
    fPreviewMonitor.Items.Add('Entire captured surface');
    if Data <> '' then
      for I := 0 to High(ALayout.Items) do
        fPreviewMonitor.Items.Add(ALayout.Items[I].Name);
    fPreviewMonitor.ItemIndex := 0;
  finally
    fPreviewMonitor.Items.EndUpdate;
  end;
  PreviewMonitorChanged(nil);
end;

procedure TServerGuiForm.RefreshClick(Sender: TObject);
begin
  BackendChanged(Sender);
end;

procedure TServerGuiForm.UpdateControls;
var
  Locked, Ready, Sharing, Recording: Boolean;
  I: Integer;
begin
  Sharing := fServer <> nil;
  Recording := fRecorder <> nil;
  Locked := fBusy or Sharing or Recording;
  Ready := (fSource <> nil) and not fDirty and not fBusy;
  // Configuration is fixed while either consumer is active. The live-preview
  // toggle, marker, start/stop recording and start/stop sharing stay independent.
  for I := 0 to fCapturePage.ControlCount - 1 do
    fCapturePage.Controls[I].Enabled := not Locked;
  fLivePreview.Enabled := not fBusy;
  fPreviewMonitor.Enabled := not fBusy and (fSource <> nil);
  for I := 0 to fNetworkPage.ControlCount - 1 do
    fNetworkPage.Controls[I].Enabled := not Sharing and not fBusy;
  fControl.Enabled := not Locked;
  fClip.Enabled := not Locked;
  fSessionID.Enabled := not fBusy;
  fToken.Enabled := not fBusy;
  fCopyToken.Enabled := Sharing and not fBusy and (fToken.Text <> '');
  for I := 0 to fRecordingPage.ControlCount - 1 do
    fRecordingPage.Controls[I].Enabled := not Recording and not fBusy;
  fMarker.Enabled := Recording and not fBusy;
  fAddMarker.Enabled := Recording and not fBusy;
  fApply.Enabled := not Locked;
  fStopCapture.Enabled := (fSource <> nil) and not fBusy;
  fStartShare.Enabled := Ready and not Sharing;
  fStopShare.Enabled := Sharing and not fBusy;
  fStartRecord.Enabled := Ready and not Recording;
  fStopRecord.Enabled := Recording and not fBusy;
end;

procedure TServerGuiForm.ClearPreview;
begin
  fLastPresented := 0;
  if fView <> nil then fView.Clear;
end;

procedure TServerGuiForm.ApplyCapture;
var
  Desktop: ILdDesktopContext;
  GuardInfo: ILdDesktopGuardDiagnostics;
  IsSynthetic: Boolean;
  BaseSink: ILdFrameSink;
begin
  if (fServer <> nil) or (fRecorder <> nil) then
    raise ELazDesk.Create('Stop sharing and recording before changing capture settings');
  IsSynthetic := Synthetic;
  if fControl.Checked and IsSynthetic then
    raise ELazDesk.Create('Synthetic capture is view-only in this example');
  if fClip.Checked and IsSynthetic then
    raise ELazDesk.Create('Synthetic capture does not expose a native clipboard');
  if fShared.Checked and not fControl.Checked then
    raise ELazDesk.Create('Shared control requires remote control');
  if fUnverified.Checked and fNoGuard.Checked then
    raise ELazDesk.Create('Select only one guard override');
  if (fUnverified.Checked or fNoGuard.Checked) and not IsSynthetic then
    if MessageDlg('Session verification',
      'This can leave the capture active when the OS session cannot be verified. ' +
      'Stop capture before leaving the desktop. Continue?', mtWarning, [mbYes, mbNo], 0) <> mrYes then
      Exit;
  ReleaseCapture;
  fOptions := DefaultCaptureOptions;
  fOptions.Backend := fBackend.Text;
  fOptions.Monitor := fMonitor.ItemIndex;
  fOptions.FPS := fFPS.Value;
  fOptions.AllowInput := fControl.Checked;
  fOptions.SeparateCursor := fSeparate.Checked;
  fOptions.DisableSessionGuard := fNoGuard.Checked and not IsSynthetic;
  fAppliedUnverified := fUnverified.Checked;
  try
    if fAsyncCapture.Checked then
    begin
      if IsSynthetic then
        fSource := CreateDesktopWorker(fOptions, @SyntheticWorkerFactory, False, False, False)
      else
        fSource := CreateNativeDesktopWorker(fOptions, fClip.Checked, fAppliedUnverified);
      Supports(fSource, ILdCursorProvider, fCursorProvider);
      if fOptions.AllowInput and not Supports(fSource, ILdInputInjector, fInput) then
        raise ELazDesk.Create('Desktop worker did not expose input');
      if fClip.Checked and not Supports(fSource, ILdClipboard, fClipboard) then
        raise ELazDesk.Create('Desktop worker did not expose clipboard');
    end
    else
    begin
      fSource := CreateCapture(fOptions);
      if Supports(fSource, ILdDesktopContext, Desktop) then
        fCursorProvider := CreateNativeCursor(Desktop);
      if fOptions.AllowInput then fInput := CreateNativeInput(fSource);
      if fClip.Checked then fClipboard := CreateNativeClipboard;
    end;
    if not Supports(fSource, ILdDesktopGuard, fGuard) and not IsSynthetic then
      raise ELazDesk.Create('Native desktop guard missing');
    if not DesktopAccessAllowed(fGuard, fAppliedUnverified) then
    begin
      if Supports(fSource, ILdDesktopGuardDiagnostics, GuardInfo) then
        raise ELazDesk.Create('Desktop access denied: ' + GuardInfo.GuardDiagnostic);
      raise ELazDesk.Create('Desktop access denied or session verification unavailable');
    end;
    Supports(fSource, ILdCapturePending, fPending);
    fFeedObject := TGuiCaptureFeed.Create(fSource, fAppliedUnverified);
    fFeed := fFeedObject;
    fPipeline := TLdPipeline.Create(fSource);
    fPipeline.AddSink(fFeedObject);
    // Keep the shared source at native resolution. Optional compression is
    // only a preview branch, never a transformation of the server feed.
    BaseSink := CreateLclRenderer(fView);
    if fJpegPreview.Checked then
      fPreviewSink := TLdEncodeSink.Create(
        CreateJpegEncoder(fQuality.Value, 1, ParseJpegBackend(fJpegBackend.Text)),
        TLdDecodeSink.Create(CreateJpegDecoder(True), BaseSink))
    else
      fPreviewSink := BaseSink;
    fDirty := False;
    fNextFrame := 0;
    fNextCursor := 0;
    fNextStats := 0;
    fTimer.Enabled := True;
    SetStatus('Capture active: ' + fSource.Backend + '. Preview and recording do not depend on network clients.');
  except
    ReleaseCapture;
    raise;
  end;
end;

procedure TServerGuiForm.ApplyClick(Sender: TObject);
begin
  if fBusy then Exit;
  fBusy := True;
  UpdateControls;
  try
    try
      ApplyCapture;
    except on E: Exception do SetStatus('Capture: ' + E.Message); end;
  finally
    fBusy := False;
    UpdateControls;
  end;
end;

procedure TServerGuiForm.ReleaseCapture;
begin
  if fTimer <> nil then fTimer.Enabled := False;
  try
    StopShare;
  finally
    try
      FinishRecording;
    finally
      fPreviewSink := nil;
      FreeAndNil(fPipeline);
      if fFeed <> nil then fFeed.Close;
      fFeedObject := nil;
      fFeed := nil;
      fPending := nil;
      fInput := nil;
      fClipboard := nil;
      fCursorProvider := nil;
      fGuard := nil;
      try
        if fSource <> nil then fSource.Close;
      finally
        fSource := nil;
        fDirty := False;
        ClearPreview;
        if fPreviewMonitor <> nil then UpdatePreviewLayout(Default(TLdDisplayLayout));
        if fStatistics <> nil then fStatistics.Caption := '';
      end;
    end;
  end;
end;

procedure TServerGuiForm.StopCaptureClick(Sender: TObject);
var WasRecording: Boolean;
begin
  if fBusy then Exit;
  fBusy := True;
  try
    try
      WasRecording := fRecorder <> nil;
      ReleaseCapture;
      if WasRecording then SetStatus('Capture stopped. ' + fStatus.Caption)
      else SetStatus('Capture stopped');
    except on E: Exception do SetStatus('Stop capture: ' + E.Message); end;
  finally
    fBusy := False;
    UpdateControls;
  end;
end;

function TServerGuiForm.NewNetworkEncoder: ILdEncoder;
begin
  case fCodec.ItemIndex of
    0: Result := CreateJpegEncoder(fQuality.Value, fThreads.Value, ParseJpegBackend(fJpegBackend.Text));
    1: Result := CreateEncoder(lcRaw);
    2: Result := CreateEncoder(lcRle);
    3: Result := CreateH264Encoder(fH264Encoder.Text, fH264Device.Text, fOptions.FPS, fKbps.Value);
  else
    raise ELazDesk.Create('Select a codec');
  end;
end;

procedure TServerGuiForm.StartShare;
var
  Encoder: ILdEncoder;
  Listener: ILdListener;
  Permissions: TLdPermissions;
  Token: RawByteString;
  RelaySecret: RawUtf8;
  UseTunnel, UseTLS: Boolean;
  S: string;
begin
  if (fSource = nil) or fDirty or (fServer <> nil) then
    raise ELazDesk.Create('Apply capture settings first');
  Require(fFeedObject.Check, 'Desktop access');
  UseTunnel := fTransport.ItemIndex = 2;
  UseTLS := fTransport.ItemIndex = 0;
  Permissions := [lpView];
  if fInput <> nil then Permissions := Permissions + [lpKeyboard, lpMouse];
  if fClipboard <> nil then Permissions := Permissions + [lpClipboardRead, lpClipboardWrite];
  if fShared.Checked and (fInput = nil) then
    raise ELazDesk.Create('Shared control requires remote control');
  S := 'Share the selected capture via ' + fTransport.Text + '?';
  if fInput <> nil then S := S + LineEnding + 'Remote keyboard and mouse are authorized.';
  if fClipboard <> nil then S := S + LineEnding + 'Remote clipboard read/write is authorized.';
  if not UseTLS and not UseTunnel then S := S + LineEnding +
    'CLEARTEXT: token, pixels, input and clipboard are not encrypted. Use a trusted test network only.';
  if MessageDlg('Authorize sharing', S, mtWarning, [mbYes, mbNo], 0) <> mrYes then Exit;
  Require(fFeedObject.Check, 'Desktop access');
  if UseTunnel then
  begin
    RelaySecret := RawUtf8(GetEnvironmentVariable('LAZDESK_RELAY_SECRET'));
    fTunnelSecret := RawUtf8(GetEnvironmentVariable('LAZDESK_TUNNEL_SECRET'));
    RequireHexSecret(RelaySecret, 'LAZDESK_RELAY_SECRET');
    RequireHexSecret(fTunnelSecret, 'LAZDESK_TUNNEL_SECRET');
    if SameText(string(RelaySecret), string(fTunnelSecret)) then
      raise ELazDesk.Create('Use independent relay and tunnel secrets');
  end
  else if UseTLS and (not FileExists(fCert.Text) or not FileExists(fKey.Text)) then
    raise ELazDesk.Create('TLS certificate and private key required');
  if (fMinFPS.Value = 0) and (fMinQuality.Value <> 0) then
    raise ELazDesk.Create('Min quality requires adaptive min FPS');
  if fMinQuality.Value <> 0 then
    if (fCodec.ItemIndex <> 0) or (fMinQuality.Value > fQuality.Value) then
      raise ELazDesk.Create('Adaptive JPEG quality must not exceed starting JPEG quality');
  Encoder := NewNetworkEncoder;
  Token := RandomToken;
  fFeedObject.ResetReader;
  try
    fServer := TLdRemoteServer.Create(fFeed, Encoder,
      CreateTokenAuthenticator(Token, Permissions), CreateFixedAuthorization(Permissions),
      fOptions.FPS, fInput, fClipboard, not UseTunnel and not UseTLS);
    fServer.OnDiagnostic := @SessionDiagnostic;
    fServer.SetDesktopGuard(fGuard, fAppliedUnverified);
    fServer.SetCursorProvider(fCursorProvider);
    if fShared.Checked then fServer.EnableSharedControl;
    fServer.EnableDamage(fDamage.Checked);
    if (Encoder.Codec <> lcH264) and fAsyncEncode.Checked then
    begin
      fServer.EnableAsyncEncoding(fTileSize.Value);
      if fDamage.Checked and fTiles.Checked then fServer.EnableTileCache;
    end;
    if fMinFPS.Value <> 0 then fServer.EnableAdaptive(fMinFPS.Value, fMinQuality.Value);
    Inc(fShareNumber);
    if fShareNumber = 0 then raise ELazDesk.Create('Share counter exhausted');
    AttachRecorder;
    if UseTunnel then
    begin
      fTunnel := TLdWebSocketTunnel.Create(RawUtf8(fRelay.Text),
        RawUtf8(IntToStr(fRelayPort.Value)), RelaySecret, True);
      fSessionID.Text := UIntToStr(fTunnel.PrepareAgent);
      fTunnelDeadline := GetTickCount64 + LD_TUNNEL_WAIT_MS;
      fWaitingTunnel := True;
      SetStatus('OpenDirect rendezvous ready. Copy token and use session ID in the viewer (120 s).');
    end
    else
    begin
      Listener := ListenWebSocket(fBind.Text, IntToStr(fPort.Value), fCert.Text, fKey.Text,
        RawByteString(GetEnvironmentVariable('LAZDESK_TLS_PASSWORD')), 4, UseTLS);
      fServer.SetListener(Listener);
      SetStatus('Sharing on ' + fBind.Text + ':' + IntToStr(fPort.Value) + '/ldnext');
    end;
    fToken.Text := string(Token);
    if fRecorder <> nil then fRecorder.Notice(0, 'share started');
  except
    StopShare;
    raise;
  end;
end;

procedure TServerGuiForm.StopShare;
begin
  // Server sessions own peer transports; close them before the relay owner.
  try
    FreeAndNil(fServer);
  finally
    FreeAndNil(fTunnel);
    fWaitingTunnel := False;
    fTunnelSecret := '';
    if fToken <> nil then fToken.Text := '';
    if fSessionID <> nil then fSessionID.Text := '';
  end;
end;

procedure TServerGuiForm.StartShareClick(Sender: TObject);
begin
  if fBusy then Exit;
  fBusy := True;
  UpdateControls;
  try
    try StartShare;
    except on E: Exception do
    begin
      if fServer = nil then fTunnelSecret := '';
      SetStatus('Share: ' + E.Message);
    end; end;
  finally
    fBusy := False;
    UpdateControls;
  end;
end;

procedure TServerGuiForm.StopShareClick(Sender: TObject);
begin
  if fBusy then Exit;
  fBusy := True;
  try
    try
      StopShare;
      if fRecorder <> nil then fRecorder.Notice(0, 'share stopped');
      SetStatus('Sharing stopped. Capture and recording (if active) continue.');
    except on E: Exception do SetStatus('Stop sharing: ' + E.Message); end;
  finally
    fBusy := False;
    UpdateControls;
  end;
end;

procedure TServerGuiForm.CopyTokenClick(Sender: TObject);
begin
  if not fBusy and (fServer <> nil) and (fToken.Text <> '') then
  begin
    Clipbrd.Clipboard.AsText := fToken.Text;
    SetStatus('Token copied. Give it only to an authorized viewer; clear clipboard afterwards.');
  end;
end;

procedure TServerGuiForm.BrowseClick(Sender: TObject);
var D: TSaveDialog;
begin
  if fBusy or (fRecorder <> nil) then Exit;
  fBusy := True;
  D := nil;
  try
    D := TSaveDialog.Create(Self);
    D.Filter := 'LazDesk recording (*.ldrec)|*.ldrec';
    D.DefaultExt := 'ldrec';
    D.FileName := fRecordPath.Text;
    if D.Execute then fRecordPath.Text := D.FileName;
  finally
    D.Free;
    fBusy := False;
    UpdateControls;
  end;
end;

procedure TServerGuiForm.AttachRecorder;
var Observer: ILdSessionRecorder;
begin
  if (fServer = nil) or (fRecorder = nil) then Exit;
  Observer := TGuiInputRecorder.Create(fRecorder, fShareNumber);
  fServer.SetRecorder(Observer);
end;

procedure TServerGuiForm.StartRecording;
var
  Writer: ILdSessionRecordingWriter;
  Encoder: ILdEncoder;
  Tracks: TLdRecordTracks;
  Frame: TLdFrame;
  Layout: TLdDisplayLayout;
  Epoch: QWord;
  S: TLdStatus;
begin
  if (fSource = nil) or fDirty or (fRecorder <> nil) then
    raise ELazDesk.Create('Apply capture settings first');
  Tracks := [];
  if fRecordMouse.Checked then Include(Tracks, rtMouse);
  if fRecordKeys.Checked then Include(Tracks, rtKeyboard);
  if fRecordText.Checked then Include(Tracks, rtText);
  if MessageDlg('Authorize recording', 'Record captured pixels to an unencrypted LDREC file? ' +
    'Selected remote input tracks may contain sensitive data.', mtWarning, [mbYes, mbNo], 0) <> mrYes then Exit;
  // The consent dialog can outlive a snapshot. Start with a fresh frame if
  // available, otherwise submit the next acquisition (never reuse old pixels).
  S := fFeedObject.Snapshot(Frame, Layout, Epoch);
  if not (S in [lsOk, lsAgain]) then Require(S, 'Recording access');
  if Trim(fRecordPath.Text) = '' then raise ELazDesk.Create('Choose a recording filename');
  fRecordFile := ExpandFileName(fRecordPath.Text);
  if FileExists(fRecordFile) or FileExists(fRecordFile + '.part') then
    raise ELazDesk.Create('Recording file or partial file already exists');
  case fRecordCodec.ItemIndex of
    0: Encoder := CreateJpegEncoder(fRecordQuality.Value, 1, jbPascal);
    1: Encoder := CreateEncoder(lcRaw);
    2: Encoder := CreateEncoder(lcRle);
  else
    raise ELazDesk.Create('Select recording codec');
  end;
  try
    Writer := CreateSessionRecordingWriter(fRecordFile + '.part', Tracks);
    fRecorder := CreateAsyncSessionRecorder(Writer, Encoder, Tracks, fRecordDelta.Checked);
    Writer := nil;
    fRecordedFrame := False;
    S := fFeedObject.Snapshot(Frame, Layout, Epoch);
    if not (S in [lsOk, lsAgain]) then Require(S, 'Recording access');
    if S = lsOk then
    begin
      fRecorder.Frame(Frame, Layout, Epoch);
      Require(fRecorder.LastStatus, 'Record initial image');
      fRecordedFrame := True;
    end;
    AttachRecorder;
    fRecorder.Notice(0, 'recording started');
    fNextCursor := 0;
    fNextFrame := 0;
    SetStatus('Recording to ' + fRecordFile + '.part');
  except
    if fServer <> nil then fServer.SetRecorder(nil);
    fRecorder := nil;
    // Any created partial is retained for diagnosis, never published here.
    raise;
  end;
end;

procedure TServerGuiForm.FinishRecording;
var S: TLdStatus;
begin
  if fRecorder = nil then Exit;
  if fServer <> nil then fServer.SetRecorder(nil);
  if not fRecordedFrame then
  begin
    fRecorder := nil;
    SetStatus('No captured frame; recording not published. Partial retained: ' + fRecordFile + '.part');
    Exit;
  end;
  try
    S := fRecorder.Finish;
  finally
    fRecorder := nil;
  end;
  if (S = lsOk) and not FileExists(fRecordFile) and
    RenameFile(fRecordFile + '.part', fRecordFile) then
    SetStatus('Saved ' + fRecordFile)
  else
    SetStatus('Recording not published; partial retained: ' + fRecordFile + '.part (' + StatusText(S) + ')');
end;

procedure TServerGuiForm.StartRecordClick(Sender: TObject);
begin
  if fBusy then Exit;
  fBusy := True;
  UpdateControls;
  try
    try StartRecording; except on E: Exception do SetStatus('Record: ' + E.Message); end;
  finally
    fBusy := False;
    UpdateControls;
  end;
end;

procedure TServerGuiForm.StopRecordClick(Sender: TObject);
begin
  if fBusy then Exit;
  fBusy := True;
  try
    try FinishRecording; except on E: Exception do SetStatus('Record finish: ' + E.Message); end;
  finally
    fBusy := False;
    UpdateControls;
  end;
end;

procedure TServerGuiForm.MarkerClick(Sender: TObject);
begin
  if not fBusy and (fRecorder <> nil) and (fMarker.Text <> '') then
    fRecorder.Notice(0, RawByteString(fMarker.Text));
end;

procedure TServerGuiForm.UpdateStats;
var
  P: TLdPipelineStats;
  S: TLdServerStats;
  Q: TLdRecorderQueueStats;
  Queue: ILdRecorderQueue;
  Info: string;
begin
  if fPipeline = nil then
  begin
    fStatistics.Caption := '';
    Exit;
  end;
  P := fPipeline.Stats;
  Info := Format('%s | captured=%d', [fSource.Backend, P.Captured]);
  if fServer <> nil then
  begin
    S := fServer.Stats;
    Info := Info + Format(' | peers=%d, pending=%d, bytes=%d, encode=%.1f ms, ACK=%.1f ms',
      [S.ActivePeers, S.OutstandingFrames, S.VideoBytes, MeanMs(S.EncodeTime), MeanMs(S.AckTime)]);
  end;
  if Supports(fRecorder, ILdRecorderQueue, Queue) then
  begin
    Q := Queue.QueueStats;
    Info := Info + Format(' | REC pending=%d, peak=%d', [Q.PendingJobs, Q.PeakJobs]);
  end;
  fStatistics.Caption := Info;
end;

procedure TServerGuiForm.Tick(Sender: TObject);
var
  NowMs, Epoch, CursorEpoch: QWord;
  S: TLdStatus;
  Frame: TLdFrame;
  Layout: TLdDisplayLayout;
  C: TLdCursor;
  HaveFrame, WasSharing, WasRecording, WasCapturing: Boolean;
begin
  if fBusy or (fPipeline = nil) then Exit;
  WasSharing := fServer <> nil;
  WasRecording := fRecorder <> nil;
  WasCapturing := fSource <> nil;
  fBusy := True;
  try
    try
      Require(fFeedObject.Check, 'Desktop access');
      NowMs := GetTickCount64;
      if NowMs >= fNextFrame then
      begin
        Require(fFeedObject.BeginCapture, 'Begin capture');
        S := fPipeline.Step;
        if not (S in [lsOk, lsAgain]) then Require(S, 'Capture pipeline');
        fNextFrame := NowMs + QWord(1000 div fOptions.FPS);
        if (S = lsAgain) and (fPending <> nil) and fPending.Pending then
          fNextFrame := NowMs + 2;
        if (S = lsOk) and (fRecorder <> nil) then
        begin
          S := fFeedObject.Snapshot(Frame, Layout, Epoch);
          if S = lsOk then
          begin
            fRecorder.Frame(Frame, Layout, Epoch);
            if fRecorder.LastStatus = lsOk then fRecordedFrame := True;
          end
          else if S <> lsAgain then Require(S, 'Recording snapshot');
        end;
      end;

      S := fFeedObject.Snapshot(Frame, Layout, Epoch);
      if not (S in [lsOk, lsAgain]) then Require(S, 'Preview snapshot');
      HaveFrame := S = lsOk;
      if HaveFrame then UpdatePreviewLayout(Layout)
      else UpdatePreviewLayout(Default(TLdDisplayLayout));
      if not HaveFrame or not fLivePreview.Checked then
      begin
        if fLastPresented <> 0 then ClearPreview;
      end
      else if fLastPresented <> Frame.Info.Sequence then
      begin
        try
          Require(fPreviewSink.Consume(Frame), 'Preview');
          fLastPresented := Frame.Info.Sequence;
        except on E: Exception do
        begin
          fLivePreview.Checked := False;
          ClearPreview;
          SetStatus('Preview disabled: ' + E.Message);
        end; end;
      end;

      if NowMs >= fNextCursor then
      begin
        fNextCursor := NowMs + 33;
        C := Default(TLdCursor);
        if HaveFrame and (fCursorProvider <> nil) then
        begin
          S := fCursorProvider.ReadCursor(C);
          if S = lsDenied then Require(S, 'Cursor access');
          if S <> lsOk then C := Default(TLdCursor);
        end;
        S := fFeedObject.Snapshot(Frame, Layout, CursorEpoch);
        if not (S in [lsOk, lsAgain]) then Require(S, 'Cursor snapshot');
        if (S <> lsOk) or (CursorEpoch <> Epoch) then
        begin
          C := Default(TLdCursor);
          ClearPreview;
        end;
        if fLivePreview.Checked then fView.PresentCursor(C);
        if fRecorder <> nil then fRecorder.Cursor(C);
      end;

      if fServer <> nil then
      try
        if fTunnel <> nil then
        begin
          if not fTunnel.Alive or (fWaitingTunnel and (NowMs >= fTunnelDeadline)) then
          begin
            StopShare;
            SetStatus('Relay disconnected or rendezvous expired; preview continues.');
          end
          else if fWaitingTunnel and fTunnel.WaitForPeer(0) then
          begin
            // OpenAgent is bounded but synchronous in the current API.
            fTunnel.OpenAgent(fTunnelSecret);
            Require(fFeedObject.Check, 'Desktop access after rendezvous');
            fServer.AddPeer(fTunnel.Transport);
            fWaitingTunnel := False;
            if fServer.ClientCount = 0 then raise ELazDesk.Create('Peer rejected');
            SetStatus('Encrypted OpenDirect tunnel established.');
          end;
        end;
        if fServer <> nil then
        begin
          S := fServer.Step;
          if fServer.Stopped or not (S in [lsOk, lsAgain, lsFull]) or
            ((fTunnel <> nil) and not fWaitingTunnel and (fServer.ClientCount = 0)) then
          begin
            StopShare;
            SetStatus('Share stopped (' + StatusText(S) + '); preview continues if authorized.');
          end;
        end;
      except on E: Exception do
      begin
        StopShare;
        SetStatus('Share stopped: ' + E.Message);
      end; end;
      // A server guard/command may have observed a new native revision.
      S := fFeedObject.Snapshot(Frame, Layout, Epoch);
      if not (S in [lsOk, lsAgain]) then Require(S, 'Desktop access after sharing');
      if S = lsAgain then
      begin
        if fLastPresented <> 0 then ClearPreview;
        UpdatePreviewLayout(Default(TLdDisplayLayout));
        if HaveFrame and (fRecorder <> nil) then fRecorder.Cursor(Default(TLdCursor));
      end;
      if (fRecorder <> nil) and (fRecorder.LastStatus <> lsOk) then FinishRecording;
      if NowMs >= fNextStats then
      begin
        fNextStats := NowMs + 1000;
        UpdateStats;
      end;
    except
      on E: Exception do
      begin
        // Fail closed on an unknown capture/guard/GUI error. Do not retain
        // a screenshot or leave a network listener open after revocation.
        try ReleaseCapture; except end;
        SetStatus('Stopped: ' + E.Message);
      end;
    end;
  finally
    fBusy := False;
    if (WasSharing <> (fServer <> nil)) or (WasRecording <> (fRecorder <> nil)) or
      (WasCapturing <> (fSource <> nil)) then UpdateControls;
  end;
end;

procedure TServerGuiForm.FormClosing(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := not fBusy;
  if not CanClose then Exit;
  fBusy := True;
  try
    try ReleaseCapture; except on E: Exception do SetStatus('Close: ' + E.Message); end;
  finally
    fBusy := False;
  end;
end;

begin
  Application.Initialize;
  Application.CreateForm(TServerGuiForm, ServerForm);
  Application.Run;
end.

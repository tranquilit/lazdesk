program session_capture;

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
  Graphics,
  ExtCtrls,
  StdCtrls,
  Dialogs,
  Classes,
  SysUtils,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.desktop,
  lazdesk.cursor,
  lazdesk.codec,
  lazdesk.codec.jpeg,
  lazdesk.platform.native,
  lazdesk.recording,
  lazdesk.recording.capture,
  lazdesk.renderer.lcl;

const
  Rates: array[0..4] of Integer = (5, 10, 15, 20, 30);
  Delays: array[0..3] of Integer = (0, 3, 5, 10);
  Limits: array[0..4] of Integer = (0, 15, 30, 60, 120);

type
  TRecordState = (rsIdle, rsCountdown, rsRecording);
  TSessionCaptureForm = class(TForm)
  private
    fState: TRecordState;
    fBusy: Boolean;
    fCapture: ILdCapture;
    fCursorProvider: ILdCursorProvider;
    fEncoder: ILdEncoder;
    fWriter: ILdSessionRecordingWriter;
    fRecorder: TLdCaptureRecorder;
    fView: TLdView;
    fTimer: TTimer;
    fSave: TSaveDialog;
    fPath, fMarker: TEdit;
    fBackend, fMonitor, fCodec, fRate, fDelay, fLimit: TComboBox;
    fDelta, fPreview, fMinimize, fUnverified: TCheckBox;
    fBrowse, fRefresh, fStart, fStop, fAddMarker: TButton;
    fStatus, fSourceInfo, fPlaceholder: TLabel;
    fDisplays: TLdDisplays;
    fFileName, fPartialName: string;
    fOwnPartial: Boolean;
    fStartAt, fNextFrame, fNextCursor, fNextStatus: QWord;
    fFPS, fDuration: Integer;
    procedure BrowseClick(Sender: TObject);
    procedure BackendChanged(Sender: TObject);
    procedure RefreshClick(Sender: TObject);
    procedure StartClick(Sender: TObject);
    procedure StopClick(Sender: TObject);
    procedure MarkerClick(Sender: TObject);
    procedure Tick(Sender: TObject);
    procedure FormClosing(Sender: TObject; var CanClose: Boolean);
    procedure RefreshMonitors;
    function PortalSource: Boolean;
    procedure UpdateControls;
    procedure CheckNewFile;
    procedure CheckGuard;
    procedure BeginRecording;
    procedure ReleaseResources;
    procedure FailRecording(const Msg: string);
    function FinishRecording: Boolean;
    procedure SetStatus(const Msg: string);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

constructor TSessionCaptureForm.Create(AOwner: TComponent);
var
  OptionsPanel, StatusPanel, PreviewPanel: TPanel;
  L: TLabel;
  I: Integer;

  function AddLabel(AParent: TWinControl; AX, AY: Integer; const S: string): TLabel;
  begin
    Result := TLabel.Create(AParent);
    Result.Parent := AParent;
    Result.Left := AX;
    Result.Top := AY;
    Result.Caption := S;
  end;

  function AddButton(AParent: TWinControl; AX, AY, AW: Integer;
    const S: string; Handler: TNotifyEvent): TButton;
  begin
    Result := TButton.Create(AParent);
    Result.Parent := AParent;
    Result.SetBounds(AX, AY, AW, 30);
    Result.Caption := S;
    Result.OnClick := Handler;
  end;

  function AddCombo(AX, AY, AW: Integer): TComboBox;
  begin
    Result := TComboBox.Create(OptionsPanel);
    Result.Parent := OptionsPanel;
    Result.SetBounds(AX, AY, AW, 28);
    Result.Style := csDropDownList;
  end;

  function AddCheck(AX, AY, AW: Integer; const S: string; Initial: Boolean): TCheckBox;
  begin
    Result := TCheckBox.Create(OptionsPanel);
    Result.Parent := OptionsPanel;
    Result.SetBounds(AX, AY, AW, 24);
    Result.Caption := S;
    Result.Checked := Initial;
  end;

begin
  inherited CreateNew(AOwner, 1);
  Caption := 'LazDesk session capture - real desktop';
  Width := 1040;
  Height := 660;
  Constraints.MinWidth := 1000;
  Constraints.MinHeight := 480;
  Position := poScreenCenter;
  OnCloseQuery := @FormClosing;

  OptionsPanel := TPanel.Create(Self);
  OptionsPanel.Parent := Self;
  OptionsPanel.Align := alTop;
  OptionsPanel.Height := 224;
  OptionsPanel.BevelOuter := bvNone;

  AddLabel(OptionsPanel, 12, 14, 'Recording file');
  fPath := TEdit.Create(OptionsPanel);
  fPath.Parent := OptionsPanel;
  fPath.SetBounds(120, 10, 750, 28);
  fPath.Text := ExpandFileName('desktop.ldrec');
  if ParamCount > 0 then
    fPath.Text := ExpandFileName(ParamStr(1));
  fBrowse := AddButton(OptionsPanel, 880, 9, 100, 'Browse...', @BrowseClick);

  AddLabel(OptionsPanel, 12, 47, 'Capture backend');
  fBackend := AddCombo(12, 66, 160);
  fBackend.Items.Add('auto');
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
  fBackend.ItemIndex := 0;
  fBackend.OnChange := @BackendChanged;
  AddLabel(OptionsPanel, 184, 47, 'Monitor / source');
  fMonitor := AddCombo(184, 66, 380);
  fRefresh := AddButton(OptionsPanel, 574, 65, 90, 'Refresh', @RefreshClick);
  AddLabel(OptionsPanel, 676, 47, 'Codec');
  fCodec := AddCombo(676, 66, 190);
  fCodec.Items.Add('JPEG Pascal');
  fCodec.Items.Add('JPEG auto');
  fCodec.Items.Add('RAW');
  fCodec.Items.Add('RLE');
  fCodec.ItemIndex := 0;
  AddLabel(OptionsPanel, 880, 47, 'Max. FPS');
  fRate := AddCombo(880, 66, 100);
  for I := Low(Rates) to High(Rates) do
    fRate.Items.Add(IntToStr(Rates[I]));
  fRate.ItemIndex := 0;

  AddLabel(OptionsPanel, 12, 108, 'Start delay');
  fDelay := AddCombo(100, 103, 90);
  for I := Low(Delays) to High(Delays) do
    fDelay.Items.Add(IntToStr(Delays[I]) + ' s');
  fDelay.ItemIndex := 1;
  AddLabel(OptionsPanel, 203, 108, 'Auto stop');
  fLimit := AddCombo(280, 103, 100);
  fLimit.Items.Add('Manual');
  for I := 1 to High(Limits) do
    fLimit.Items.Add(IntToStr(Limits[I]) + ' s');
  fLimit.ItemIndex := 0;
  fDelta := AddCheck(395, 104, 170, 'Differential video', True);
  fMinimize := AddCheck(574, 104, 200, 'Minimize when starting', True);
  fPreview := AddCheck(790, 104, 185, 'Live preview (mirror)', False);

  fUnverified := AddCheck(12, 137, 475, 'Allow unavailable session verification (not an explicit denial)', False);
  fSourceInfo := AddLabel(OptionsPanel, 510, 142, '');
  // Use only visible user actions to insert marker events. No global hooks.
  fStart := AddButton(OptionsPanel, 12, 178, 140, 'Start recording', @StartClick);
  fStop := AddButton(OptionsPanel, 160, 178, 140, 'Stop / save', @StopClick);
  fMarker := TEdit.Create(OptionsPanel);
  fMarker.Parent := OptionsPanel;
  fMarker.SetBounds(320, 180, 490, 28);
  fMarker.Text := 'Demo step';
  fMarker.MaxLength := 1000;
  fAddMarker := AddButton(OptionsPanel, 820, 178, 160, 'Add marker', @MarkerClick);

  StatusPanel := TPanel.Create(Self);
  StatusPanel.Parent := Self;
  StatusPanel.Align := alBottom;
  StatusPanel.Height := 70;
  StatusPanel.BevelOuter := bvNone;
  fStatus := AddLabel(StatusPanel, 12, 8, 'Ready - no capture running');
  L := AddLabel(StatusPanel, 12, 36,
    'Records real pixels and the native cursor when available. No keyboard/click hook, no input injection.');
  L.WordWrap := True;
  L.AutoSize := False;
  L.Width := 960;
  L.Height := 30;

  PreviewPanel := TPanel.Create(Self);
  PreviewPanel.Parent := Self;
  PreviewPanel.Align := alClient;
  PreviewPanel.BevelOuter := bvNone;
  fPlaceholder := TLabel.Create(PreviewPanel);
  fPlaceholder.Parent := PreviewPanel;
  fPlaceholder.Align := alClient;
  fPlaceholder.Alignment := taCenter;
  fPlaceholder.Layout := tlCenter;
  fPlaceholder.WordWrap := True;
  fPlaceholder.Caption := 'Record your real desktop. Preview is optional.' + LineEnding +
    'Minimize this window, use your applications, then restore it from the taskbar to stop.' + LineEnding +
    'Only record content you are comfortable storing in an unencrypted file.';
  fView := TLdView.Create(PreviewPanel);
  fView.Parent := PreviewPanel;
  fView.Align := alClient;
  fView.Visible := False;

  fSave := TSaveDialog.Create(Self);
  fSave.Filter := 'LazDesk recording (*.ldrec)|*.ldrec';
  fSave.DefaultExt := 'ldrec';
  fTimer := TTimer.Create(Self);
  fTimer.Enabled := False;
  fTimer.Interval := 15;
  fTimer.OnTimer := @Tick;
  RefreshMonitors;
  UpdateControls;
end;

destructor TSessionCaptureForm.Destroy;
begin
  if fTimer <> nil then
    fTimer.Enabled := False;
  ReleaseResources;
  inherited Destroy;
end;

procedure TSessionCaptureForm.SetStatus(const Msg: string);
begin
  fStatus.Caption := Msg;
end;

function TSessionCaptureForm.PortalSource: Boolean;
begin
  Result := (fBackend.Text = 'wayland') or
    ((fBackend.Text = 'auto') and
     SameText(GetEnvironmentVariable('XDG_SESSION_TYPE'), 'wayland'));
end;

procedure TSessionCaptureForm.RefreshMonitors;
var
  Provider: ILdDisplayProvider;
  I: Integer;
  S: TLdStatus;
begin
  fDisplays := nil;
  fMonitor.Items.Clear;
  if PortalSource then
  begin
    fMonitor.Items.Add('Select in Wayland portal at start');
    fSourceInfo.Caption := 'Portal chooses the authorized surface';
  end
  else
  begin
    try
      Provider := CreateNativeDisplays;
      S := Provider.Displays(fDisplays);
      if S = lsOk then
        for I := 0 to High(fDisplays) do
          with fDisplays[I] do
            fMonitor.Items.Add(Format('%d: %s (%d x %d)',
              [I, Name, PixelWidth, PixelHeight]));
      if fMonitor.Items.Count = 0 then
      begin
        fDisplays := nil;
        fMonitor.Items.Add('0: Default native source');
      end;
      fSourceInfo.Caption := 'Native monitor selection';
    except
      on E: Exception do
      begin
        fDisplays := nil;
        fMonitor.Items.Clear;
        fMonitor.Items.Add('0: Default native source');
        SetStatus('Monitor enumeration: ' + E.Message);
      end;
    end;
  end;
  fMonitor.ItemIndex := 0;
end;

procedure TSessionCaptureForm.BackendChanged(Sender: TObject);
begin
  if (fState = rsIdle) and not fBusy then
    RefreshMonitors;
end;

procedure TSessionCaptureForm.RefreshClick(Sender: TObject);
begin
  if (fState = rsIdle) and not fBusy then
    RefreshMonitors;
end;

procedure TSessionCaptureForm.BrowseClick(Sender: TObject);
begin
  if (fState <> rsIdle) or fBusy then
    Exit;
  fSave.FileName := fPath.Text;
  if fSave.Execute then
    fPath.Text := fSave.FileName;
end;

procedure TSessionCaptureForm.UpdateControls;
var
  Idle: Boolean;
begin
  Idle := (fState = rsIdle) and not fBusy;
  fPath.Enabled := Idle;
  fBrowse.Enabled := Idle;
  fBackend.Enabled := Idle;
  fMonitor.Enabled := Idle;
  fRefresh.Enabled := Idle;
  fCodec.Enabled := Idle;
  fRate.Enabled := Idle;
  fDelay.Enabled := Idle;
  fLimit.Enabled := Idle;
  fDelta.Enabled := Idle;
  fPreview.Enabled := Idle;
  fMinimize.Enabled := Idle;
  fUnverified.Enabled := Idle;
  fStart.Enabled := Idle;
  fStop.Enabled := not fBusy and (fState <> rsIdle);
  fMarker.Enabled := not fBusy and (fState = rsRecording);
  fAddMarker.Enabled := fMarker.Enabled;
  if fState = rsCountdown then
    fStop.Caption := 'Cancel countdown'
  else
    fStop.Caption := 'Stop / save';
end;

procedure TSessionCaptureForm.CheckNewFile;
begin
  if FileExists(fFileName) or DirectoryExists(fFileName) or
     FileExists(fPartialName) or DirectoryExists(fPartialName) then
    raise ELazDesk.Create('Output or .part file already exists; choose a new file');
  if not DirectoryExists(ExtractFileDir(fFileName)) then
    raise ELazDesk.Create('Output directory does not exist');
end;

procedure TSessionCaptureForm.CheckGuard;
var
  Guard: ILdDesktopGuard;
  Diag: ILdDesktopGuardDiagnostics;
  Detail: string;
begin
  Supports(fCapture, ILdDesktopGuard, Guard);
  if DesktopAccessAllowed(Guard, fUnverified.Checked) then
    Exit;
  Detail := 'Desktop access denied or verification unavailable';
  if Supports(fCapture, ILdDesktopGuardDiagnostics, Diag) then
    if Diag.GuardDiagnostic <> '' then
      Detail := Detail + ': ' + Diag.GuardDiagnostic;
  raise ELazDesk.Create(Detail);
end;

procedure TSessionCaptureForm.StartClick(Sender: TObject);
var
  Options: TLdCaptureOptions;
  Context: ILdDesktopContext;
  Provider: ILdDisplayProvider;
  Current: TLdDisplays;
  Index: Integer;
begin
  if (fState <> rsIdle) or fBusy then
    Exit;
  fBusy := True;
  UpdateControls;
  fOwnPartial := False;
  try
    try
      if Trim(fPath.Text) = '' then
        raise ELazDesk.Create('Choose an output file');
      fFileName := ExpandFileName(fPath.Text);
      if not SameText(ExtractFileExt(fFileName), '.ldrec') then
        raise ELazDesk.Create('The output must have the .ldrec extension');
      fPartialName := fFileName + '.part';
      CheckNewFile;
      Options := DefaultCaptureOptions;
      Options.Backend := fBackend.Text;
      Index := fMonitor.ItemIndex;
      if Index < 0 then
        raise ELazDesk.Create('Select a capture source');
      // A stale selection must not silently capture a different monitor.
      if not PortalSource and (Length(fDisplays) > 0) then
      begin
        Provider := CreateNativeDisplays;
        Require(Provider.Displays(Current), 'refresh monitor list');
        if (Index >= Length(Current)) or (Index >= Length(fDisplays)) then
          raise ELazDesk.Create('Monitor list changed; refresh it');
        if Current[Index].Id <> fDisplays[Index].Id then
          raise ELazDesk.Create('Monitor list changed; refresh it');
      end;
      Options.Monitor := Index;
      fFPS := Rates[fRate.ItemIndex];
      fDuration := Limits[fLimit.ItemIndex];
      Options.FPS := fFPS;
      Options.AllowInput := False;
      Options.SeparateCursor := True;
      // No synthetic fallback: the requested real desktop must open or fail.
      SetStatus('Opening native capture; approve any system permission prompt.');
      fCapture := CreateCapture(Options);
      CheckGuard;
      if Supports(fCapture, ILdDesktopContext, Context) then
        fCursorProvider := CreateNativeCursor(Context);
      case fCodec.ItemIndex of
        0: fEncoder := CreateJpegEncoder(75, 1, jbPascal);
        1: fEncoder := CreateJpegEncoder(75, 1, jbAuto);
        2: fEncoder := CreateEncoder(lcRaw);
        3: fEncoder := CreateEncoder(lcRle);
      else
        raise ELazDesk.Create('Select a codec');
      end;
      fView.Clear;
      fView.Visible := fPreview.Checked;
      fPlaceholder.Visible := not fPreview.Checked;
      fState := rsCountdown;
      fNextStatus := 0;
      fStartAt := GetTickCount64 + QWord(Delays[fDelay.ItemIndex]) * 1000;
      SetStatus('Recording will start after the countdown. Stop to cancel.');
      if fMinimize.Checked then
        WindowState := wsMinimized;
      fTimer.Enabled := True;
    except
      on E: Exception do
        FailRecording(E.Message);
    end;
  finally
    fBusy := False;
    UpdateControls;
  end;
end;

procedure TSessionCaptureForm.BeginRecording;
begin
  CheckGuard;
  CheckNewFile;
  // Until Finish and close succeed, never advertise a completed .ldrec.
  fOwnPartial := True;
  fWriter := CreateSessionRecordingWriter(fPartialName, []);
  fRecorder := TLdCaptureRecorder.Create(fCapture, fEncoder, fWriter,
    fCursorProvider, fDelta.Checked, fUnverified.Checked);
  fState := rsRecording;
  fNextFrame := 0;
  fNextCursor := 0;
  fNextStatus := 0;
  Caption := 'LazDesk - RECORDING (' + fCapture.Backend + ')';
  UpdateControls;
end;

procedure TSessionCaptureForm.ReleaseResources;
begin
  FreeAndNil(fRecorder);
  fWriter := nil;
  fEncoder := nil;
  fCursorProvider := nil;
  if fCapture <> nil then
  begin
    try
      fCapture.Close;
    finally
      fCapture := nil;
    end;
  end;
end;

procedure TSessionCaptureForm.FailRecording(const Msg: string);
var
  Detail: string;
begin
  fTimer.Enabled := False;
  Detail := Msg;
  ReleaseResources;
  if fOwnPartial and FileExists(fPartialName) then
    Detail := Detail + LineEnding + 'Partial file retained: ' + fPartialName;
  fOwnPartial := False;
  fState := rsIdle;
  fView.Clear;
  fView.Visible := False;
  fPlaceholder.Visible := True;
  WindowState := wsNormal;
  Caption := 'LazDesk session capture - real desktop';
  SetStatus('Recording stopped: ' + Msg);
  MessageDlg('Recording stopped', Detail, mtError, [mbOK], 0);
end;

function TSessionCaptureForm.FinishRecording: Boolean;
var
  Saved, Duration: QWord;
begin
  Result := False;
  fTimer.Enabled := False;
  if fState = rsCountdown then
  begin
    ReleaseResources;
    fState := rsIdle;
    fView.Visible := False;
    fPlaceholder.Visible := True;
    SetStatus('Countdown cancelled; no recording was created.');
    Exit(True);
  end;
  if fState = rsIdle then
    Exit(True);
  try
    if (fRecorder = nil) or (fRecorder.VideoUpdates = 0) then
      raise ELazDesk.Create('No captured image; no recording was published');
    Saved := fRecorder.VideoUpdates;
    Duration := fWriter.ElapsedMs;
    Require(fWriter.Finish, 'finish recording');
    ReleaseResources;  // close the writer before renaming on Windows
    if FileExists(fFileName) or not RenameFile(fPartialName, fFileName) then
      raise ELazDesk.Create('Cannot publish the recording');
    fOwnPartial := False;
    fState := rsIdle;
    fView.Clear;
    fView.Visible := False;
    fPlaceholder.Visible := True;
    Caption := 'LazDesk session capture - saved';
    SetStatus(Format('Saved %d video updates, %.2f s: %s',
      [Saved, Duration / 1000.0, fFileName]));
    Result := True;
  except
    on E: Exception do
      FailRecording(E.Message);
  end;
end;

procedure TSessionCaptureForm.StopClick(Sender: TObject);
begin
  if fBusy then
    Exit;
  fBusy := True;
  UpdateControls;
  try
    FinishRecording;
  finally
    fBusy := False;
    UpdateControls;
  end;
end;

procedure TSessionCaptureForm.MarkerClick(Sender: TObject);
begin
  if fBusy or (fState <> rsRecording) or (Trim(fMarker.Text) = '') then
    Exit;
  fBusy := True;
  try
    try
      Require(fRecorder.AddMarker(RawByteString(fMarker.Text)), 'write marker');
      SetStatus('Marker added: ' + fMarker.Text);
    except
      on E: Exception do
        FailRecording(E.Message);
    end;
  finally
    fBusy := False;
    UpdateControls;
  end;
end;

procedure TSessionCaptureForm.Tick(Sender: TObject);
var
  NowMs, Elapsed: QWord;
  Frame: TLdFrame;
  S: TLdStatus;
  ShowPreview: Boolean;
begin
  if fBusy or (fState = rsIdle) then
    Exit;
  fBusy := True;
  fTimer.Enabled := False;
  try
    try
      NowMs := GetTickCount64;
      if fState = rsCountdown then
      begin
        if NowMs < fStartAt then
        begin
          if NowMs >= fNextStatus then
          begin
            SetStatus(Format('Starting in %.1f s', [(fStartAt - NowMs) / 1000.0]));
            fNextStatus := NowMs + 200;
          end;
          Exit;
        end;
        BeginRecording;
      end;
      Elapsed := fWriter.ElapsedMs;
      if (fDuration <> 0) and (Elapsed >= QWord(fDuration) * 1000) then
      begin
        FinishRecording;
        WindowState := wsNormal;
        Exit;
      end;
      // Real capture, encoder, cursor and guard stay on their owner thread.
      ShowPreview := fPreview.Checked and (WindowState <> wsMinimized);
      if NowMs >= fNextFrame then
      begin
        NowMs := GetTickCount64;
        S := fRecorder.CaptureFrame(Frame);
        if S = lsOk then
        begin
          fNextFrame := NowMs + 1000 div fFPS;
          if ShowPreview then
            if fView.Present(Frame) <> lsOk then
            begin
              // A preview-only failure must not invalidate a good recording.
              fPreview.Checked := False;
              fView.Visible := False;
              fPlaceholder.Visible := True;
              ShowPreview := False;
            end;
        end
        else if S = lsAgain then
          fNextFrame := GetTickCount64 + 15
        else
        begin
          CheckGuard;
          Require(S, 'capture / encode / write frame');
        end;
      end;
      if GetTickCount64 >= fNextCursor then
      begin
        S := fRecorder.SampleCursor;
        if not (S in [lsOk, lsAgain]) then
        begin
          CheckGuard;
          Require(S, 'capture / write cursor');
        end;
        if ShowPreview then
          fView.PresentCursor(fRecorder.Cursor);
        fNextCursor := GetTickCount64 + 33;
      end;
      Elapsed := fWriter.ElapsedMs;
      if (fRecorder.Captured = 0) and (Elapsed >= 15000) then
        raise ELazDesk.Create('Native backend returned no image in 15 seconds');
      if GetTickCount64 >= fNextStatus then
      begin
        SetStatus(Format('REC %.2f s | %s | %d captured | %d video updates | %d blocks',
          [Elapsed / 1000.0, fCapture.Backend, fRecorder.Captured,
           fRecorder.VideoUpdates, fRecorder.Blocks]));
        fNextStatus := GetTickCount64 + 200;
      end;
    except
      on E: Exception do
        FailRecording(E.Message);
    end;
  finally
    fBusy := False;
    fTimer.Enabled := fState <> rsIdle;
    UpdateControls;
  end;
end;

procedure TSessionCaptureForm.FormClosing(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := not fBusy;
  if not CanClose or (fState = rsIdle) then
    Exit;
  fBusy := True;
  try
    CanClose := FinishRecording;
  finally
    fBusy := False;
    UpdateControls;
  end;
end;

var
  CaptureForm: TSessionCaptureForm;
begin
  Application.Initialize;
  Application.CreateForm(TSessionCaptureForm, CaptureForm);
  Application.Run;
end.

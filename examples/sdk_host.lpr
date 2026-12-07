program sdk_host;
{$mode objfpc}{$H+}{$B-}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, Controls, Classes, ExtCtrls, StdCtrls, Dialogs, SysUtils,
  mormot.core.base, mormot.crypt.factory, mormot.net.tunnel,
  lazdesk.core, lazdesk.capture, lazdesk.capture.selection, lazdesk.desktop.worker,
  lazdesk.platform.native, lazdesk.codec.jpeg, lazdesk.settings, lazdesk.sharing,
  lazdesk.security, lazdesk.transport, lazdesk.tunnel.websocket,
  lazdesk.renderer.lcl, lazdesk.session.types;

// View-only SDK host. Defaults to synthetic pixels; native capture requires
// explicit local consent. A trusted host channel must deliver the invitation.
type
  THost = class(TForm)
  private
    FSharing: TLdSharing;
    FPreview: ILdCapture;
    FView: TLdView;
    FTimer: TTimer;
    FMonitors, FPeers, FFPS, FQuality: TComboBox;
    FStatus, FPeerStatus: TLabel;
    FVisible: TCheckBox;
    FToken, FSessionText, FRecordPath: TEdit;
    FInvite: ILdOpenDirectInvite;
    FAdmission, FLastAcquisition: QWord;
    FIDs, FPeerIDs: array of QWord;
    FSelection: TLdShareOptions;
    FPendingLive: TLdLiveSharingOptions;
    FApplyPending: Boolean;
    FRecordingPath: string;
    FReady, FUpdatingMonitors: Boolean;
    procedure Tick(Sender: TObject);
    procedure SelectMonitor(Sender: TObject);
    procedure TogglePreview(Sender: TObject);
    procedure StartShare(Sender: TObject);
    procedure ApplyShare(Sender: TObject);
    procedure InvitePeer(Sender: TObject);
    procedure StopShare(Sender: TObject);
    procedure CancelInvite(Sender: TObject);
    procedure RemovePeer(Sender: TObject);
    procedure PauseShare(Sender: TObject);
    procedure UpdatePeers;
    procedure FinishRecording;
    procedure CheckClose(Sender: TObject; var CanClose: Boolean);
    procedure ToggleRecording(Sender: TObject);
    procedure Button(Panel: TWinControl; X, Y, W: Integer; const _Text: string; Handler: TNotifyEvent);
    procedure UpdateMonitors(const Layout: TLdDisplayLayout);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;
procedure THost.Button(Panel: TWinControl; X, Y, W: Integer; const _Text: string; Handler: TNotifyEvent);
var
  B: TButton;
begin
  B := TButton.Create(Self);
  B.Parent := Panel;
  B.SetBounds(X, Y, W, 28);
  B.Caption := _Text;
  B.OnClick := Handler;
end;

constructor THost.Create(AOwner: TComponent);
var
  P: TPanel;
  O: TLdSharingOptions;
  Services: TLdDesktopServices;
begin
  inherited CreateNew(AOwner, 1);
  Width := 1040;
  Height := 680;
  Caption := 'LazDesk SDK host (view only)';
  P := TPanel.Create(Self);
  P.Parent := Self;
  P.Align := alTop;
  P.Height := 224;
  FMonitors := TComboBox.Create(Self);
  FMonitors.Parent := P;
  FMonitors.SetBounds(8, 8, 252, 28);
  FMonitors.Style := csDropDownList;
  FMonitors.OnChange := @SelectMonitor;
  FVisible := TCheckBox.Create(Self);
  FVisible.Parent := P;
  FVisible.SetBounds(268, 8, 100, 28);
  FVisible.Caption := 'Preview';
  FVisible.Checked := True;
  FVisible.OnChange := @TogglePreview;
  Button(P, 374, 8, 130, 'Start sharing', @StartShare);
  Button(P, 510, 8, 128, 'Apply selection', @ApplyShare);
  Button(P, 644, 8, 125, 'Invite peer', @InvitePeer);
  Button(P, 775, 8, 125, 'Stop sharing', @StopShare);
  FToken := TEdit.Create(Self);
  FToken.Parent := P;
  FToken.SetBounds(8, 42, 500, 26);
  FToken.ReadOnly := True;
  FToken.Hint := 'Set LAZDESK_DEMO_TOKEN in the host environment';
  FToken.ShowHint := True;
  FSessionText := TEdit.Create(Self);
  FSessionText.Parent := P;
  FSessionText.SetBounds(516, 42, 384, 26);
  FSessionText.ReadOnly := True;
  FSessionText.Hint := 'Relay session ID';
  FSessionText.ShowHint := True;
  FRecordPath := TEdit.Create(Self);
  FRecordPath.Parent := P;
  FRecordPath.SetBounds(8, 78, 500, 26);
  FRecordPath.Text := 'sdk-preview.ldrec';
  Button(P, 516, 76, 184, 'Start/stop local recording', @ToggleRecording);
  FStatus := TLabel.Create(Self);
  FStatus.Parent := P;
  FStatus.SetBounds(8, 196, 1000, 24);
  FPeers := TComboBox.Create(Self);
  FPeers.Parent := P;
  FPeers.SetBounds(8, 116, 250, 28);
  FPeers.Style := csDropDownList;
  Button(P, 268, 116, 124, 'Remove peer', @RemovePeer);
  Button(P, 400, 116, 142, 'Cancel invitation', @CancelInvite);
  Button(P, 550, 116, 135, 'Pause / resume', @PauseShare);
  FFPS := TComboBox.Create(Self);
  FFPS.Parent := P;
  FFPS.SetBounds(8, 154, 80, 28);
  FFPS.Style := csDropDownList;
  FFPS.Items.Add('5');
  FFPS.Items.Add('10');
  FFPS.Items.Add('15');
  FFPS.ItemIndex := 2;
  FFPS.Hint := 'Remote maximum FPS';
  FFPS.ShowHint := True;
  FQuality := TComboBox.Create(Self);
  FQuality.Parent := P;
  FQuality.SetBounds(96, 154, 80, 28);
  FQuality.Style := csDropDownList;
  FQuality.Items.Add('50');
  FQuality.Items.Add('65');
  FQuality.Items.Add('80');
  FQuality.ItemIndex := 2;
  FQuality.Hint := 'JPEG quality';
  FQuality.ShowHint := True;
  Button(P, 184, 154, 220, 'Apply screen / FPS / quality', @ApplyShare);
  FPeerStatus := TLabel.Create(Self);
  FPeerStatus.Parent := P;
  FPeerStatus.SetBounds(416, 159, 600, 20);
  FView := TLdView.Create(Self);
  FView.Parent := Self;
  FView.Align := alClient;
  O := DefaultSharingOptions(ppBalanced);
  O.Capture.Backend := 'synthetic-dual';
  if ParamCount >= 1 then
    O.Capture.Backend := ParamStr(1);
  O.Capture.Monitor := 0;
  O.Capture.AllowInput := False;
  O.Capture.SeparateCursor := False;
  FSelection := O.Selection;  // pending preview selection, independent of the remote stream
  if Pos('synthetic', O.Capture.Backend) = 1 then
    FSharing := TLdSharing.Create(O)
  else
  begin
    if MessageDlg('Capture the authorized local desktop?', mtConfirmation, [mbYes, mbNo], 0) <> mrYes then
      raise ELazDesk.Create('Local capture not authorized');
    // GDI/DXGI and X11 may use a worker; other backends require owner-thread capture.
    Services := CreateNativeDesktopServices(O.Capture, False, False, False);
    FSharing := TLdSharing.Create(Services, O, True);
  end;
  FPreview := FSharing.CreatePreview(CreateLclRenderer(FView));
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 15;
  FTimer.OnTimer := @Tick;
  FTimer.Enabled := True;
  OnCloseQuery := @CheckClose;
end;

destructor THost.Destroy;
begin
  if FTimer <> nil then
    FTimer.Enabled := False;
  // SDK closes attempts, peers, recorder and renderer before visual controls.
  FreeAndNil(FSharing);
  FPreview := nil;
  FInvite := nil;
  inherited Destroy;
end;

procedure THost.UpdateMonitors(const Layout: TLdDisplayLayout);
var
  I: Integer;
  Same: Boolean;
begin
  Same := Length(FIDs) = Length(Layout.Items);
  if Same then
    for I := 0 to High(FIDs) do
      if FIDs[I] <> Layout.Items[I].Id then
      begin
        Same := False;
        Break;
      end;
  if Same and (FMonitors.Items.Count <> 0) then
    Exit;
  FUpdatingMonitors := True;
  try
    SetLength(FIDs, Length(Layout.Items));
    FMonitors.Items.Clear;
    FMonitors.Items.Add('Entire desktop');
    if FSelection.Kind = skDisplay then
      FMonitors.ItemIndex := -1
    else
      FMonitors.ItemIndex := 0;
    for I := 0 to High(FIDs) do
    begin
      FIDs[I] := Layout.Items[I].Id;
      FMonitors.Items.Add(Layout.Items[I].Name);
      if (FSelection.Kind = skDisplay) and (FSelection.DisplayID = FIDs[I]) then
        FMonitors.ItemIndex := I + 1;
    end;
  finally
    FUpdatingMonitors := False;
  end;
end;

procedure THost.UpdatePeers;
var
  Items: TLdPeerInfos;
  I: Integer;
  Selected: QWord;
  _Text: string;
  Same: Boolean;
begin
  Selected := 0;
  if (FPeers.ItemIndex >= 0) and (FPeers.ItemIndex < Length(FPeerIDs)) then
    Selected := FPeerIDs[FPeers.ItemIndex];
  Items := FSharing.Peers;
  Same := Length(Items) = Length(FPeerIDs);
  if Same then
    for I := 0 to High(Items) do
    begin
      _Text := UIntToStr(Items[I].ID) + ' - ' + IntToStr(Ord(Items[I].State));
      if (FPeerIDs[I] <> Items[I].ID) or (FPeers.Items[I] <> _Text) then
      begin
        Same := False;
        Break;
      end;
    end;
  if Same then
    Exit;
  FPeers.Items.BeginUpdate;
  try
    FPeers.Items.Clear;
    SetLength(FPeerIDs, Length(Items));
    for I := 0 to High(Items) do
    begin
      FPeerIDs[I] := Items[I].ID;
      FPeers.Items.Add(UIntToStr(Items[I].ID) + ' - ' + IntToStr(Ord(Items[I].State)));
      if FPeerIDs[I] = Selected then
        FPeers.ItemIndex := I;
    end;
    if (FPeers.ItemIndex < 0) and (Length(FPeerIDs) > 0) then
      FPeers.ItemIndex := 0;
  finally
    FPeers.Items.EndUpdate;
  end;
end;

procedure THost.RemovePeer(Sender: TObject);
begin
  if (FPeers.ItemIndex >= 0) and (FPeers.ItemIndex < Length(FPeerIDs)) then
    FStatus.Caption := 'Remove peer: ' + StatusText(FSharing.RemovePeer(FPeerIDs[FPeers.ItemIndex]));
end;

procedure THost.PauseShare(Sender: TObject);
begin
  case FSharing.State of
    shSharing: FSharing.PauseSharing;
    shPaused: FSharing.ResumeSharing;
  end;
end;

procedure THost.CancelInvite(Sender: TObject);
var
  Info: TLdAdmissionInfo;
  S: TLdStatus;
begin
  if FInvite = nil then
    Exit;
  S := FSharing.CancelAdmission(FAdmission);
  if S = lsOk then
  begin
    FSharing.TakeAdmission(FAdmission, Info);
    FInvite := nil;
    FSessionText.Text := '';
    FStatus.Caption := 'Invitation cancelled';
  end
  else
    FStatus.Caption := 'Cancellation: ' + StatusText(S);
end;

procedure THost.Tick(Sender: TObject);
var
  S: TLdStatus;
  L: TLdDisplayLayout;
  Info: TLdAdmissionInfo;
  Stats: TLdServerStats;
begin
  try
    S := FSharing.Step;
    if not (S in [lsOk, lsAgain, lsFull]) then
      Require(S, FSharing.LastError.Message);
    if not FReady then
    begin
      S := FSharing.Prepare;
      if not (S in [lsOk, lsAgain]) then
        Require(S, 'Prepare');
      FReady := S = lsOk;
    end;
    // Do not request a fresh frame continuously just to populate the selector.
    if FReady and (FLastAcquisition <> FSharing.Acquisitions) and (FSharing.Layout(L) = lsOk) then
    begin
      UpdateMonitors(L);
      FLastAcquisition := FSharing.Acquisitions;
    end;
    if FApplyPending then
    begin
      S := FSharing.ConfigureLive(FPendingLive);
      if S <> lsAgain then
      begin
        FApplyPending := False;
        FStatus.Caption := 'Apply configuration: ' + StatusText(S);
      end;
    end;
    UpdatePeers;
    Stats := FSharing.Stats;
    FPeerStatus.Caption := Format('Peers=%d | acquisitions=%s | sent=%s bytes',
      [FSharing.ClientCount, UIntToStr(FSharing.Acquisitions), UIntToStr(Stats.VideoBytes)]);
    if (FRecordingPath <> '') and not FSharing.Recording then
    begin
      FStatus.Caption := 'Recording stopped; retained .part: ' + StatusText(FSharing.RecordingStatus);
      FRecordingPath := '';
    end;
    if FInvite <> nil then
    begin
      if FInvite.Session <> 0 then
        FSessionText.Text := UIntToStr(QWord(FInvite.Session));
      if FSharing.TakeAdmission(FAdmission, Info) then
      begin
        FInvite := nil;
        if Info.Status <> lsOk then
          FStatus.Caption := 'Invitation: ' + Info.Diagnostic
        else
          FStatus.Caption := 'Transport admitted, peer ' + UIntToStr(Info.PeerID) + ' (authentication follows)';
      end;
    end;
  except
    on E: Exception do
    begin
      FTimer.Enabled := False;
      FStatus.Caption := E.Message;
      FSharing.StopCapture;
    end;
  end;
end;

procedure THost.SelectMonitor(Sender: TObject);
var
  O, P: TLdShareOptions;
begin
  if FUpdatingMonitors or not FReady or (FMonitors.ItemIndex < 0) then
    Exit;
  O := FSelection;
  O.Kind := skEntireDesktop;
  O.DisplayID := 0;
  if FMonitors.ItemIndex > 0 then
  begin
    O.Kind := skDisplay;
    O.DisplayID := FIDs[FMonitors.ItemIndex - 1];
  end;
  P := O;
  P.MaxWidth := 640;
  P.MaxHeight := 360;
  if FSharing.ConfigurePreview(FPreview, P) = lsOk then
    FSelection := O
  else
    FStatus.Caption := 'Selection not currently available';
end;

procedure THost.TogglePreview(Sender: TObject);
begin
  if FSharing <> nil then
    FSharing.EnablePreview(FPreview, FVisible.Checked);
end;

procedure THost.StartShare(Sender: TObject);
var
  Token: RawByteString;
begin
  try
    if not FReady then
      raise ELazDesk.Create('Waiting for an authorized sample');
    if FSharing.State <> shReady then
      raise ELazDesk.Create('Sharing already active or capture closed');
    Require(FSharing.ConfigureShare(FSelection), 'Select share');
    Token := RawByteString(GetEnvironmentVariable('LAZDESK_DEMO_TOKEN'));
    if (Length(Token) < 32) or (Length(Token) > 256) then
      raise ELazDesk.Create('Set LAZDESK_DEMO_TOKEN (32-256 bytes)');
    FSharing.StartDesktopSharing(CreateTokenAuthenticator(Token, [lpView]), CreateFixedAuthorization([lpView]));
    FToken.Text := 'Application token supplied by host (not displayed)';
    FStatus.Caption := 'Share ready; invite an authorized peer';
  except
    on E: Exception do
      FStatus.Caption := E.Message;
  end;
end;

procedure THost.ApplyShare(Sender: TObject);
begin
  if not FReady then
    Exit;
  FPendingLive := FSharing.LiveOptions;
  FPendingLive.Selection := FSelection;
  FPendingLive.Stream.FPS := StrToInt(FFPS.Text);
  FPendingLive.Stream.Quality := StrToInt(FQuality.Text);
  FApplyPending := True;
  FStatus.Caption := 'Configuration queued';
end;

procedure THost.InvitePeer(Sender: TObject);
var
  R, T: RawUtf8;
  SignCert, VerifyCert: ICryptCert;
  S: TLdStatus;
begin
  try
    if FSharing.State <> shSharing then
      raise ELazDesk.Create('Start sharing first');
    if FInvite <> nil then
      raise ELazDesk.Create('One invitation at a time');
    if ParamCount < 3 then
      raise ELazDesk.Create('Usage: sdk_host backend relay-host relay-port');
    R := RawUtf8(GetEnvironmentVariable('LAZDESK_RELAY_SECRET'));
    T := RawUtf8(GetEnvironmentVariable('LAZDESK_TUNNEL_SECRET'));
    RequireHexSecret(R, 'Relay secret');
    RequireHexSecret(T, 'Tunnel secret');
    if SameText(string(R), string(T)) then
      raise ELazDesk.Create('Independent secrets required');
    LoadTunnelCertificatesFromEnvironment(SignCert, VerifyCert);
    FInvite := StartOpenDirect(RawUtf8(ParamStr(2)), RawUtf8(ParamStr(3)), R, T, True, 0, SignCert, VerifyCert);
    S := FSharing.QueueConnection(FInvite as ILdConnectionAttempt, FAdmission);
    if S <> lsOk then
    begin
      FInvite.Cancel;
      FInvite := nil;
      Require(S, 'Queue invitation');
    end;
    FSessionText.Text := '';
    FStatus.Caption := 'Waiting for rendezvous';
  except
    on E: Exception do
      FStatus.Caption := E.Message;
  end;
end;

procedure THost.StopShare(Sender: TObject);
var
  Info: TLdAdmissionInfo;
begin
  FApplyPending := False;
  FSharing.StopSharing;
  UpdatePeers;
  if FInvite <> nil then
  begin
    FSharing.TakeAdmission(FAdmission, Info);
    FInvite := nil;
  end;
  FSessionText.Text := '';
  FToken.Text := '';
  FStatus.Caption := 'Sharing stopped; local preview remains';
end;

procedure THost.FinishRecording;
var
  S: TLdStatus;
  _Name: string;
begin
  if FRecordingPath = '' then
    Exit;
  _Name := FRecordingPath;
  FRecordingPath := '';
  S := FSharing.StopRecording;
  Require(S, 'Recording incomplete; retained .part');
  if FileExists(_Name) or not RenameFile(Name + '.part', _Name) then
    raise ELazDesk.Create('Recording not published; retained .part');
  FStatus.Caption := 'Saved ' + _Name;
end;

procedure THost.ToggleRecording(Sender: TObject);
var
  _Name: string;
begin
  try
    if FRecordingPath <> '' then
      FinishRecording
    else
    begin
      if not FReady then
        raise ELazDesk.Create('Waiting for a sample');
      _Name := Trim(FRecordPath.Text);
      if (Name = '') or FileExists(_Name) or FileExists(_Name + '.part') then
        raise ELazDesk.Create('Choose a new recording path');
      FSharing.StartRecordingFile(_Name + '.part', DefaultRecordingOptions, 10, FSelection);
      FRecordingPath := _Name;
      FStatus.Caption := 'Recording the selected local surface';
    end;
  except
    on E: Exception do
      FStatus.Caption := E.Message;
  end;
end;

procedure THost.CheckClose(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := True;
  try
    FinishRecording;
  except
    on E: Exception do
    begin
      FStatus.Caption := E.Message;
      CanClose := False;
    end;
  end;
end;

var
  HostForm: THost;
begin
  Application.Initialize;
  Application.CreateForm(THost, HostForm);
  Application.Run;
end.


{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, Controls, Classes, StdCtrls, ExtCtrls, Dialogs, SysUtils,
  lazdesk.core, lazdesk.options, lazdesk.sharing, lazdesk.renderer.lcl,
  lazdesk.platform.native, lazdesk.transport, lazdesk.transport.websocket,
  lazdesk.security.mormot, ld_cli;

type
  TServerForm = class(TForm)
  private
    fSharing: TLdSharing;
    fListener: ILdListener;
    fPreview: TLdView;
    fTimer: TTimer;
    fMonitor: TComboBox;
    fStatus, fInvite: TLabel;
    fBar: TPanel;
    fToken: RawByteString;
    fInviteUntil: QWord;
    fIdentity: string;
    fUseTLS: Boolean;
    procedure Tick(Sender: TObject);
    procedure StartClick(Sender: TObject);
    procedure InviteClick(Sender: TObject);
    procedure StopClick(Sender: TObject);
    procedure SelectMonitor(Sender: TObject);
    procedure AddButton(const Title: string; Handler: TNotifyEvent);
    procedure Shutdown;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

constructor TServerForm.Create(AOwner: TComponent);
begin
  inherited CreateNew(AOwner,1);
  fUseTLS := not CliSwitch('no-tls');
  Caption := 'LazDesk - local assistance';
  if not fUseTLS then
    Caption := Caption + ' [UNENCRYPTED TEST]';
  Width := 850;
  Height := 560;
  Position := poScreenCenter;
  fBar := TPanel.Create(Self);
  fBar.Parent := Self;
  fBar.Align := alTop;
  fBar.Height := 38;
  AddButton('Start', @StartClick);
  AddButton('Invite', @InviteClick);
  AddButton('Stop all', @StopClick);
  fMonitor := TComboBox.Create(Self);
  fMonitor.Parent := fBar;
  fMonitor.Align := alLeft;
  fMonitor.Width := 190;
  fMonitor.Style := csDropDownList;
  fMonitor.Items.Add('Primary / authorized');
  fMonitor.Items.Add('Entire authorized desktop');
  fMonitor.ItemIndex := 0;
  fMonitor.OnChange := @SelectMonitor;
  fStatus := TLabel.Create(Self);
  fStatus.Parent := Self;
  fStatus.Align := alBottom;
  fStatus.Caption := 'Stopped. Start explicitly to enable local preview.';
  fInvite := TLabel.Create(Self);
  fInvite.Parent := Self;
  fInvite.Align := alBottom;
  fInvite.Caption := 'No invitation.';
  fPreview := TLdView.Create(Self);
  fPreview.Parent := Self;
  fPreview.Align := alClient;
  fTimer := TTimer.Create(Self);
  fTimer.Enabled := False;
  fTimer.Interval := 15;
  fTimer.OnTimer := @Tick;
end;

procedure TServerForm.AddButton(const Title: string; Handler: TNotifyEvent);
var
  B: TButton;
begin
  B := TButton.Create(Self);
  B.Parent := fBar;
  B.Align := alLeft;
  B.Width := 100;
  B.Caption := Title;
  B.OnClick := Handler;
end;

procedure TServerForm.StartClick(Sender: TObject);
var
  O: TLdOptions;
  Port, Bind, CertFile, KeyFile, Password, AuditPath, DeltaPolicy: string;
begin
  if fSharing <> nil then
    Exit;
  try
    O := DefaultOptions;
    O.Backend := CliValue('backend', O.Backend);
    O.AllowControl := not CliSwitch('view-only');
    O.AllowUnprotected := not fUseTLS;
    O.Monitor := CliInteger('monitor', O.Monitor, -1, LDMaxDisplays);
    O.IncludeCursor := not CliSwitch('no-cursor');
    O.Adaptive := CliSwitch('adaptive');
    O.SeparateCursor := CliSwitch('separate-cursor');
    O.JpegThreads := CliInteger('jpeg-threads', O.JpegThreads, 1, 8);
    O.MaxFramesInFlight := CliInteger('frames-in-flight', O.MaxFramesInFlight, 1, LDMaxFramesInFlight);
    O.VideoKbps := CliInteger('video-kbps',O.VideoKbps,0,1000000);
    O.MaxVideoAgeMs := CliInteger('max-video-age',O.MaxVideoAgeMs,50,5000);
    O.DeltaEstimatePercent := CliInteger('delta-estimate-percent',O.DeltaEstimatePercent,1,100);
    DeltaPolicy := CliValue('delta-policy','estimated');
    if DeltaPolicy='estimated' then O.DeltaPolicy := ldpEstimated
    else if DeltaPolicy='exact' then O.DeltaPolicy := ldpExact
    else if DeltaPolicy='full' then O.DeltaPolicy := ldpFullOnly
    else raise ELazDesk.Create('Invalid delta policy');
    O.ParallelFullFrames := CliSwitch('parallel-full');
    O.IndependentDisplays := CliSwitch('independent-displays');
    O.FPS := CliInteger('fps', O.FPS, 1, 60);
    O.Quality := CliInteger('quality', O.Quality, 1, 100);
    O.MaxWidth := CliInteger('max-width', O.MaxWidth, 0, LDMaxSide);
    O.MaxHeight := CliInteger('max-height', O.MaxHeight, 0, LDMaxSide);
    Bind := CliValue('bind', '127.0.0.1');
    Port := IntToStr(CliInteger('port', 8443, 1, 65535));
    AuditPath := CliValue('audit-dir');
    CertFile := '';
    KeyFile := '';
    Password := '';
    if fUseTLS then
    begin
      CertFile := CliRequired('tls-cert');
      KeyFile := CliRequired('tls-key');
      Password := CliValue('tls-password');
      if not FileExists(CertFile) or not FileExists(KeyFile) then
        raise ELazDesk.Create('TLS certificate/key not found');
    end
    else
      if MessageDlg('TLS is disabled. Credentials, images and input will be sent without encryption. ' +
        'Use only on an isolated test network. Continue?', mtWarning, [mbYes,mbNo],0) <> mrYes then
        Exit;
    fSharing := TLdSharing.Create(O);
    if AuditPath <> '' then
      fSharing.AuditDirectory := AuditPath;
    if O.AllowControl then
      fSharing.EnableClipboard;
    fSharing.Start;
    if O.Monitor = -1 then
      fMonitor.ItemIndex := 1
    else if O.Monitor = 0 then
      fMonitor.ItemIndex := 0
    else if O.Monitor + 1 < fMonitor.Items.Count then
      fMonitor.ItemIndex := O.Monitor + 1
    else
      fMonitor.ItemIndex := -1;
    fSharing.SetPreview(CreateLclRenderer(fPreview));
    fListener := ListenWebSocket(Bind, Port, CertFile, KeyFile,
      RawByteString(Password), 8, fUseTLS);
    fStatus.Caption := SharingStatusText(fSharing.Status) + ': listening on ' + Bind + ':' + Port + '; no remote access until invited.';
    fTimer.Enabled := True;
  except
    on E: Exception do
    begin
      Shutdown;
      ShowMessage(E.Message);
    end;
  end;
end;

procedure TServerForm.InviteClick(Sender: TObject);
var
  Identity, TokenText: string;
begin
  if fSharing = nil then Exit;
  fTimer.Enabled := False;
  try
    Identity := '';
    if not InputQuery('Local viewing consent','Verified helper identity (from your trusted channel)',Identity) then Exit;
    if Trim(Identity) = '' then Exit;
    if MessageDlg('Allow this helper to view the selected desktop? Verify the identity before sharing the token.',
      mtConfirmation,[mbYes,mbNo],0) <> mrYes then Exit;
    fToken := RandomToken;
    fInviteUntil := GetTickCount64 + 60000;
    fIdentity := Identity;
    TokenText := string(fToken);
    fInvite.Caption := 'One pending invitation for ' + Identity + '. Share token privately.';
    InputQuery('Single-use invitation','Copy privately; never send via an untrusted channel',TokenText);
  finally
    fTimer.Enabled := fSharing <> nil;
  end;
end;

procedure TServerForm.SelectMonitor(Sender: TObject);
begin
  if (fSharing = nil) or (fSharing.Status = lssSuspended) or (fMonitor.ItemIndex < 0) then Exit;
  case fMonitor.ItemIndex of
    0: fSharing.Monitor := 0;
    1: fSharing.Monitor := -1;
  else
    fSharing.Monitor := fMonitor.ItemIndex - 1;
  end;
end;

procedure TServerForm.Tick(Sender: TObject);
var
  T: ILdTransport;
  P: TLdPeerInfo;
  D: TLdDisplays;
  I: Integer;
  S: TLdStatus;
  Allow: Boolean;
begin
  fTimer.Enabled := False;
  try
    if fSharing = nil then Exit;
    S := fSharing.Step;
    if not (S in [lsOk,lsAgain]) then
    begin
      fStatus.Caption := SharingStatusText(fSharing.Status) + ': ' + fSharing.LastError;
      Shutdown;
      Exit;
    end;
    fMonitor.Enabled := fSharing.Status <> lssSuspended;
    D := fSharing.Displays;
    if fMonitor.Items.Count <> Length(D)+2 then
    begin
      fMonitor.Items.BeginUpdate;
      try
        while fMonitor.Items.Count > 2 do fMonitor.Items.Delete(2);
        for I := 0 to High(D) do fMonitor.Items.Add(D[I].Name);
        if fSharing.Monitor = -1 then
          fMonitor.ItemIndex := 1
        else if (fSharing.Monitor > 0) and (fSharing.Monitor <= Length(D)) then
          fMonitor.ItemIndex := fSharing.Monitor + 1
        else if fSharing.Monitor = 0 then
          fMonitor.ItemIndex := 0;
      finally
        fMonitor.Items.EndUpdate;
      end;
    end;
    if (fToken <> '') and (GetTickCount64 >= fInviteUntil) then
    begin
      fToken := '';
      fIdentity := '';
      fInvite.Caption := 'Invitation expired.';
    end;
    if (fListener <> nil) and (fListener.Accept(T) = lsOk) then
    begin
      if (fToken = '') or (fSharing.Status = lssSuspended) then T.Close
      else
      begin
        // A pending invitation is consumed by a single channel, even on failure.
        try
          fSharing.AddPeer(T,fToken,fIdentity);
        finally
          fToken := '';
          fIdentity := '';
          fInvite.Caption := 'Invitation consumed.';
        end;
      end;
    end;
    for P in fSharing.Peers do
      if P.ControlRequested then
      begin
        Allow := MessageDlg(P.Identity + ' requests keyboard and mouse control of the WHOLE native session. Allow?',
          mtConfirmation,[mbYes,mbNo],0) = mrYes;
        fSharing.GrantControl(P.ID,Allow);
      end;
    fStatus.Caption := Format('%s: %d peer(s). Audit directory: %s',
      [SharingStatusText(fSharing.Status),fSharing.ClientCount,fSharing.AuditDirectory]);
  except
    on E: Exception do
    begin
      Shutdown;
      ShowMessage(E.Message);
    end;
  end;
  fTimer.Enabled := fSharing <> nil;
end;

procedure TServerForm.Shutdown;
begin
  if fTimer <> nil then fTimer.Enabled := False;
  try
    FreeAndNil(fSharing);
  finally
    if fListener <> nil then fListener.Close;
    fListener := nil;
    fToken := '';
    fIdentity := '';
    if fPreview <> nil then fPreview.Clear;
    if fInvite <> nil then fInvite.Caption := 'No invitation.';
  end;
end;

procedure TServerForm.StopClick(Sender: TObject);
begin
  Shutdown;
  fStatus.Caption := 'Stopped. Local audit files remain available.';
end;

destructor TServerForm.Destroy;
begin
  Shutdown;
  inherited Destroy;
end;

procedure Run;
var
  Main: TServerForm;
begin
  CheckArguments(['backend','bind','port','tls-cert','tls-key','tls-password',
    'audit-dir','monitor','fps','frames-in-flight','jpeg-threads','quality','max-width','max-height',
    'video-kbps','max-video-age','delta-policy','delta-estimate-percent'],
    ['help','no-tls','view-only','no-cursor','adaptive','separate-cursor','parallel-full','independent-displays']);
  if CliSwitch('help') then
  begin
    WriteLn(ExtractFileName(ParamStr(0)), ' [--backend=auto] [--bind=127.0.0.1] [--port=8443]');
    WriteLn('  TLS (default): --tls-cert=FILE --tls-key=FILE [--tls-password=VALUE]');
    WriteLn('  --no-tls       Explicit unencrypted test mode (not for production)');
    WriteLn('  --audit-dir=DIR --monitor=0 --fps=15 --quality=80 --max-width=1920 --max-height=1080');
    WriteLn('  --adaptive --separate-cursor --jpeg-threads=3 --frames-in-flight=3');
    WriteLn('  --video-kbps=0 --max-video-age=250 --delta-policy=estimated --delta-estimate-percent=80');
    WriteLn('  --parallel-full --independent-displays (optional video modes)');
    WriteLn('  --no-cursor    Exclude cursor where supported by the native backend');
    WriteLn('  --view-only    Do not open native input/clipboard services');
    Exit;
  end;
  if CliSwitch('no-tls') and ((CliValue('tls-cert') <> '') or
    (CliValue('tls-key') <> '') or (CliValue('tls-password') <> '')) then
    raise ELazDesk.Create('TLS certificate options cannot be combined with --no-tls');
  Application.Initialize;
  Application.CreateForm(TServerForm, Main);
  Application.Run;
end;

begin
  try
    Run;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, 'Error: ', E.Message);
      ExitCode := 1;
    end;
  end;
end.

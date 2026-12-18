
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, Classes, Controls, ExtCtrls, StdCtrls, Dialogs, SysUtils,
  lazdesk.core, lazdesk.transport.websocket, lazdesk.viewer, lazdesk.viewer.lcl,
  ld_cli;

type
  TClientForm = class(TForm)
  private
    fView: TLdRemoteView;
    fBar: TPanel;
    fStatus: TLabel;
    fDisplays: TComboBox;
    fLayout: TLdDisplayLayout;
    fUpdatingDisplays: Boolean;
    fTimer: TTimer;
    fUseTLS: Boolean;
    procedure Tick(Sender: TObject);
    procedure ConnectClick(Sender: TObject);
    procedure ControlClick(Sender: TObject);
    procedure DisconnectClick(Sender: TObject);
    procedure SelectDisplay(Sender: TObject);
    procedure OpenDisplayClick(Sender: TObject);
    procedure SyncDisplays;
    procedure CloseDisplayWindows;
    procedure DeactivateForm(Sender: TObject);
    procedure Button(const Title: string; Action: TNotifyEvent);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

constructor TClientForm.Create(AOwner: TComponent);
begin
  inherited CreateNew(AOwner,1);
  fUseTLS := not CliSwitch('no-tls');
  OnDeactivate := @DeactivateForm;
  Caption := 'LazDesk - helper';
  if not fUseTLS then
    Caption := Caption + ' [UNENCRYPTED TEST]';
  Width := 1000;
  Height := 660;
  Position := poScreenCenter;
  fBar := TPanel.Create(Self);
  fBar.Parent := Self;
  fBar.Align := alTop;
  fBar.Height := 38;
  Button('Connect',@ConnectClick);
  Button('Request control',@ControlClick);
  Button('Disconnect',@DisconnectClick);
  Button('Open screen',@OpenDisplayClick);
  fDisplays := TComboBox.Create(Self);
  fDisplays.Parent := fBar;
  fDisplays.Align := alLeft;
  fDisplays.Width := 240;
  fDisplays.Style := csDropDownList;
  fDisplays.Items.Add('Entire shared surface');
  fDisplays.ItemIndex := 0;
  fDisplays.OnChange := @SelectDisplay;
  fStatus := TLabel.Create(Self);
  fStatus.Parent := Self;
  fStatus.Align := alBottom;
  fView := TLdRemoteView.Create(Self);
  fView.F11Fullscreen := CliSwitch('f11');
  fView.Parent := Self;
  fView.Align := alClient;
  fTimer := TTimer.Create(Self);
  fTimer.Interval := 15;
  fTimer.OnTimer := @Tick;
  fTimer.Enabled := True;
end;

destructor TClientForm.Destroy;
begin
  if fTimer <> nil then
    fTimer.Enabled := False;
  OnDeactivate := nil;
  CloseDisplayWindows;
  inherited Destroy;
end;

procedure TClientForm.DeactivateForm(Sender: TObject);
begin
  if fView <> nil then
    fView.ReleaseInput;
end;

procedure TClientForm.CloseDisplayWindows;
var
  I: Integer;
begin
  for I := ComponentCount - 1 downto 0 do
    if Components[I] is TLdRemoteForm then
      Components[I].Free;
end;

procedure TClientForm.SyncDisplays;
var
  L: TLdDisplayLayout;
  I, Selected: Integer;
begin
  L := fView.Viewer.Layout;
  if SameDisplayLayout(L, fLayout) then
    Exit;
  fLayout := L;
  Selected := 0;
  if fView.ShowingDisplay then
    Selected := -1;
  fUpdatingDisplays := True;
  fDisplays.Items.BeginUpdate;
  try
    fDisplays.Items.Clear;
    fDisplays.Items.Add('Entire shared surface');
    for I := 0 to High(L.Items) do
    begin
      fDisplays.Items.Add(Format('%s (%dx%d)', [L.Items[I].Name,
        L.Items[I].PixelWidth, L.Items[I].PixelHeight]));
      if fView.ShowingDisplay and (L.Items[I].Id = fView.DisplayID) then
        Selected := I + 1;
    end;
    fDisplays.ItemIndex := Selected;
  finally
    fDisplays.Items.EndUpdate;
    fUpdatingDisplays := False;
  end;
end;

procedure TClientForm.SelectDisplay(Sender: TObject);
var
  I: Integer;
begin
  if fUpdatingDisplays then
    Exit;
  I := fDisplays.ItemIndex;
  if I = 0 then
    fView.ShowDesktop
  else if (I > 0) and (I <= Length(fLayout.Items)) then
    fView.ShowDisplay(fLayout.Items[I - 1].Id);
end;

procedure TClientForm.OpenDisplayClick(Sender: TObject);
var
  I: Integer;
  SelectedID: QWord;
  RemoteWindow: TLdRemoteForm;
begin
  I := fDisplays.ItemIndex - 1;
  if (I < 0) or (I >= Length(fLayout.Items)) then
  begin
    ShowMessage('Select an authorized display first.');
    Exit;
  end;
  SelectedID := fLayout.Items[I].Id;
  for I := 0 to ComponentCount - 1 do
    if Components[I] is TLdRemoteForm then
    begin
      RemoteWindow := TLdRemoteForm(Components[I]);
      if RemoteWindow.RemoteView.DisplayID = SelectedID then
      begin
        RemoteWindow.Show;
        RemoteWindow.BringToFront;
        Exit;
      end;
    end;
  RemoteWindow := TLdRemoteForm.CreateDisplay(Self, fView, SelectedID);
  if not fUseTLS then
    RemoteWindow.Caption := RemoteWindow.Caption + ' [UNENCRYPTED TEST]';
  RemoteWindow.Show;
end;

procedure TClientForm.Button(const Title: string; Action: TNotifyEvent);
var
  B: TButton;
begin
  B := TButton.Create(Self);
  B.Parent := fBar;
  B.Align := alLeft;
  B.Width := 120;
  B.Caption := Title;
  B.OnClick := Action;
end;

procedure TClientForm.ConnectClick(Sender: TObject);
var
  Host, Port, Token, CA: string;
begin
  fTimer.Enabled := False;
  try
    try
      Host := CliValue('host', '127.0.0.1');
      Port := IntToStr(CliInteger('port', 8443, 1, 65535));
      Token := CliRequired('token');
      CA := CliValue('tls-ca');
      if (Length(Token) < 32) or (Length(Token) > 256) then
        raise ELazDesk.Create('Invitation token must be 32-256 bytes');
      if not fUseTLS then
        if MessageDlg('TLS is disabled. Credentials, images and input will be sent without encryption. ' +
          'Use only on an isolated test network. Continue?', mtWarning, [mbYes,mbNo],0) <> mrYes then
          Exit;
      CloseDisplayWindows;
      fView.Viewer.Disconnect;
      fView.ShowDesktop;
      fDisplays.ItemIndex := 0;
      SyncDisplays;
      fView.Viewer.AllowUnprotected := not fUseTLS;
      fView.Viewer.Connect(ConnectWebSocket(Host, Port, CA, fUseTLS), RawByteString(Token));
    except
      on E: Exception do
        ShowMessage(E.Message);
    end;
  finally
    Token := '';
    fTimer.Enabled := True;
  end;
end;

procedure TClientForm.ControlClick(Sender: TObject);
begin
  if fView.Viewer.RequestControl <> lsOk then
    ShowMessage('Wait for a displayed frame before requesting control.')
  else
    fView.SetFocus;
end;

procedure TClientForm.DisconnectClick(Sender: TObject);
begin
  CloseDisplayWindows;
  fView.Viewer.Disconnect;
  fView.ShowDesktop;
  fDisplays.ItemIndex := 0;
  SyncDisplays;
end;

procedure TClientForm.Tick(Sender: TObject);
begin
  fView.Viewer.Step;
  SyncDisplays;
  case fView.Viewer.State of
    vsDisconnected: fStatus.Caption := 'Disconnected: ' + fView.Viewer.LastError;
    vsAuthenticating: fStatus.Caption := 'Authenticating...';
    vsConnected:
      if fView.Viewer.StreamState = lvsSuspended then fStatus.Caption := 'Desktop unavailable - connected'
      else if fView.Viewer.StreamState = lvsPaused then fStatus.Caption := 'Paused'
      else if fView.Viewer.ControlEnabled then fStatus.Caption := 'Control granted (all open views share one grant)'
      else if fView.Viewer.ControlPending then fStatus.Caption := 'Waiting for local consent'
      else fStatus.Caption := 'View only';
  end;
  if fView.ShowingDisplay and (fDisplays.ItemIndex < 0) and
     (fView.Viewer.State = vsConnected) then
    fStatus.Caption := fStatus.Caption + ' - selected display unavailable';
end;

procedure Run;
var
  Main: TClientForm;
begin
  CheckArguments(['host','port','token','tls-ca'], ['help','no-tls','f11']);
  if CliSwitch('help') then
  begin
    WriteLn(ExtractFileName(ParamStr(0)), ' [--host=127.0.0.1] [--port=8443] --token=TOKEN');
    WriteLn('  --f11          Toggle local full screen with F11');
    WriteLn('  TLS (default): [--tls-ca=FILE] (system trust store if omitted)');
    WriteLn('  --no-tls       Explicit unencrypted test mode (not for production)');
    Exit;
  end;
  if CliSwitch('no-tls') and (CliValue('tls-ca') <> '') then
    raise ELazDesk.Create('--tls-ca cannot be combined with --no-tls');
  CliRequired('token');
  Application.Initialize;
  Application.CreateForm(TClientForm, Main);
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

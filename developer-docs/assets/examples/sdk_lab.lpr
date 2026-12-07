program sdk_lab;

{$mode objfpc}{$H+}{$B-}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Interfaces,
  Forms,
  Controls,
  Classes,
  ExtCtrls,
  StdCtrls,
  Dialogs,
  SysUtils,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.capture.selection,
  lazdesk.codec.jpeg,
  lazdesk.settings,
  lazdesk.sharing,
  lazdesk.viewer,
  lazdesk.transport,
  lazdesk.transport.memory,
  lazdesk.security,
  lazdesk.session.types,
  lazdesk.renderer.lcl;

const
  /// For in-process memory channels only; not a credential for a socket.
  DemoToken = 'sdk-lab-in-process-only-token-001';

type
  /// A complete owner-thread integration lab using only synthetic pixels.
  // Preview, peers and an independent recorder share a single source.
  TLab = class(TForm)
  private
    FSharing: TLdSharing;
    FPreview: ILdCapture;
    FView: array[0..2] of TLdView;
    FViewer: array[0..1] of TLdViewer;
    FPeerID: array[0..1] of QWord;
    FTimer: TTimer;
    FStatus, FMessage: TLabel;
    FMonitor, FFPS, FQuality: TComboBox;
    FPreviewEnabled: TCheckBox;
    FLayout: TLdDisplayLayout;
    FSelection: TLdShareOptions;
    FRequested: TLdLiveSharingOptions;
    FReady, FUpdating, FConfigurePending, FRecording: Boolean;
    FRecordPath: string;
    FBudget: ILdQueueBudget;
    procedure AddButton(Parent: TWinControl; X, Y, W: Integer;
      const CaptionText: string; Handler: TNotifyEvent);
    function AddView(Parent: TWinControl; Alignment: TAlign; W: Integer;
      const CaptionText: string): TLdView;
    procedure Tick(Sender: TObject);
    procedure SelectPreview(Sender: TObject);
    procedure TogglePreview(Sender: TObject);
    procedure StartStop(Sender: TObject);
    procedure ApplySelection(Sender: TObject);
    procedure ConnectA(Sender: TObject);
    procedure ConnectB(Sender: TObject);
    procedure TogglePeer(Index: Integer);
    procedure DropPeer(Index: Integer);
    procedure PauseResume(Sender: TObject);
    procedure RecordClick(Sender: TObject);
    procedure FinishRecording;
    procedure CheckClose(Sender: TObject; var CanClose: Boolean);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

procedure TLab.AddButton(Parent: TWinControl; X, Y, W: Integer;
  const CaptionText: string; Handler: TNotifyEvent);
var
  B: TButton;
begin
  B := TButton.Create(Self);
  B.Parent := Parent;
  B.SetBounds(X, Y, W, 28);
  B.Caption := CaptionText;
  B.OnClick := Handler;
end;

function TLab.AddView(Parent: TWinControl; Alignment: TAlign; W: Integer;
  const CaptionText: string): TLdView;
var
  P: TPanel;
  L: TLabel;
begin
  P := TPanel.Create(Self);
  P.Parent := Parent;
  P.Align := Alignment;
  P.Width := W;
  L := TLabel.Create(Self);
  L.Parent := P;
  L.Align := alTop;
  L.Caption := CaptionText;
  Result := TLdView.Create(Self);
  Result.Parent := P;
  Result.Align := alClient;
end;

constructor TLab.Create(AOwner: TComponent);
var
  Bar, Body: TPanel;
  O: TLdSharingOptions;
begin
  inherited CreateNew(AOwner, 1);
  Caption := 'LazDesk SDK laboratory - synthetic, view only, no sockets';
  Width := 1250;
  Height := 680;
  Bar := TPanel.Create(Self);
  Bar.Parent := Self;
  Bar.Align := alTop;
  Bar.Height := 116;
  FMonitor := TComboBox.Create(Self);
  FMonitor.Parent := Bar;
  FMonitor.SetBounds(8, 8, 210, 28);
  FMonitor.Style := csDropDownList;
  FMonitor.OnChange := @SelectPreview;
  FPreviewEnabled := TCheckBox.Create(Self);
  FPreviewEnabled.Parent := Bar;
  FPreviewEnabled.SetBounds(228, 8, 105, 28);
  FPreviewEnabled.Caption := 'Preview';
  FPreviewEnabled.Checked := True;
  FPreviewEnabled.OnChange := @TogglePreview;
  AddButton(Bar, 340, 8, 120, 'Start / stop', @StartStop);
  AddButton(Bar, 468, 8, 120, 'Pause / resume', @PauseResume);
  AddButton(Bar, 596, 8, 130, 'Viewer A on/off', @ConnectA);
  AddButton(Bar, 734, 8, 130, 'Viewer B on/off', @ConnectB);
  AddButton(Bar, 872, 8, 150, 'Local recording', @RecordClick);
  FFPS := TComboBox.Create(Self);
  FFPS.Parent := Bar;
  FFPS.SetBounds(8, 45, 80, 28);
  FFPS.Style := csDropDownList;
  FFPS.Items.Add('5');
  FFPS.Items.Add('10');
  FFPS.Items.Add('15');
  FFPS.ItemIndex := 1;
  FFPS.Hint := 'Remote maximum FPS';
  FFPS.ShowHint := True;
  FQuality := TComboBox.Create(Self);
  FQuality.Parent := Bar;
  FQuality.SetBounds(96, 45, 80, 28);
  FQuality.Style := csDropDownList;
  FQuality.Items.Add('50');
  FQuality.Items.Add('65');
  FQuality.Items.Add('80');
  FQuality.ItemIndex := 2;
  FQuality.Hint := 'JPEG quality';
  FQuality.ShowHint := True;
  AddButton(Bar, 184, 45, 230, 'Apply screen / FPS / quality', @ApplySelection);
  FMessage := TLabel.Create(Self);
  FMessage.Parent := Bar;
  FMessage.SetBounds(422, 50, 785, 20);
  FMessage.Caption := 'Waiting for first sample';
  FStatus := TLabel.Create(Self);
  FStatus.Parent := Bar;
  FStatus.SetBounds(8, 84, 1210, 20);
  Body := TPanel.Create(Self);
  Body.Parent := Self;
  Body.Align := alClient;
  FView[0] := AddView(Body, alLeft, 405, 'Local preview (pending selection)');
  FView[1] := AddView(Body, alLeft, 405, 'Viewer A (applied selection)');
  FView[2] := AddView(Body, alClient, 405, 'Viewer B (applied selection)');

  O := DefaultSharingOptions(ppBalanced);
  O.Capture.Backend := 'synthetic-dual';
  O.Stream.FPS := 10;
  O.MaxPeers := 2;
  O.PreviewMaxFPS := 5;
  FBudget := CreateQueueBudget(64 * 1024 * 1024);
  O.ResourceBudget := FBudget;
  FSelection := O.Selection;
  FSharing := TLdSharing.Create(O);
  FPreview := FSharing.CreatePreview(CreateLclRenderer(FView[0]));
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 15;
  FTimer.OnTimer := @Tick;
  FTimer.Enabled := True;
  OnCloseQuery := @CheckClose;
end;

procedure TLab.SelectPreview(Sender: TObject);
var
  O, PreviewOptions: TLdShareOptions;
  S: TLdStatus;
begin
  if not FReady or FUpdating or (FMonitor.ItemIndex < 0) then
    Exit;
  O := FSelection;
  O.Kind := skEntireDesktop;
  O.DisplayID := 0;
  if FMonitor.ItemIndex > 0 then
  begin
    O.Kind := skDisplay;
    O.DisplayID := FLayout.Items[FMonitor.ItemIndex - 1].Id;
  end;
  PreviewOptions := O;
  PreviewOptions.MaxWidth := 640;
  PreviewOptions.MaxHeight := 360;
  S := FSharing.ConfigurePreview(FPreview, PreviewOptions);
  if S = lsOk then
    FSelection := O;
  FMessage.Caption := 'Preview selection: ' + StatusText(S);
end;

procedure TLab.TogglePreview(Sender: TObject);
begin
  if FSharing <> nil then
    FMessage.Caption := 'Preview: ' + StatusText(FSharing.EnablePreview(FPreview,
      FPreviewEnabled.Checked));
end;

procedure TLab.StartStop(Sender: TObject);
begin
  if not FReady then
    Exit;
  try
    if FSharing.State in [shSharing, shPaused] then
    begin
      FConfigurePending := False;
      DropPeer(0);
      DropPeer(1);
      FSharing.StopSharing;
      FMessage.Caption := 'Network stopped; local preview/recording remain';
    end
    else if FSharing.State = shReady then
    begin
      Require(FSharing.Prepare, 'Prepare');
      Require(FSharing.ConfigureShare(FSelection), 'Initial selection');
      FSharing.StartConfiguredSharing(CreateJpegEncoder(80, 1, jbPascal),
        CreateTokenAuthenticator(DemoToken, [lpView]),
        CreateFixedAuthorization([lpView]));
      FMessage.Caption := 'Share started; attach either memory viewer';
    end;
  except
    on E: Exception do
      FMessage.Caption := E.Message;
  end;
end;

procedure TLab.ApplySelection(Sender: TObject);
begin
  if not FReady then
    Exit;
  FRequested := FSharing.LiveOptions;
  FRequested.Selection := FSelection;
  FRequested.Stream.FPS := StrToInt(FFPS.Text);
  FRequested.Stream.Quality := StrToInt(FQuality.Text);
  FConfigurePending := True;
  FMessage.Caption := 'Configuration queued; waiting for encoder if necessary';
end;

procedure TLab.TogglePeer(Index: Integer);
var
  A, B: ILdTransport;
  Options: TLdViewerOptions;
begin
  try
    if FViewer[Index] <> nil then
    begin
      DropPeer(Index);
      Exit;
    end;
    if not (FSharing.State in [shSharing, shPaused]) then
      raise ELazDesk.Create('Start sharing first');
    CreateMemoryPair(A, B, 32);
    Require(FSharing.TryAddConnection(OwnTransport(A), FPeerID[Index]), 'Admit memory peer');
    Options := DefaultViewerOptions;
    Options.Requested := [lpView];
    FViewer[Index] := TLdViewer.Create(CreateLclRenderer(FView[Index + 1]), Options);
    FViewer[Index].Connect(OwnTransport(B), DemoToken);
    FMessage.Caption := 'Peer ' + UIntToStr(FPeerID[Index]) + ' admitted';
  except
    on E: Exception do
    begin
      DropPeer(Index);
      FMessage.Caption := E.Message;
    end;
  end;
end;

procedure TLab.DropPeer(Index: Integer);
begin
  if (FSharing <> nil) and (FPeerID[Index] <> 0) then
    FSharing.RemovePeer(FPeerID[Index]);
  FPeerID[Index] := 0;
  FreeAndNil(FViewer[Index]);
  if FView[Index + 1] <> nil then
    FView[Index + 1].Clear;
end;

procedure TLab.ConnectA(Sender: TObject);
begin
  TogglePeer(0);
end;

procedure TLab.ConnectB(Sender: TObject);
begin
  TogglePeer(1);
end;

procedure TLab.PauseResume(Sender: TObject);
begin
  case FSharing.State of
    shSharing: FSharing.PauseSharing;
    shPaused: FSharing.ResumeSharing;
  end;
end;

procedure TLab.RecordClick(Sender: TObject);
var
  Dialog: TSaveDialog;
  RO: TLdRecordingOptions;
begin
  if not FReady then
    Exit;
  try
    if FRecording then
      FinishRecording
    else
    begin
      Dialog := TSaveDialog.Create(Self);
      try
        Dialog.Filter := 'LazDesk recording (*.ldrec)|*.ldrec';
        Dialog.DefaultExt := 'ldrec';
        Dialog.FileName := 'sdk-lab.ldrec';
        if not Dialog.Execute then
          Exit;
        FRecordPath := Dialog.FileName;
      finally
        Dialog.Free;
      end;
      if FileExists(FRecordPath) or FileExists(FRecordPath + '.part') then
        raise ELazDesk.Create('Choose an unused path');
      RO := DefaultRecordingOptions;
      RO.Codec := lcRle;
      RO.Quality := 0;
      FSharing.StartRecordingFile(FRecordPath + '.part', RO, 5, FSelection);
      FRecording := True;
      FMessage.Caption := 'Independent recording started';
    end;
  except
    on E: Exception do
      FMessage.Caption := E.Message;
  end;
end;

procedure TLab.FinishRecording;
var
  S: TLdStatus;
begin
  if not FRecording then
    Exit;
  S := FSharing.StopRecording;
  FRecording := False;
  Require(S, 'Recording finalization; .part retained on error');
  if FileExists(FRecordPath) or not RenameFile(FRecordPath + '.part', FRecordPath) then
    raise ELazDesk.Create('Recording not published; retained .part');
  FMessage.Caption := 'Saved ' + FRecordPath;
end;

procedure TLab.Tick(Sender: TObject);
var
  S: TLdStatus;
  I: Integer;
  Stats: TLdServerStats;
  Memory: TLdQueueBudgetStats;
begin
  try
    S := FSharing.Step;
    if not (S in [lsOk, lsAgain, lsFull]) then
      Require(S, FSharing.LastError.Message);
    if not FReady and (FSharing.Prepare = lsOk) and (FSharing.Layout(FLayout) = lsOk) then
    begin
      FUpdating := True;
      try
        FMonitor.Items.Clear;
        FMonitor.Items.Add('Entire desktop');
        for I := 0 to High(FLayout.Items) do
          FMonitor.Items.Add(FLayout.Items[I].Name);
        FMonitor.ItemIndex := 0;
        FReady := True;
      finally
        FUpdating := False;
      end;
      FMessage.Caption := 'Ready';
    end;
    if FConfigurePending then
    begin
      S := FSharing.ConfigureLive(FRequested);
      if S <> lsAgain then
      begin
        FConfigurePending := False;
        FMessage.Caption := 'Apply configuration: ' + StatusText(S);
      end;
    end;
    for I := 0 to High(FViewer) do
      if FViewer[I] <> nil then
      begin
        S := FViewer[I].Step;
        if not (S in [lsOk, lsAgain]) then
        begin
          FMessage.Caption := 'Viewer closed: ' + FViewer[I].LastError.Message;
          DropPeer(I);
        end
        else if FViewer[I].DesktopPaused then
          FView[I + 1].Clear;
      end;
    if FRecording and not FSharing.Recording then
    begin
      FRecording := False;
      FMessage.Caption := 'Recording failed; retained .part: ' + StatusText(FSharing.RecordingStatus);
    end;
    Stats := FSharing.Stats;
    Memory := FBudget.Stats;
    FStatus.Caption := Format('Acquisitions=%s | Peers=%d | Full=%s | Delta=%s | Queued budget=%s / %s bytes',
      [UIntToStr(FSharing.Acquisitions), FSharing.ClientCount, UIntToStr(Stats.FullFrames),
       UIntToStr(Stats.DeltaFrames), UIntToStr(Memory.Used), UIntToStr(Memory.Limit)]);
  except
    on E: Exception do
    begin
      FTimer.Enabled := False;
      FSharing.StopCapture;
      DropPeer(0);
      DropPeer(1);
      FRecording := False;
      FMessage.Caption := 'Context stopped: ' + E.Message;
    end;
  end;
end;

procedure TLab.CheckClose(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := True;
  try
    FinishRecording;
  except
    on E: Exception do
    begin
      FMessage.Caption := E.Message;
      CanClose := False;
    end;
  end;
end;

destructor TLab.Destroy;
begin
  if FTimer <> nil then
    FTimer.Enabled := False;
  DropPeer(0);
  DropPeer(1);
  FreeAndNil(FSharing);
  FPreview := nil;
  FBudget := nil;
  inherited Destroy;
end;

var
  Lab: TLab;
begin
  Application.Initialize;
  Application.CreateForm(TLab, Lab);
  Application.Run;
end.

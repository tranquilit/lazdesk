program preview_record;

{$mode objfpc}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Interfaces,
  Forms,
  Controls,
  ExtCtrls,
  StdCtrls,
  Dialogs,
  Classes,
  SysUtils,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.codec,
  lazdesk.codec.jpeg,
  lazdesk.capture.selection,
  lazdesk.settings,
  lazdesk.sharing,
  lazdesk.renderer.lcl;

type
  // One source, two independent destinations:
  // full-resolution local preview and resized JPEG recording.
  TPreviewRecorder = class(TForm)
  private
    fSharing: TLdSharing;
    fPreview: ILdCapture;
    fRecording: Boolean;
    fView: TLdView;
    fTimer: TTimer;
    fButton: TButton;
    fLabel: TLabel;
    fSaveDialog: TSaveDialog;
    fFileName: string;
    procedure FinishRecording;
    procedure ToggleRecording(Sender: TObject);
    procedure Tick(Sender: TObject);
    procedure CheckClose(Sender: TObject; var CanClose: Boolean);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

constructor TPreviewRecorder.Create(AOwner: TComponent);
var
  Bar: TPanel;
  Options: TLdSharingOptions;
begin
  inherited CreateNew(AOwner, 1);
  Caption := 'Local preview + JPEG recording (synthetic)';
  Width := 850;
  Height := 550;
  fFileName := 'preview.ldrec';
  if ParamCount >= 1 then
    fFileName := ParamStr(1);

  Bar := TPanel.Create(Self);
  Bar.Parent := Self;
  Bar.Align := alTop;
  Bar.Height := 42;
  fButton := TButton.Create(Bar);
  fButton.Parent := Bar;
  fButton.SetBounds(8, 8, 145, 26);
  fButton.Caption := 'Start recording';
  fButton.OnClick := @ToggleRecording;
  fLabel := TLabel.Create(Bar);
  fLabel.Parent := Bar;
  fLabel.SetBounds(165, 13, 600, 20);
  fLabel.Caption := 'Preview only';
  fSaveDialog := TSaveDialog.Create(Self);
  fSaveDialog.Filter := 'LazDesk recording (*.ldrec)|*.ldrec';
  fSaveDialog.DefaultExt := 'ldrec';
  fSaveDialog.FileName := fFileName;

  fView := TLdView.Create(Self);
  fView.Parent := Self;
  fView.Align := alClient;
  Options := DefaultSharingOptions;
  Options.Capture.Backend := 'synthetic';
  fSharing := TLdSharing.Create(CreateSyntheticCapture(640, 360), Options, True);
  fPreview := fSharing.CreatePreview(CreateLclRenderer(fView));

  fTimer := TTimer.Create(Self);
  fTimer.Interval := 20;
  fTimer.OnTimer := @Tick;
  fTimer.Enabled := True;
  OnCloseQuery := @CheckClose;
end;

procedure TPreviewRecorder.FinishRecording;
var
  Status: TLdStatus;
begin
  if not fRecording then
    Exit;
  Status := fSharing.StopRecording;
  fRecording := False;
  Require(Status, 'finish recording');
  if FileExists(fFileName) or not RenameFile(fFileName + '.part', fFileName) then
    raise ELazDesk.Create('Cannot publish recording; retained ' + fFileName + '.part');
end;

procedure TPreviewRecorder.ToggleRecording(Sender: TObject);
var
  Options: TLdShareOptions;
  RO: TLdRecordingOptions;
begin
  fTimer.Enabled := False;
  try
    if not fRecording then
    begin
      if not fSaveDialog.Execute then
      begin
        fTimer.Enabled := True;
        Exit;
      end;
      fFileName := fSaveDialog.FileName;
      if FileExists(fFileName) or FileExists(fFileName + '.part') then
      begin
        fLabel.Caption := 'File or .part exists; choose a different file';
        fTimer.Enabled := True;
        Exit;
      end;
      Options := Default(TLdShareOptions);
      Options.MaxWidth := 320;
      Options.MaxHeight := 180;
      RO := DefaultRecordingOptions;
      fSharing.StartRecordingFile(fFileName + '.part', RO, 10, Options);
      fRecording := True;
      fButton.Caption := 'Stop recording';
      fLabel.Caption := 'Recording to ' + ExpandFileName(fFileName);
    end
    else
    begin
      FinishRecording;
      fButton.Caption := 'Start recording';
      fLabel.Caption := 'Recording saved; preview continues';
    end;
    fTimer.Enabled := True;
  except
    on E: Exception do
    begin
      // Do not turn a failed write into a successful-looking recording.
      fSharing.StopRecording;
      fRecording := False;
      fLabel.Caption := 'Error: ' + E.Message;
      fButton.Caption := 'Start recording';
      fTimer.Enabled := True;
    end;
  end;
end;

procedure TPreviewRecorder.Tick(Sender: TObject);
var
  S: TLdStatus;
begin
  try
    S := fSharing.Step;
    if not (S in [lsOk, lsAgain, lsFull]) then
      Require(S, 'preview/record');
    if fRecording and not fSharing.Recording then
    begin
      fRecording := False;
      fButton.Caption := 'Start recording';
      fLabel.Caption := 'Recording failed; retained .part: ' + StatusText(fSharing.RecordingStatus);
    end;
  except
    on E: Exception do
    begin
      fTimer.Enabled := False;
      fSharing.StopCapture;
      fRecording := False;
      fButton.Enabled := False;
      fLabel.Caption := 'Stopped: ' + E.Message;
    end;
  end;
end;

procedure TPreviewRecorder.CheckClose(Sender: TObject; var CanClose: Boolean);
begin
  fTimer.Enabled := False;
  CanClose := True;
  try
    FinishRecording;
  except
    on E: Exception do
    begin
      fLabel.Caption := 'Incomplete recording: ' + E.Message;
      fButton.Enabled := False;
      CanClose := False;  // show the error before permitting a second close
    end;
  end;
end;

destructor TPreviewRecorder.Destroy;
begin
  if fTimer <> nil then
    fTimer.Enabled := False;
  FreeAndNil(fSharing);
  fPreview := nil;
  inherited Destroy;
end;

var
  PreviewForm: TPreviewRecorder;
begin
  Application.Initialize;
  Application.CreateForm(TPreviewRecorder, PreviewForm);
  Application.Run;
end.

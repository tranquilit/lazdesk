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
  lazdesk.processing,
  lazdesk.codec,
  lazdesk.codec.jpeg,
  lazdesk.pipeline,
  lazdesk.recording,
  lazdesk.renderer.lcl;

type
  // One source, two independent destinations:
  // full-resolution local preview and resized JPEG recording.
  TPreviewRecorder = class(TForm)
  private
    fCapture: ILdCapture;
    fWriter: ILdRecordingWriter;
    fPipeline: TLdPipeline;
    fView: TLdView;
    fTimer: TTimer;
    fButton: TButton;
    fLabel: TLabel;
    fSaveDialog: TSaveDialog;
    fFileName: string;
    fFrames: Integer;
    procedure BuildPipeline;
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
  fCapture := CreateSyntheticCapture(640, 360);
  BuildPipeline;

  fTimer := TTimer.Create(Self);
  fTimer.Interval := 100;
  fTimer.OnTimer := @Tick;
  fTimer.Enabled := True;
  OnCloseQuery := @CheckClose;
end;

procedure TPreviewRecorder.BuildPipeline;
var
  RecordBranch: ILdFrameSink;
  EncodedSink: ILdEncodedSink;
begin
  FreeAndNil(fPipeline);
  fPipeline := TLdPipeline.Create(fCapture);
  fPipeline.AddSink(CreateLclRenderer(fView));
  if fWriter <> nil then
  begin
    // Only the recording branch is resized. No second capture is needed.
    EncodedSink := fWriter;
    RecordBranch := TLdEncodeSink.Create(
      CreateJpegEncoder(80, 1, jbPascal), EncodedSink);
    RecordBranch := TLdProcessSink.Create(CreateResize(320, 180), RecordBranch);
    fPipeline.AddSink(RecordBranch);
  end;
end;

procedure TPreviewRecorder.FinishRecording;
var
  Status: TLdStatus;
begin
  if fWriter = nil then
    Exit;
  // Release the branch and its encoder, then write the validated end marker.
  FreeAndNil(fPipeline);
  try
    Status := fWriter.Finish;
  finally
    fWriter := nil;
  end;
  Require(Status, 'finish recording');
  if FileExists(fFileName) or not RenameFile(fFileName + '.part', fFileName) then
    raise ELazDesk.Create('Cannot publish recording; retained ' + fFileName + '.part');
end;

procedure TPreviewRecorder.ToggleRecording(Sender: TObject);
begin
  fTimer.Enabled := False;
  try
    if fWriter = nil then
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
      fWriter := CreateRecordingWriter(fFileName + '.part');
      fFrames := 0;
      BuildPipeline;
      fButton.Caption := 'Stop recording';
      fLabel.Caption := 'Recording to ' + ExpandFileName(fFileName);
    end
    else
    begin
      FinishRecording;
      BuildPipeline;
      fButton.Caption := 'Start recording';
      fLabel.Caption := IntToStr(fFrames) + ' frames saved; preview continues';
    end;
    fTimer.Enabled := True;
  except
    on E: Exception do
    begin
      // Do not turn a failed write into a successful-looking recording.
      FreeAndNil(fPipeline);
      fWriter := nil;
      fLabel.Caption := 'Error: ' + E.Message;
      fButton.Enabled := False;
    end;
  end;
end;

procedure TPreviewRecorder.Tick(Sender: TObject);
begin
  try
    Require(fPipeline.Step, 'preview/record');
    if fWriter <> nil then
    begin
      Inc(fFrames);
      fLabel.Caption := 'Recording: ' + IntToStr(fFrames) + ' frames';
    end;
  except
    on E: Exception do
    begin
      fTimer.Enabled := False;
      FreeAndNil(fPipeline);
      fWriter := nil;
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
      CanClose := False; // show the error before permitting a second close
    end;
  end;
end;

destructor TPreviewRecorder.Destroy;
begin
  if fTimer <> nil then
    fTimer.Enabled := False;
  FreeAndNil(fPipeline);
  fWriter := nil;
  if fCapture <> nil then
    fCapture.Close;
  fCapture := nil;
  inherited Destroy;
end;

var
  PreviewForm: TPreviewRecorder;
begin
  Application.Initialize;
  Application.CreateForm(TPreviewRecorder, PreviewForm);
  Application.Run;
end.

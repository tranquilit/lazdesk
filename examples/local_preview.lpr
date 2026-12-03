program local_preview;

{$mode objfpc}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Interfaces,
  Forms,
  ExtCtrls,
  Controls,
  Classes,
  SysUtils,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.capture.worker,
  lazdesk.platform.native,
  lazdesk.pipeline,
  lazdesk.renderer.lcl;

type
  // Local preview, without compression or network. A synthetic source can
  // be owned by a worker; native capture remains on the LCL owner thread.
  TPreview = class(TForm)
  private
    fPipeline: TLdPipeline;
    fTimer: TTimer;
    fCapture: ILdCapture;
    fView: TLdView;
    procedure Tick(Sender: TObject);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

constructor TPreview.Create(AOwner: TComponent);
var
  Options: TLdCaptureOptions;
begin
  inherited CreateNew(AOwner, 1);
  Width := 800;
  Height := 600;
  Options := DefaultCaptureOptions;
  Options.Backend := 'synthetic';
  if ParamCount >= 1 then
    Options.Backend := ParamStr(1);
  if ParamCount >= 2 then
    Options.Monitor := StrToInt(ParamStr(2));

  if Options.Backend = 'synthetic' then
    fCapture := CreateThreadedCapture(Options)
  else
    fCapture := CreateCapture(Options);
  Caption := 'Local preview - ' + Options.Backend;

  fView := TLdView.Create(Self);
  fView.Parent := Self;
  fView.Align := alClient;

  fPipeline := TLdPipeline.Create(fCapture);
  fPipeline.AddSink(CreateLclRenderer(fView));

  fTimer := TTimer.Create(Self);
  fTimer.Interval := 67;
  fTimer.OnTimer := @Tick;
  fTimer.Enabled := True;
end;

destructor TPreview.Destroy;
begin
  if fTimer <> nil then
    fTimer.Enabled := False;
  // Release sinks before destroying their visual targets.
  FreeAndNil(fPipeline);
  if fCapture <> nil then
    fCapture.Close;
  fCapture := nil;
  inherited Destroy;
end;

procedure TPreview.Tick(Sender: TObject);
var
  Status: TLdStatus;
begin
  try
    Status := fPipeline.Step;
    if Status in [lsOk, lsAgain] then
      Exit;
    fTimer.Enabled := False;
    Caption := 'Capture stopped: ' + StatusText(Status);
  except
    on E: Exception do
    begin
      fTimer.Enabled := False;
      Caption := 'Capture error: ' + E.Message;
    end;
  end;
end;

var
  PreviewForm: TPreview;
begin
  Application.Initialize;
  Application.CreateForm(TPreview, PreviewForm);
  Application.Run;
end.

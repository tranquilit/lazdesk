program preview;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, Controls, Classes, ExtCtrls, SysUtils,
  lazdesk.core, lazdesk.options, lazdesk.sharing, lazdesk.renderer.lcl,
  lazdesk.platform.native;

type
  TPreviewForm = class(TForm)
  private
    fSharing: TLdSharing;
    fTimer: TTimer;
    procedure Tick(Sender: TObject);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

constructor TPreviewForm.Create(AOwner: TComponent);
var
  O: TLdOptions;
  V: TLdView;
begin
  inherited CreateNew(AOwner,1);
  Caption := 'LazDesk local preview';
  Width := 850;
  Height := 500;
  O := DefaultOptions;
  if ParamStr(1) <> '' then O.Backend := ParamStr(1) else O.Backend := 'synthetic-dual';
  fSharing := TLdSharing.Create(O);
  V := TLdView.Create(Self);
  V.Parent := Self;
  V.Align := alClient;
  fSharing.Start;
  fSharing.SetPreview(CreateLclRenderer(V));
  fTimer := TTimer.Create(Self);
  fTimer.Interval := 15;
  fTimer.OnTimer := @Tick;
end;

procedure TPreviewForm.Tick(Sender: TObject);
begin
  if not (fSharing.Step in [lsOk,lsAgain]) then
  begin
    fTimer.Enabled := False;
    Caption := fSharing.LastError;
  end;
end;

destructor TPreviewForm.Destroy;
begin
  if fTimer <> nil then fTimer.Enabled := False;
  fSharing.Free;
  inherited Destroy;
end;

var Main: TPreviewForm;
begin
  Application.Initialize;
  Application.CreateForm(TPreviewForm,Main);
  Application.Run;
end.

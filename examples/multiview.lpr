program multiview;

{$mode objfpc}
{$H+}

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
  SysUtils,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.renderer.lcl;

type
  // One captured surface and three local views. Secondary views only borrow
  // the primary's surface; no additional encoder, transport or capture.
  TMultiViewDemo = class(TForm)
  private
    fCapture: ILdCapture;
    fProvider: ILdCaptureLayout;
    fMain, fLeft, fRight: TLdView;
    fStatus: TLabel;
    fTimer: TTimer;
    fLayoutReady: Boolean;
    procedure Tick(Sender: TObject);
    procedure ViewClick(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    function AddView(AParent: TWinControl; AAlign: TAlign;
      const ACaption: string; ASize: Integer): TLdView;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

function TMultiViewDemo.AddView(AParent: TWinControl; AAlign: TAlign;
  const ACaption: string; ASize: Integer): TLdView;
var
  Group: TGroupBox;
begin
  Group := TGroupBox.Create(Self);
  Group.Parent := AParent;
  Group.Align := AAlign;
  Group.Caption := ACaption;
  if AAlign = alTop then
    Group.Height := ASize
  else if AAlign = alLeft then
    Group.Width := ASize;
  Result := TLdView.Create(Group);
  Result.Parent := Group;
  Result.Align := alClient;
  Result.OnMouseDown := @ViewClick;
end;

constructor TMultiViewDemo.Create(AOwner: TComponent);
var
  Options: TLdCaptureOptions;
  Bottom: TPanel;
  Split: TSplitter;
begin
  inherited CreateNew(AOwner, 1);
  Caption := 'Multi-view: one source, three local viewports';
  Width := 1000;
  Height := 650;
  fStatus := TLabel.Create(Self);
  fStatus.Parent := Self;
  fStatus.Align := alBottom;
  fStatus.Caption := 'Click a view to inspect normalized desktop coordinates';

  fMain := AddView(Self, alTop, 'Entire desktop', 270);
  Bottom := TPanel.Create(Self);
  Bottom.Parent := Self;
  Bottom.Align := alClient;
  fLeft := AddView(Bottom, alLeft, 'Display 1', 480);
  Split := TSplitter.Create(Bottom);
  Split.Parent := Bottom;
  Split.Align := alLeft;
  // Align order is explicit so the splitter follows the left group box.
  Split.Left := 480;
  fRight := AddView(Bottom, alClient, 'Display 2', 0);
  fLeft.SetSource(fMain);
  fRight.SetSource(fMain);

  Options := DefaultCaptureOptions;
  Options.Backend := 'synthetic-dual';
  fCapture := CreateCapture(Options);
  if not Supports(fCapture, ILdCaptureLayout, fProvider) then
    raise ELazDesk.Create('Missing display layout provider');

  fTimer := TTimer.Create(Self);
  fTimer.Interval := 100;
  fTimer.OnTimer := @Tick;
  fTimer.Enabled := True;
end;

procedure TMultiViewDemo.Tick(Sender: TObject);
var
  Frame: TLdFrame;
  Layout: TLdDisplayLayout;
  LeftArea, RightArea: TLdRect;
begin
  try
    Require(fCapture.Next(Frame), 'capture');
    Require(fMain.Present(Frame), 'present');
    if not fLayoutReady then
    begin
      Require(fProvider.DescribeLayout(Frame.Info, Layout), 'layout');
      if not DisplayArea(Layout, 0, LeftArea) or
         not DisplayArea(Layout, 1, RightArea) then
        raise ELazDesk.Create('Expected two displays');
      fLeft.SetViewport(LeftArea, True);
      fRight.SetViewport(RightArea, True);
      fLayoutReady := True;
      fStatus.Caption := 'Desktop origin: ' + IntToStr(Layout.Bounds.X) +
        ', ' + IntToStr(Layout.Bounds.Y) + '. Click to inspect normalized coordinates.';
    end;
  except
    on E: Exception do
    begin
      fTimer.Enabled := False;
      fStatus.Caption := 'Stopped: ' + E.Message;
    end;
  end;
end;

procedure TMultiViewDemo.ViewClick(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  NX, NY: Word;
begin
  if TLdView(Sender).MapPoint(X, Y, False, NX, NY) then
    fStatus.Caption := 'Normalized virtual desktop point: ' + IntToStr(NX) +
      ', ' + IntToStr(NY) + ' (no input injected)'
  else
    fStatus.Caption := 'Outside displayed image';
end;

destructor TMultiViewDemo.Destroy;
begin
  if fTimer <> nil then
    fTimer.Enabled := False;
  if fLeft <> nil then
    fLeft.SetSource(nil);
  if fRight <> nil then
    fRight.SetSource(nil);
  fProvider := nil;
  if fCapture <> nil then
    fCapture.Close;
  fCapture := nil;
  inherited Destroy;
end;

var
  DemoForm: TMultiViewDemo;
begin
  Application.Initialize;
  Application.CreateForm(TMultiViewDemo, DemoForm);
  Application.Run;
end.

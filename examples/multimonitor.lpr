program multimonitor;

{$mode objfpc}{$H+}{$B-}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Classes, Forms, Controls, StdCtrls, ExtCtrls, SysUtils,
  lazdesk.core, lazdesk.options, lazdesk.capture, lazdesk.transport,
  lazdesk.transport.memory, lazdesk.sharing, lazdesk.viewer.lcl;

type
  /// One synthetic desktop, one session and any number of interactive views.
  TMultiMonitorForm = class(TForm)
  private
    fSharing: TLdSharing;
    fView: TLdRemoteView;
    fTimer: TTimer;
    fSecond: TButton;
    procedure Tick(Sender: TObject);
    procedure ShowSecond(Sender: TObject);
    procedure ShowFirst(Sender: TObject);
    procedure ShowAll(Sender: TObject);
    procedure DeactivateForm(Sender: TObject);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

const
  /// Test-only credential; never used on a network or native desktop.
  DemoToken = 'local-demo-only-multimonitor-1234567890';

constructor TMultiMonitorForm.Create(AOwner: TComponent);
var
  Options: TLdOptions;
  A, B: ILdTransport;
  ToolBar: TPanel;
  ActionButton: TButton;
begin
  inherited CreateNew(AOwner, 1);
  OnDeactivate := @DeactivateForm;
  Caption := 'LazDesk multi-monitor (synthetic, memory transport)';
  Width := 850;
  Height := 520;
  Position := poScreenCenter;
  ToolBar := TPanel.Create(Self);
  ToolBar.Parent := Self;
  ToolBar.Align := alTop;
  ToolBar.Height := 38;
  ActionButton := TButton.Create(Self);
  ActionButton.Parent := ToolBar;
  ActionButton.Align := alLeft;
  ActionButton.Width := 140;
  ActionButton.Caption := 'Entire desktop';
  ActionButton.OnClick := @ShowAll;
  ActionButton := TButton.Create(Self);
  ActionButton.Parent := ToolBar;
  ActionButton.Align := alLeft;
  ActionButton.Width := 140;
  ActionButton.Caption := 'First display';
  ActionButton.OnClick := @ShowFirst;
  fSecond := TButton.Create(Self);
  fSecond.Parent := ToolBar;
  fSecond.Align := alLeft;
  fSecond.Width := 180;
  fSecond.Caption := 'Open second window';
  fSecond.OnClick := @ShowSecond;
  fView := TLdRemoteView.Create(Self);
  fView.Parent := Self;
  fView.Align := alClient;
  Options := DefaultOptions;
  Options.Backend := 'synthetic-dual';
  Options.Monitor := -1;
  fSharing := TLdSharing.Create(Options);
  fSharing.Start;
  CreateMemoryPair(A, B);
  fSharing.AddPeer(A, DemoToken, 'local synthetic demonstration');
  fView.Viewer.Connect(B, DemoToken);
  fTimer := TTimer.Create(Self);
  fTimer.Interval := 15;
  fTimer.OnTimer := @Tick;
  fTimer.Enabled := True;
end;

destructor TMultiMonitorForm.Destroy;
var
  I: Integer;
begin
  OnDeactivate := nil;
  if fTimer <> nil then
    fTimer.Enabled := False;
  for I := ComponentCount - 1 downto 0 do
    if Components[I] is TLdRemoteForm then
      Components[I].Free;
  if fView <> nil then
    fView.Viewer.Disconnect;
  FreeAndNil(fSharing);
  inherited Destroy;
end;

procedure TMultiMonitorForm.Tick(Sender: TObject);
var
  L: TLdDisplayLayout;
begin
  fSharing.Step;
  fView.Viewer.Step;
  L := fView.Viewer.Layout;
  fSecond.Enabled := Length(L.Items) > 1;
end;

procedure TMultiMonitorForm.ShowFirst(Sender: TObject);
var
  L: TLdDisplayLayout;
begin
  L := fView.Viewer.Layout;
  if Length(L.Items) > 0 then
    fView.ShowDisplay(L.Items[0].Id);
end;

procedure TMultiMonitorForm.ShowSecond(Sender: TObject);
var
  L: TLdDisplayLayout;
  I: Integer;
  RemoteWindow: TLdRemoteForm;
begin
  L := fView.Viewer.Layout;
  if Length(L.Items) < 2 then
    Exit;
  for I := 0 to ComponentCount - 1 do
    if Components[I] is TLdRemoteForm then
    begin
      TLdRemoteForm(Components[I]).BringToFront;
      Exit;
    end;
  RemoteWindow := TLdRemoteForm.CreateDisplay(Self, fView, L.Items[1].Id);
  RemoteWindow.Show;
end;

procedure TMultiMonitorForm.DeactivateForm(Sender: TObject);
begin
  if fView <> nil then
    fView.ReleaseInput;
end;

procedure TMultiMonitorForm.ShowAll(Sender: TObject);
begin
  fView.ShowDesktop;
end;

var
  Main: TMultiMonitorForm;
begin
  Application.Initialize;
  Application.CreateForm(TMultiMonitorForm, Main);
  Application.Run;
end.

program recording_viewer;

{$mode objfpc}
{$H+}
{$B-}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Interfaces,
  Forms,
  Controls,
  Graphics,
  ExtCtrls,
  StdCtrls,
  ComCtrls,
  Dialogs,
  Grids,
  Types,
  Classes,
  SysUtils,
  Math,
  lazdesk.core,
  lazdesk.cursor,
  lazdesk.recording,
  lazdesk.recording.timeline,
  lazdesk.codec.jpeg,
  lazdesk.codec.h264,
  lazdesk.renderer.lcl;

const
  PageSize = 200;
  TrackHeader = 24;
  TrackHeight = 19;
  TrackLabelWidth = 164;
  TrackColors: array[TLdTimelineTrack] of TColor = ($B27023, $D29B4B,
    $9B8030, $90723D, $3765D1, $CB773B, $985AC0, $B54C94, $7954A2,
    $67823D, $6B776D, $328D99);
  Speeds: array[0..4] of Double = (0.25, 0.5, 1, 2, 4);

type
  TRecordingViewer = class(TForm)
  private
    fReader: ILdSessionRecordingReader;
    fPlayer: TLdRecordingPlayback;
    fIndex: TLdRecordingTimeline;
    fView: TLdView;
    fTimer: TTimer;
    fDialog: TOpenDialog;
    fPlayButton: TButton;
    fCursorBox, fDetailsBox, fPlayedBox, fFollowBox: TCheckBox;
    fFilter, fSpeed: TComboBox;
    fSlider: TTrackBar;
    fTracks: TPaintBox;
    fStatus, fAction, fPageLabel: TLabel;
    fGrid: TDrawGrid;
    fFiltered: array of Integer;
    fPlayed, fPage, fVisibleCount: Integer;
    fUpdating, fSeeking: Boolean;
    fDuration, fStart, fBase: QWord;
    fShown: TLdFrame;
    procedure OpenFile(const AFileName: string);
    procedure OpenClick(Sender: TObject);
    procedure PlayClick(Sender: TObject);
    procedure NextClick(Sender: TObject);
    procedure PreviousClick(Sender: TObject);
    procedure RestartClick(Sender: TObject);
    procedure SeekChange(Sender: TObject);
    procedure OptionsChange(Sender: TObject);
    procedure FilterChange(Sender: TObject);
    procedure SpeedChange(Sender: TObject);
    procedure PreviousPage(Sender: TObject);
    procedure NextPage(Sender: TObject);
    procedure GridClick(Sender: TObject);
    procedure GridJump(Sender: TObject);
    procedure DrawCell(Sender: TObject; ACol, ARow: Integer; ARect: TRect;
      AState: TGridDrawState);
    procedure PaintTracks(Sender: TObject);
    procedure TracksClick(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure Tick(Sender: TObject);
    procedure StopPlayback;
    procedure UpdateView;
    procedure RefreshList;
    procedure Refilter;
    procedure EventReceived(const Event: TLdRecordEvent);
    procedure SeekTo(Target: QWord);
    procedure ReportError(const Msg: string);
    function SelectedEvent: Integer;
    function DisplayDetail(const Item: TLdTimelineItem): string;
    function AddButton(Bar: TPanel; X: Integer; const ACaption: string;
      Handler: TNotifyEvent): TButton;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

function TimeLabel(Value: QWord): string;
begin
  Result := Format('%s:%.2d:%.2d.%.3d', [UIntToStr(Value div 3600000),
    Integer((Value div 60000) mod 60), Integer((Value div 1000) mod 60),
    Integer(Value mod 1000)]);
end;

function TRecordingViewer.AddButton(Bar: TPanel; X: Integer;
  const ACaption: string; Handler: TNotifyEvent): TButton;
begin
  Result := TButton.Create(Bar);
  Result.Parent := Bar;
  Result.SetBounds(X, 6, 90, 28);
  Result.Caption := ACaption;
  Result.OnClick := Handler;
end;

constructor TRecordingViewer.Create(AOwner: TComponent);
var
  Bar, Bottom, Side, Options, Pages: TPanel;
  Split: TSplitter;
  Track: TLdTimelineTrack;
begin
  inherited CreateNew(AOwner, 1);
  Caption := 'LazDesk recording viewer - LDREC001 / LDREC002';
  Width := 1250;
  Height := 850;
  Constraints.MinWidth := 850;
  Constraints.MinHeight := 570;
  fIndex := TLdRecordingTimeline.Create;

  Bar := TPanel.Create(Self);
  Bar.Parent := Self;
  Bar.Align := alTop;
  Bar.Height := 42;
  AddButton(Bar, 8, 'Open...', @OpenClick);
  fPlayButton := AddButton(Bar, 104, 'Play', @PlayClick);
  AddButton(Bar, 200, 'Next event', @NextClick);
  AddButton(Bar, 296, 'Prev. time', @PreviousClick);
  AddButton(Bar, 392, 'Restart', @RestartClick);
  fSpeed := TComboBox.Create(Bar);
  fSpeed.Parent := Bar;
  fSpeed.SetBounds(493, 8, 77, 26);
  fSpeed.Style := csDropDownList;
  fSpeed.Items.Add('0.25x');
  fSpeed.Items.Add('0.5x');
  fSpeed.Items.Add('1x');
  fSpeed.Items.Add('2x');
  fSpeed.Items.Add('4x');
  fSpeed.ItemIndex := 2;
  fSpeed.OnChange := @SpeedChange;
  fCursorBox := TCheckBox.Create(Bar);
  fCursorBox.Parent := Bar;
  fCursorBox.SetBounds(584, 9, 100, 24);
  fCursorBox.Caption := 'Cursor';
  fCursorBox.Checked := True;

  Bottom := TPanel.Create(Self);
  Bottom.Parent := Self;
  Bottom.Align := alBottom;
  Bottom.Height := TrackHeader + TrackHeight * (Ord(High(TLdTimelineTrack)) + 1) + 77;
  Bottom.BevelOuter := bvNone;
  fStatus := TLabel.Create(Bottom);
  fStatus.Parent := Bottom;
  fStatus.Align := alTop;
  fStatus.Caption := 'Open an unencrypted LDREC file';
  fSlider := TTrackBar.Create(Bottom);
  fSlider.Parent := Bottom;
  fSlider.Align := alTop;
  fSlider.Height := 32;
  fSlider.Min := 0;
  fSlider.Max := 10000;
  fSlider.Frequency := 1000;
  fSlider.Enabled := False;
  fSlider.OnChange := @SeekChange;
  fAction := TLabel.Create(Bottom);
  fAction.Parent := Bottom;
  fAction.Align := alBottom;
  fAction.Caption := 'Click a track label to filter; click the time area to seek.';
  fTracks := TPaintBox.Create(Bottom);
  fTracks.Parent := Bottom;
  fTracks.Align := alClient;
  fTracks.OnPaint := @PaintTracks;
  fTracks.OnMouseDown := @TracksClick;
  Split := TSplitter.Create(Self);
  Split.Parent := Self;
  Split.Align := alBottom;
  Split.Height := 5;
  Split.MinSize := 250;

  Side := TPanel.Create(Self);
  Side.Parent := Self;
  Side.Align := alRight;
  Side.Width := 495;
  Side.BevelOuter := bvNone;
  Options := TPanel.Create(Side);
  Options.Parent := Side;
  Options.Align := alTop;
  Options.Height := 77;
  fFilter := TComboBox.Create(Options);
  fFilter.Parent := Options;
  fFilter.SetBounds(8, 6, 220, 26);
  fFilter.Style := csDropDownList;
  fFilter.Items.Add('All event types');
  for Track := Low(TLdTimelineTrack) to High(TLdTimelineTrack) do
    fFilter.Items.Add(TimelineTrackName(Track));
  fFilter.ItemIndex := 0;
  fPlayedBox := TCheckBox.Create(Options);
  fPlayedBox.Parent := Options;
  fPlayedBox.SetBounds(240, 6, 170, 24);
  fPlayedBox.Caption := 'Played only';
  fPlayedBox.Checked := True;
  fDetailsBox := TCheckBox.Create(Options);
  fDetailsBox.Parent := Options;
  fDetailsBox.SetBounds(8, 39, 220, 25);
  fDetailsBox.Caption := 'Reveal input / marker details';
  fFollowBox := TCheckBox.Create(Options);
  fFollowBox.Parent := Options;
  fFollowBox.SetBounds(240, 39, 200, 25);
  fFollowBox.Caption := 'Follow playback';
  fFollowBox.Checked := True;
  Pages := TPanel.Create(Side);
  Pages.Parent := Side;
  Pages.Align := alBottom;
  Pages.Height := 42;
  AddButton(Pages, 4, 'Prev. page', @PreviousPage);
  AddButton(Pages, 98, 'Next page', @NextPage);
  fPageLabel := TLabel.Create(Pages);
  fPageLabel.Parent := Pages;
  fPageLabel.SetBounds(196, 13, 285, 20);
  fPageLabel.Caption := '0 events';
  fGrid := TDrawGrid.Create(Side);
  fGrid.Parent := Side;
  fGrid.Align := alClient;
  fGrid.ColCount := 4;
  fGrid.FixedCols := 0;
  fGrid.RowCount := 2;
  fGrid.FixedRows := 1;
  fGrid.DefaultRowHeight := 23;
  fGrid.ColWidths[0] := 42;
  fGrid.ColWidths[1] := 104;
  fGrid.ColWidths[2] := 108;
  fGrid.ColWidths[3] := 310;
  fGrid.Options := [goFixedVertLine, goFixedHorzLine, goVertLine,
    goHorzLine, goRowSelect, goColSizing];
  fGrid.DefaultDrawing := False;
  fGrid.OnDrawCell := @DrawCell;
  fGrid.OnClick := @GridClick;
  fGrid.OnDblClick := @GridJump;
  Split := TSplitter.Create(Self);
  Split.Parent := Self;
  Split.Align := alRight;
  Split.Width := 5;
  Split.MinSize := 250;
  fView := TLdView.Create(Self);
  fView.Parent := Self;
  fView.Align := alClient;
  fDialog := TOpenDialog.Create(Self);
  fDialog.Filter := 'LazDesk recording (*.ldrec)|*.ldrec|All files|*';
  fDialog.Options := fDialog.Options + [ofFileMustExist];
  fTimer := TTimer.Create(Self);
  fTimer.Enabled := False;
  fTimer.Interval := 20;
  fTimer.OnTimer := @Tick;
  fCursorBox.OnChange := @OptionsChange;
  fDetailsBox.OnChange := @OptionsChange;
  fPlayedBox.OnChange := @OptionsChange;
  fFollowBox.OnChange := @OptionsChange;
  fFilter.OnChange := @FilterChange;
  if ParamCount >= 1 then
    OpenFile(ParamStr(1))
  else if FileExists('session.ldrec') then
    OpenFile('session.ldrec')
  else if FileExists('demo.ldrec') then
    OpenFile('demo.ldrec');
end;

procedure TRecordingViewer.StopPlayback;
begin
  fTimer.Enabled := False;
  fPlayButton.Caption := 'Play';
end;

procedure TRecordingViewer.ReportError(const Msg: string);
begin
  StopPlayback;
  fStatus.Caption := Msg;
end;

procedure TRecordingViewer.OpenFile(const AFileName: string);
var
  Status: TLdStatus;
  Diagnostics: ILdRecordingDiagnostics;
  Detail: string;
begin
  StopPlayback;
  FreeAndNil(fPlayer);
  fReader := nil;
  fIndex.Clear;
  fPlayed := 0;
  fDuration := 0;
  fPage := 0;
  fShown := Default(TLdFrame);
  fView.Clear;
  fSlider.Enabled := False;
  fAction.Caption := '';
  Refilter;
  try
    fReader := OpenSessionRecording(AFileName);
    fStatus.Caption := 'Validating and indexing...';
    Status := fReader.BuildIndex;
    if Status <> lsOk then
    begin
      Detail := StatusText(Status);
      if Supports(fReader, ILdRecordingDiagnostics, Diagnostics) and
         (Diagnostics.LastError <> '') then
        Detail := Diagnostics.LastError + ' (' + Detail + ')';
      raise ELazDesk.Create('validate/index recording: ' + Detail);
    end;
    Status := fIndex.Build(fReader);
    if Status = lsFull then
      raise ELazDesk.Create('Timeline exceeds the limit of ' + IntToStr(LDMaxTimelineEvents) + ' events');
    Require(Status, 'index event tracks');
    fDuration := fReader.DurationMs;
    fPlayer := TLdRecordingPlayback.Create(fReader);
    fPlayer.OnEvent := @EventReceived;
    fSlider.Enabled := fDuration > 0;
    Caption := 'LazDesk recording viewer - ' + ExtractFileName(AFileName);
    Refilter;
    SeekTo(0);
  except
    on E: Exception do
    begin
      FreeAndNil(fPlayer);
      fReader := nil;
      fIndex.Clear;
      fPlayed := 0;
      fDuration := 0;
      Refilter;
      fTracks.Invalidate;
      ReportError('Open failed: ' + E.Message);
      MessageDlg('Recording open failed', AFileName + LineEnding + E.Message,
        mtError, [mbOK], 0);
    end;
  end;
end;

procedure TRecordingViewer.OpenClick(Sender: TObject);
begin
  StopPlayback;
  if fDialog.Execute then
    OpenFile(fDialog.FileName);
end;

procedure TRecordingViewer.RestartClick(Sender: TObject);
begin
  SeekTo(0);
end;

procedure TRecordingViewer.PlayClick(Sender: TObject);
begin
  if fTimer.Enabled then
    StopPlayback
  else if fPlayer <> nil then
  begin
    if (fPlayed = fIndex.Count) and (fPlayer.PositionMs >= fDuration) then
      SeekTo(0);
    fBase := fPlayer.PositionMs;
    fStart := GetTickCount64;
    fPlayButton.Caption := 'Pause';
    fTimer.Enabled := True;
  end;
end;

procedure TRecordingViewer.SpeedChange(Sender: TObject);
begin
  if fPlayer <> nil then
  begin
    fBase := fPlayer.PositionMs;
    fStart := GetTickCount64;
  end;
end;

procedure TRecordingViewer.NextClick(Sender: TObject);
var
  Event: TLdRecordEvent;
  S: TLdStatus;
begin
  StopPlayback;
  if fPlayer = nil then
    Exit;
  try
    S := fPlayer.Step(Event);
    if S <> lsClosed then
      Require(S, 'next event');
    UpdateView;
  except
    on E: Exception do
      ReportError(E.Message);
  end;
end;

procedure TRecordingViewer.PreviousClick(Sender: TObject);
var
  N: Integer;
  P: QWord;
begin
  if fPlayer = nil then
    Exit;
  P := fPlayer.PositionMs;
  if P = 0 then
    Exit;
  N := fIndex.Through(P - 1);
  if N = 0 then
    SeekTo(0)
  else
    SeekTo(fIndex[N - 1].TimeMs);
end;

procedure TRecordingViewer.SeekTo(Target: QWord);
var
  S: TLdStatus;
begin
  StopPlayback;
  if fPlayer = nil then
    Exit;
  if Target > fDuration then
    Target := fDuration;
  fSeeking := True;
  try
    try
      fShown := Default(TLdFrame);
      fView.Clear;
      S := fPlayer.Seek(Target);
      if S <> lsClosed then
        Require(S, 'seek');
      // Seek may start at a checkpoint: the list represents the recording
      // prefix at this position, not just callbacks since that checkpoint.
      fPlayed := fIndex.Through(fPlayer.PositionMs);
      fAction.Caption := 'Position ' + TimeLabel(fPlayer.PositionMs);
      UpdateView;
    except
      on E: Exception do
      begin
        fPlayed := 0;
        RefreshList;
        ReportError(E.Message);
      end;
    end;
  finally
    fSeeking := False;
  end;
end;

procedure TRecordingViewer.SeekChange(Sender: TObject);
var
  Target, P: QWord;
begin
  if fUpdating or (fPlayer = nil) then
    Exit;
  P := fSlider.Position;
  Target := (fDuration div 10000) * P + ((fDuration mod 10000) * P) div 10000;
  SeekTo(Target);
end;

procedure TRecordingViewer.OptionsChange(Sender: TObject);
begin
  if fPlayer <> nil then
    try
      UpdateView;
      GridClick(nil);
    except
      on E: Exception do
        ReportError(E.Message);
    end;
end;

procedure TRecordingViewer.Tick(Sender: TObject);
var
  Target: QWord;
  Elapsed: Extended;
  S: TLdStatus;
begin
  if fPlayer = nil then
    Exit;
  try
    Elapsed := (GetTickCount64 - fStart) * Speeds[fSpeed.ItemIndex];
    if Elapsed >= fDuration - fBase then
      Target := fDuration
    else
      Target := fBase + QWord(Trunc(Elapsed));
    S := fPlayer.AdvanceTo(Target);
    if S = lsClosed then
      StopPlayback
    else
      Require(S, 'playback');
    UpdateView;
  except
    on E: Exception do
      ReportError(E.Message);
  end;
end;

procedure TRecordingViewer.UpdateView;
var
  F: TLdFrame;
  C: TLdCursor;
  L: TLdDisplayLayout;
  P: Integer;
begin
  F := fPlayer.Frame;
  if ValidFrame(F) then
  begin
    if Pointer(F.Pixels) <> Pointer(fShown.Pixels) then
    begin
      Require(fView.Present(F), 'present frame');
      fShown := F;
    end;
    C := Default(TLdCursor);
    if fCursorBox.Checked then
      C := fPlayer.Cursor;
    Require(fView.PresentCursor(C), 'present cursor');
  end
  else if ValidFrame(fShown) then
  begin
    fView.Clear;
    fShown := Default(TLdFrame);
  end;
  L := fPlayer.Layout;
  fStatus.Caption := 'LDREC00' + IntToStr(fReader.FormatVersion) + ' | ' +
    TimeLabel(fPlayer.PositionMs) + ' / ' + TimeLabel(fDuration) +
    ' | displays: ' + IntToStr(Length(L.Items)) + ' | events: ' +
    IntToStr(fPlayed) + '/' + IntToStr(fIndex.Count);
  fUpdating := True;
  try
    P := 0;
    if fDuration <> 0 then
    begin
      if fPlayer.PositionMs >= fDuration then
        P := 10000
      else
        P := Trunc(10000.0 * (fPlayer.PositionMs / fDuration));
    end;
    fSlider.Position := P;
  finally
    fUpdating := False;
  end;
  RefreshList;
  if fFollowBox.Checked then
    GridClick(nil);
  fTracks.Invalidate;
end;

procedure TRecordingViewer.EventReceived(const Event: TLdRecordEvent);
begin
  // One callback for every applied event, including events with equal times.
  if not fSeeking and (fPlayed < fIndex.Count) then
    Inc(fPlayed);
end;

function TRecordingViewer.DisplayDetail(const Item: TLdTimelineItem): string;
begin
  if not fDetailsBox.Checked and (Item.Track in [ttKey, ttText, ttReceipt, ttMarker]) then
    Result := '(hidden)'
  else
    Result := Item.Detail;
end;

procedure TRecordingViewer.Refilter;
var
  I, N: Integer;
begin
  SetLength(fFiltered, fIndex.Count);
  N := 0;
  for I := 0 to fIndex.Count - 1 do
    if (fFilter.ItemIndex <= 0) or (Ord(fIndex[I].Track) = fFilter.ItemIndex - 1) then
    begin
      fFiltered[N] := I;
      Inc(N);
    end;
  SetLength(fFiltered, N);
  fPage := 0;
  RefreshList;
end;

procedure TRecordingViewer.FilterChange(Sender: TObject);
begin
  Refilter;
  fTracks.Invalidate;
end;

procedure TRecordingViewer.RefreshList;
var
  L, H, M, LastPage, N: Integer;
begin
  L := 0;
  H := Length(fFiltered);
  // The filtered ordinals are sorted. Compute played prefix in O(log n).
  while L < H do
  begin
    M := L + (H - L) div 2;
    if fFiltered[M] < fPlayed then
      L := M + 1
    else
      H := M;
  end;
  if fPlayedBox.Checked then
    fVisibleCount := L
  else
    fVisibleCount := Length(fFiltered);
  LastPage := Max(0, (fVisibleCount - 1) div PageSize);
  if fFollowBox.Checked then
    fPage := Max(0, (L - 1) div PageSize);
  fPage := Max(0, Min(fPage, LastPage));
  N := Min(PageSize, Max(0, fVisibleCount - fPage * PageSize));
  fGrid.RowCount := Max(2, N + 1);
  if fFollowBox.Checked and (L > 0) then
    fGrid.Row := Min(fGrid.RowCount - 1, L - fPage * PageSize);
  fPageLabel.Caption := Format('%d-%d / %d (played %d)',
    [Min(fVisibleCount, fPage * PageSize + 1), fPage * PageSize + N, fVisibleCount, L]);
  fGrid.Invalidate;
end;

procedure TRecordingViewer.PreviousPage(Sender: TObject);
begin
  fFollowBox.Checked := False;
  Dec(fPage);
  RefreshList;
end;

procedure TRecordingViewer.NextPage(Sender: TObject);
begin
  fFollowBox.Checked := False;
  Inc(fPage);
  RefreshList;
end;

function TRecordingViewer.SelectedEvent: Integer;
var
  I: Integer;
begin
  Result := -1;
  I := fPage * PageSize + fGrid.Row - 1;
  if (fGrid.Row > 0) and (I >= 0) and (I < fVisibleCount) then
    Result := fFiltered[I];
end;

procedure TRecordingViewer.GridClick(Sender: TObject);
var
  I: Integer;
  Item: TLdTimelineItem;
begin
  I := SelectedEvent;
  if I < 0 then
  begin
    fAction.Caption := '';
    Exit;
  end;
  Item := fIndex[I];
  fAction.Caption := TimeLabel(Item.TimeMs) + ' | ' + TimelineTrackName(Item.Track) +
    ' | ' + DisplayDetail(Item);
end;

procedure TRecordingViewer.GridJump(Sender: TObject);
var
  I: Integer;
begin
  I := SelectedEvent;
  if I >= 0 then
    SeekTo(fIndex[I].TimeMs);
end;

procedure TRecordingViewer.DrawCell(Sender: TObject; ACol, ARow: Integer;
  ARect: TRect; AState: TGridDrawState);
const
  Headings: array[0..3] of string = ('State', 'Time', 'Track', 'Details');
var
  I, Ordinal: Integer;
  Item: TLdTimelineItem;
  S: string;
  R: TRect;
begin
  S := '';
  fGrid.Canvas.Brush.Color := clWindow;
  fGrid.Canvas.Font.Color := clWindowText;
  if ARow = 0 then
  begin
    fGrid.Canvas.Brush.Color := clBtnFace;
    S := Headings[ACol];
  end
  else
  begin
    I := fPage * PageSize + ARow - 1;
    if I < fVisibleCount then
    begin
      Ordinal := fFiltered[I];
      Item := fIndex[Ordinal];
      if Ordinal >= fPlayed then
        fGrid.Canvas.Font.Color := clGrayText;
      case ACol of
        0: if Ordinal < fPlayed then
          S := 'Yes'
        else
          S := '-';
        1: S := TimeLabel(Item.TimeMs);
        2: S := TimelineTrackName(Item.Track);
        3: S := DisplayDetail(Item);
      end;
    end;
    if gdSelected in AState then
    begin
      fGrid.Canvas.Brush.Color := clHighlight;
      fGrid.Canvas.Font.Color := clHighlightText;
    end;
  end;
  fGrid.Canvas.FillRect(ARect);
  R := ARect;
  Inc(R.Left, 4);
  fGrid.Canvas.TextRect(R, R.Left, R.Top + 3, S);
end;

procedure TRecordingViewer.PaintTracks(Sender: TObject);
var
  Track: TLdTimelineTrack;
  X, Y, W, B, BX, BW, T, PlayX, N: Integer;
  C: TCanvas;
  P: QWord;
begin
  C := fTracks.Canvas;
  C.Brush.Color := clWindow;
  C.FillRect(Rect(0, 0, fTracks.Width, fTracks.Height));
  C.Font.Color := clWindowText;
  W := fTracks.Width - TrackLabelWidth - 10;
  if W < 2 then
    Exit;
  P := 0;
  if fPlayer <> nil then
    P := fPlayer.PositionMs;
  PlayX := TrackLabelWidth;
  if fDuration > 0 then
    PlayX := TrackLabelWidth + Trunc(W * (P / fDuration));
  C.TextOut(4, 3, 'Event tracks');
  for T := 0 to 4 do
  begin
    X := TrackLabelWidth + (W * T) div 4;
    P := (fDuration div 4) * QWord(T) + ((fDuration mod 4) * QWord(T)) div 4;
    C.TextOut(Min(X, fTracks.Width - C.TextWidth(TimeLabel(P)) - 2), 3, TimeLabel(P));
  end;
  for Track := Low(TLdTimelineTrack) to High(TLdTimelineTrack) do
  begin
    Y := TrackHeader + Ord(Track) * TrackHeight;
    if Y >= fTracks.Height then
      Break;
    C.Brush.Color := clBtnFace;
    if fFilter.ItemIndex = Ord(Track) + 1 then
      C.Brush.Color := clInfoBk;
    C.FillRect(Rect(0, Y, TrackLabelWidth - 1, Y + TrackHeight - 1));
    C.Font.Color := clWindowText;
    C.TextOut(4, Y + 2, TimelineTrackName(Track) + ' (' + IntToStr(fIndex.TrackCount(Track)) + ')');
    C.Brush.Color := clBtnFace;
    C.FillRect(Rect(TrackLabelWidth, Y, PlayX, Y + TrackHeight - 1));
    C.Brush.Color := TrackColors[Track];
    for B := 0 to LDRecordingTimelineBins - 1 do
    begin
      N := fIndex.BinCount(Track, B);
      if N = 0 then
        Continue;
      BX := TrackLabelWidth + ((W - 1) * B) div (LDRecordingTimelineBins - 1);
      BW := Max(2, W div LDRecordingTimelineBins);
      C.FillRect(Rect(BX, Y + 3, Min(BX + BW, TrackLabelWidth + W),
        Y + Min(TrackHeight - 2, 7 + N)));
    end;
  end;
  C.Pen.Color := clRed;
  C.MoveTo(PlayX, TrackHeader - 3);
  C.LineTo(PlayX, Min(fTracks.Height, TrackHeader + (Ord(High(TLdTimelineTrack)) + 1) * TrackHeight));
end;

procedure TRecordingViewer.TracksClick(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  W, T: Integer;
  Fraction: Double;
begin
  if (Button <> mbLeft) or (fPlayer = nil) then
    Exit;
  if X < TrackLabelWidth then
  begin
    T := (Y - TrackHeader) div TrackHeight;
    if (Y >= TrackHeader) and (T >= 0) and (T <= Ord(High(TLdTimelineTrack))) then
    begin
      if fFilter.ItemIndex = T + 1 then
        fFilter.ItemIndex := 0
      else
        fFilter.ItemIndex := T + 1;
      FilterChange(nil);
    end;
    Exit;
  end;
  W := fTracks.Width - TrackLabelWidth - 10;
  if W <= 0 then
    Exit;
  Fraction := Min(1.0, Max(0.0, (X - TrackLabelWidth) / W));
  // The slider and the painted overview use the same bounded time mapping.
  T := Round(Fraction * 10000);
  SeekTo((fDuration div 10000) * QWord(T) + ((fDuration mod 10000) * QWord(T)) div 10000);
end;

destructor TRecordingViewer.Destroy;
begin
  if fTimer <> nil then
    fTimer.Enabled := False;
  FreeAndNil(fPlayer);
  fReader := nil;
  FreeAndNil(fIndex);
  inherited Destroy;
end;

var
  ViewerForm: TRecordingViewer;
begin
  Application.Initialize;
  Application.CreateForm(TRecordingViewer, ViewerForm);
  Application.Run;
end.

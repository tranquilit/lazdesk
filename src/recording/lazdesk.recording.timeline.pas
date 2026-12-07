unit lazdesk.recording.timeline;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  lazdesk.core,
  lazdesk.recording;

const
  /// Number of fixed bins used by the recording timeline summary.
  LDRecordingTimelineBins = 512;
  /// Maximum number of retained timeline events.
  LDMaxTimelineEvents = 1000000;

type
  /// Presentation categories, not new LDREC block identifiers.
  TLdTimelineTrack = (ttFrame, ttDelta, ttCursor, ttMove, ttButton,
    ttWheel, ttKey, ttText, ttReceipt, ttLayout, ttEpoch, ttMarker);

  /// Timeline entry describing a recording event and its time/track.
  TLdTimelineItem = record
    TimeMs: QWord;
    Track: TLdTimelineTrack;
    Detail: string;  // bounded summary, never stores video or cursor payloads
  end;

  /// Collection of recording timeline entries.
  TLdTimelineItems = array of TLdTimelineItem;

  /// Counters indexed by timeline track.
  TLdTimelineCounts = array[TLdTimelineTrack] of Integer;

  /// Fixed-bin representation of event activity across the recording duration.
  TLdTimelineBins = array[TLdTimelineTrack, 0..LDRecordingTimelineBins - 1] of Integer;

  /// Read-only timeline summary built from a recording's events.
  TLdRecordingTimeline = class
  private
    fItems: TLdTimelineItems;
    fCounts: TLdTimelineCounts;
    fBins: TLdTimelineBins;
    fDuration: QWord;
    function GetCount: Integer;
    function GetItem(Index: Integer): TLdTimelineItem;
  public
    /// Discard the current timeline and its summary counters.
    procedure Clear;
    /// Uses the validated reader sequentially, then rewinds it. Call before
    // constructing/using a playback instance, not during active playback.
    function Build(const Reader: ILdSessionRecordingReader): TLdStatus;
    /// Number of events at or before TimeMs, including ties in file order.
    function Through(TimeMs: QWord): Integer;
    /// Return the number of events in the specified track.
    function TrackCount(Track: TLdTimelineTrack): Integer;
    /// Return the event count in the specified timeline bin and track.
    function BinCount(Track: TLdTimelineTrack; Bin: Integer): Integer;
    /// Number of retained timeline entries.
    property Count: Integer read GetCount;
    /// Indexed access to retained timeline entries.
    property Items[Index: Integer]: TLdTimelineItem read GetItem; default;
    /// Duration of the analyzed recording in milliseconds.
    property DurationMs: QWord read fDuration;
  end;

/// Return a display name for a timeline track.
function TimelineTrackName(Track: TLdTimelineTrack): string;

implementation

uses
  SysUtils,
  lazdesk.input;

function TimelineTrackName(Track: TLdTimelineTrack): string;
const
  Names: array[TLdTimelineTrack] of string = ('Full frames', 'Video deltas',
    'Cursor', 'Mouse move', 'Mouse buttons', 'Mouse wheel', 'Keys',
    'Unicode text', 'Text results', 'Displays', 'Desktop epochs', 'Markers');
begin
  Result := Names[Track];
end;

function Summary(const E: TLdRecordEvent): TLdTimelineItem;
begin
  Result := Default(TLdTimelineItem);
  Result.TimeMs := E.TimeMs;
  case E.Kind of
    rkFrame:
      begin
        Result.Track := ttFrame;
        Result.Detail := Format('%d x %d, seq %s, %d bytes',
          [E.Encoded.Info.Width, E.Encoded.Info.Height,
           UIntToStr(E.Encoded.Info.Sequence), Length(E.Encoded.Data)]);
      end;
    rkDelta:
      begin
        Result.Track := ttDelta;
        Result.Detail := Format('%d regions, base %s, seq %s',
          [Length(E.Delta.Patches), UIntToStr(E.Delta.BaseSequence), UIntToStr(E.Delta.Sequence)]);
      end;
    rkCursor:
      begin
        Result.Track := ttCursor;
        Result.Detail := Format('X=%d Y=%d, visible=%s, shape=%d',
          [E.Cursor.X, E.Cursor.Y, BoolToStr(E.Cursor.Visible, True), E.Cursor.ShapeRevision]);
      end;
    rkInput:
      case E.Input.Kind of
        ikMove:
          begin
            Result.Track := ttMove;
            Result.Detail := Format('X=%d Y=%d', [E.Input.X, E.Input.Y]);
          end;
        ikButton:
          begin
            Result.Track := ttButton;
            Result.Detail := Format('Button %d, down=%s, X=%d Y=%d',
              [E.Input.Code, BoolToStr(E.Input.Down, True), E.Input.X, E.Input.Y]);
          end;
        ikWheel:
          begin
            Result.Track := ttWheel;
            Result.Detail := Format('Wheel %d, X=%d Y=%d', [E.Input.Wheel, E.Input.X, E.Input.Y]);
          end;
        ikKey:
          begin
            Result.Track := ttKey;
            Result.Detail := 'VK $' + IntToHex(E.Input.Code, 2) +
              ', down=' + BoolToStr(E.Input.Down, True);
          end;
        ikText:
          begin
            Result.Track := ttText;
            Result.Detail := 'U+' + IntToHex(E.Input.Code, 4);
          end;
      end;
    rkTextReceipt:
      begin
        Result.Track := ttReceipt;
        Result.Detail := Format('Request %s: %d/%d (%s)', [UIntToStr(E.Receipt.RequestId),
          E.Receipt.Injected, E.Receipt.Requested, StatusText(E.Receipt.Status)]);
      end;
    rkLayout:
      begin
        Result.Track := ttLayout;
        Result.Detail := Format('%d x %d, %d displays',
          [E.Layout.Width, E.Layout.Height, Length(E.Layout.Items)]);
      end;
    rkEpoch:
      begin
        Result.Track := ttEpoch;
        Result.Detail := 'Epoch ' + UIntToStr(E.Epoch);
      end;
    rkMarker:
      begin
        Result.Track := ttMarker;
        // Bound memory and avoid cutting a UTF-8 annotation mid-character.
        if Length(E.Marker) <= 160 then
          Result.Detail := string(E.Marker)
        else
          Result.Detail := Format('Marker (%d bytes)', [Length(E.Marker)]);
      end;
  end;
end;

procedure TLdRecordingTimeline.Clear;
begin
  fItems := nil;
  FillChar(fCounts, SizeOf(fCounts), 0);
  FillChar(fBins, SizeOf(fBins), 0);
  fDuration := 0;
end;

function TLdRecordingTimeline.Build(const Reader: ILdSessionRecordingReader): TLdStatus;
var
  E: TLdRecordEvent;
  Item: TLdTimelineItem;
  N, Capacity, Bin: Integer;
begin
  Clear;
  if Reader = nil then
    Exit(lsInvalid);
  Result := Reader.BuildIndex;
  if Result <> lsOk then
    Exit;
  fDuration := Reader.DurationMs;
  N := 0;
  Reader.Rewind;
  try
    repeat
      Result := Reader.NextEvent(E);
      if Result = lsClosed then
      begin
        SetLength(fItems, N);
        Result := lsOk;
        Break;
      end;
      if Result <> lsOk then
        Break;
      if N >= LDMaxTimelineEvents then
      begin
        Result := lsFull;
        Break;
      end;
      if N = Length(fItems) then
      begin
        Capacity := Length(fItems) * 2;
        if Capacity < 256 then
          Capacity := 256;
        if Capacity > LDMaxTimelineEvents then
          Capacity := LDMaxTimelineEvents;
        SetLength(fItems, Capacity);
      end;
      Item := Summary(E);
      fItems[N] := Item;
      Inc(N);
      Inc(fCounts[Item.Track]);
      Bin := 0;
      if fDuration <> 0 then
        Bin := Trunc((Item.TimeMs / fDuration) * (LDRecordingTimelineBins - 1));
      if Bin < 0 then
        Bin := 0;
      if Bin >= LDRecordingTimelineBins then
        Bin := LDRecordingTimelineBins - 1;
      Inc(fBins[Item.Track, Bin]);
    until False;
  finally
    Reader.Rewind;
    if Result <> lsOk then
      Clear;
  end;
end;

function TLdRecordingTimeline.GetCount: Integer;
begin
  Result := Length(fItems);
end;

function TLdRecordingTimeline.GetItem(Index: Integer): TLdTimelineItem;
begin
  Result := fItems[Index];
end;

function TLdRecordingTimeline.Through(TimeMs: QWord): Integer;
var
  L, H, M: Integer;
begin
  L := 0;
  H := Count;
  while L < H do
  begin
    M := L + (H - L) div 2;
    if fItems[M].TimeMs <= TimeMs then
      L := M + 1
    else
      H := M;
  end;
  Result := L;
end;

function TLdRecordingTimeline.TrackCount(Track: TLdTimelineTrack): Integer;
begin
  Result := fCounts[Track];
end;

function TLdRecordingTimeline.BinCount(Track: TLdTimelineTrack; Bin: Integer): Integer;
begin
  Result := fBins[Track, Bin];
end;

end.

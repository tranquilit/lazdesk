# Event timeline and track classification

`lazdesk.recording.timeline`

`TLdRecordingTimeline` indexes event summaries, not image/cursor payloads. `Build(Reader)` scans validated events then rewinds; call before playback or on separate reader. Returns status, with limit 1,000,000 events. `Clear` removes index. Track IDs are presentation categories: frame, delta, cursor, move, button, wheel, key, text, receipt, layout, epoch, marker.

| API | Result |
|---|---|
| Through(TimeMs) | Number of events <= time, includes ties in file order |
| TrackCount(Track) | Total per category |
| BinCount(Track,Bin) | Density per bin, 0..511; use valid range |
| Count / Items[Index] | Number and zero-based item (TimeMs, Track, Detail); check bounds |
| DurationMs | Indexed duration |
| TimelineTrackName(Track) | Human-readable label |

```pascal
Timeline := TLdRecordingTimeline.Create;
try
  Require(Timeline.Build(Reader), 'timeline');
  N := Timeline.Through(5000);
finally
  Timeline.Free;
end;
```

**Privacy:** summaries can contain key/text/marker details; hide by default in UI. Index is memory-only. Do not call Build while another consumer uses the same stream position.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.recording.timeline.pas) · interface ends before line 72.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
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
  // Private implementation members omitted.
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
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdRecordingTimeline.Build` | 178 | lsFull, lsInvalid, lsOk | — |

<!-- END GENERATED API -->

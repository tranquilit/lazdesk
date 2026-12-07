# LDREC writer, reader and playback

`lazdesk.recording`

New writers produce LDREC002; legacy writer explicitly produces LDREC001. Plain files use no Protector; protected files require an `ILdProtector` and unique 16-byte FileContext. Wrong context length raises `ELazDesk`; file open/create failures can raise stream exceptions. `fmCreate` overwrites existing file.

## Writer

| API | Contract |
|---|---|
| CreateRecordingWriter | Frame sink, v2 by default; optional protector/context |
| CreateLegacyRecordingWriter | v1 frame-only compatibility |
| CreateSessionRecordingWriter | v2 typed writer, optional tracks (default []) |
| ConsumeEncoded(Encoded) | Encode already done; write frame block, relative writer time |
| ElapsedMs | Monotonic milliseconds since writer creation |
| WriteEvent(Event) | Nondecreasing relative timestamp; rkEnd reserved; valid payload and reference sequence; input tracks explicit |
| Finish | Writes end block; check return before closing/releasing writer |

Statuses include `lsDenied` disabled tracks, `lsUnsupported` v1 typed event, `lsInvalid` bad payload/timestamp/sequence, `lsFailed` write exception, `lsClosed` finished/failed. Stop after terminal error. Use temporary `.part` file, release writer, rename only after successful Finish. Freeing the interface without Finish does not finalize.

```pascal
W := CreateSessionRecordingWriter('demo.ldrec');
E := Default(TLdRecordEvent);
E.Kind := rkMarker;
E.TimeMs := W.ElapsedMs;
E.Marker := 'Start';
Require(W.WriteEvent(E), 'marker');
Require(W.Finish, 'finish');
W := nil;
```

The v2 writer also supports `ILdCursorSink` via `Supports`, using arrival time.

## Reader and playback

`OpenRecording(FileName,Protector=nil)` exposes compatibility `Next(out Encoded)` (rejects deltas). `OpenSessionRecording` exposes typed reader for v1/v2. Header/key mode mismatch or open failure can raise. `NextEvent` returns next event, `lsClosed` after end, or validation/protection/read failure. `BuildIndex` validates all blocks, sequence/time and end marker, indexes independent frames; bounded index. `DurationMs`, `FormatVersion` expose metadata; `Rewind` resets stream. `SeekFrame(TimeMs,out Cursor,out Layout)` positions at nearest preceding independent frame, restores metadata immediately before it; starts from beginning if no prior frame. `ILdRecordingDiagnostics.LastError` provides block/offset after failure.

`TLdRecordingPlayback.Create(Reader)` manages decoder and compositor (codec registration required). `Step(out Event)` applies one event; `AdvanceTo(TimeMs)` applies events through target; `Seek(TimeMs)` rebuilds from index. Inspect `Frame`, `Cursor`, `Layout`, `LastEvent`, `PositionMs`; `OnEvent` optional observer. End returns closed, last image remains. No input injection. `CreateRecordingCapture(Reader)` exposes frames as capture source, including reconstruction through typed reader; no real-time scheduling.

```pascal
R := OpenSessionRecording('demo.ldrec');
Require(R.BuildIndex, 'index');
Player := TLdRecordingPlayback.Create(R);
try
  Require(Player.Seek(0), 'seek');
finally
  Player.Free;
end;
```

**Risk:** build index before starting playback; do not share reader cursor between playback and indexer. Input text, visual data and markers may be sensitive even when input tracks disabled. Graphical viewer currently cannot open encrypted files. See [recording guide](../guides/recording.md).

`ILdRecordingFinishAt.FinishAt(TimeMs)` optionally finalizes with an explicit relative duration, clamped to at least the last written event. Built-in writer implements this extension for asynchronous session recording. The LDREC001/002 binary format is unchanged.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.recording.pas) · interface ends before line 193.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  Classes,
  lazdesk.core,
  lazdesk.pipeline,
  lazdesk.security,
  lazdesk.codec,
  lazdesk.capture,
  lazdesk.cursor,
  lazdesk.input,
  lazdesk.compositor;

type
  /// Values are stable file identifiers, NOT network message identifiers.
  TLdRecordKind = (rkEnd, rkFrame, rkDelta, rkCursor, rkInput,
    rkTextReceipt, rkLayout, rkEpoch, rkMarker);

  /// One timestamped recording event with its kind, sequence and data.
  TLdRecordEvent = record
    Kind: TLdRecordKind;
    TimeMs: QWord;  // milliseconds since start, not UTC or frame sequence
    Encoded: TLdEncoded;
    Delta: TLdEncodedUpdate;
    Cursor: TLdCursor;
    Input: TLdInputEvent;
    Receipt: TLdTextReceipt;
    Layout: TLdDisplayLayout;
    Epoch: QWord;
    Marker: RawByteString;  // application-supplied UTF-8 annotation
  end;

  /// Optional event track included in a session recording.
  TLdRecordTrack = (rtMouse, rtKeyboard, rtText);

  /// Set of enabled optional recording tracks.
  TLdRecordTracks = set of TLdRecordTrack;

  /// Portable writer for encoded recording frames and finalization.
  ILdRecordingWriter = interface
    (ILdEncodedSink)['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A23}']
    /// Finalize the recording writer and return its completion status.
    function Finish: TLdStatus;
  end;

  /// Extended writer supporting timestamped session events and tracks.
  ILdSessionRecordingWriter = interface
    (ILdRecordingWriter)['{CB44230E-3934-4BFC-9DD9-B77DF7D29301}']
    /// Return elapsed recording time in milliseconds.
    function ElapsedMs: QWord;
    /// Append a session event to the recording.
    function WriteEvent(const Event: TLdRecordEvent): TLdStatus;
  end;

  /// Optional exact stop timestamp for asynchronous writers.
  ILdRecordingFinishAt = interface
    ['{55158706-B73D-4C5F-9D91-0A16BA919110}']
    /// Finalize the recording with the supplied elapsed duration.
    function FinishAt(TimeMs: QWord): TLdStatus;
  end;

  /// Sequential reader of encoded frames from a recording.
  ILdRecordingReader = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A24}']
    /// Encoded-frame compatibility API. Rejects differential recordings.
    function Next(out Encoded: TLdEncoded): TLdStatus;
  end;

  /// Extended reader for session events, duration and indexed seeking.
  ILdSessionRecordingReader = interface
    (ILdRecordingReader)['{CB44230E-3934-4BFC-9DD9-B77DF7D29302}']
    /// Read the next validated recording event.
    function NextEvent(out Event: TLdRecordEvent): TLdStatus;
    /// Reset the reader to the beginning of the recording events.
    procedure Rewind;
    /// Scan the recording to construct seek checkpoints.
    function BuildIndex: TLdStatus;
    /// Return the recording duration currently known to the reader.
    function DurationMs: QWord;
    /// Return the detected recording format version.
    function FormatVersion: Integer;
    /// Restore metadata immediately preceding the nearest independent frame.
    // NextEvent starts at that frame; before the first frame, starts at zero.
    function SeekFrame(TimeMs: QWord; out Cursor: TLdCursor;
      out Layout: TLdDisplayLayout): TLdStatus;
  end;

  /// Optional owner-thread incremental indexer. StepIndex processes at most
  // MaxEvents validated blocks. No concurrent playback during a scan.
  TLdIndexProgress = record
    BytesRead, TotalBytes: Int64;
    Keyframes: Integer;
  end;

  /// Optional incremental indexing interface.
  ILdRecordingIndex = interface
    ['{E57F0CDC-029A-4E1A-A947-C87F820B3160}']
    /// Begin constructing an index and reset previous index progress.
    function BeginIndex: TLdStatus;
    /// Process up to MaxEvents recording events and report indexing progress.
    function StepIndex(MaxEvents: Integer; out Progress: TLdIndexProgress): TLdStatus;
    /// Cancel incremental indexing and discard its partial result.
    procedure CancelIndex;
  end;

  /// Optional authenticated export/import of a recording seek index.
  ILdRecordingIndexCache = interface
    ['{E57F0CDC-029A-4E1A-A947-C87F820B3162}']
    /// Export an authenticated cache bound to the exact recording digest.
    function ExportIndex(const Digest: ILdRecordingDigest; const Protector: ILdProtector;
      out Cache: RawByteString): TLdStatus;
    /// Authenticate and validate a cached index against the current recording.
    function ImportIndex(const Cache: RawByteString; const Digest: ILdRecordingDigest;
      const Protector: ILdProtector): TLdStatus;
  end;

  /// Optional diagnostics, preserved after a failed BuildIndex (including its
  // internal Rewind). No changes to the existing reader interface vtable.
  ILdRecordingDiagnostics = interface
    ['{FB6A6F70-7127-43C1-9CE2-01ED5EFB6C47}']
    /// Return the reader's last diagnostic, including indexing failure details.
    function LastError: string;
  end;

  /// Owner-thread callback receiving a recording event applied by playback.
  TLdRecordEventHandler = procedure(const Event: TLdRecordEvent) of object;

  /// Owner-thread playback state machine reconstructing frame, layout and cursor events.
  // - Never injects recorded input. The caller presents Frame and Cursor
  // and decides how to display optional events.
  TLdRecordingPlayback = class
  // Private implementation members omitted.
  public
    /// Create playback state over a session recording reader.
    constructor Create(const Reader: ILdSessionRecordingReader);
    /// Apply the next recording event and expose it to the caller.
    function Step(out Event: TLdRecordEvent): TLdStatus;
    /// Apply events up to the specified recording time in milliseconds.
    function AdvanceTo(TimeMs: QWord): TLdStatus;
    /// Reposition playback using the recording's seek support and rebuild visible state.
    function Seek(TimeMs: QWord): TLdStatus;
    /// Current decoded playback frame.
    property Frame: TLdFrame read fFrame;
    /// Current recorded cursor state.
    property Cursor: TLdCursor read fCursor;
    /// Current recorded display layout.
    property Layout: TLdDisplayLayout read fLayout;
    /// Most recently applied recording event.
    property LastEvent: TLdRecordEvent read fLast;
    /// Current playback position in milliseconds.
    property PositionMs: QWord read fPosition;
    /// Optional callback for applied recording events.
    property OnEvent: TLdRecordEventHandler read fOnEvent write fOnEvent;
  end;

/// New writes default to LDREC002. Legacy output is explicit.
function CreateRecordingWriter(const FileName: string; const Protector: ILdProtector = nil;
  const FileContext: RawByteString = ''): ILdRecordingWriter;
/// Create a writer for the legacy LDREC001 format.
function CreateLegacyRecordingWriter(const FileName: string; const Protector: ILdProtector = nil;
  const FileContext: RawByteString = ''): ILdRecordingWriter;
/// Create an LDREC002 writer with optional event tracks and protection.
function CreateSessionRecordingWriter(const FileName: string; Tracks: TLdRecordTracks = [];
  const Protector: ILdProtector = nil; const FileContext: RawByteString = ''): ILdSessionRecordingWriter;
/// Open a recording for sequential encoded-frame reading.
function OpenRecording(const FileName: string; const Protector: ILdProtector = nil): ILdRecordingReader;
/// Open a recording for event-based reading and seeking.
function OpenSessionRecording(const FileName: string;
  const Protector: ILdProtector = nil): ILdSessionRecordingReader;
/// Adapt a recording reader to the portable capture interface.
function CreateRecordingCapture(const Reader: ILdRecordingReader): ILdCapture;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdWriter.Create` | 399 | — | ELazDesk: Encrypted recording requires unique 16-byte context |
| `TLdWriter.WriteEvent` | 471 | lsClosed, lsDenied, lsInvalid, lsUnsupported | — |
| `TLdWriter.FinishAt` | 543 | lsOk | — |
| `TLdReader.Create` | 563 | — | ELazDesk: Encrypted recording requires a protector; ELazDesk: Invalid recording protection mode; ELazDesk: Recording is not encrypted; ELazDesk: Truncated recording header (expected 25 bytes); ELazDesk: Unknown recording signature (expected LDREC001 or LDREC002) |
| `TLdReader.NextEvent` | 658 | lsAgain, lsClosed, lsInvalid, lsOk | — |
| `TLdReader.Next` | 733 | lsUnsupported | — |
| `TLdReader.BeginIndex` | 774 | lsAgain, lsOk | — |
| `TLdReader.StepIndex` | 797 | lsAgain, lsInvalid, lsOk | — |
| `TLdReader.ExportIndex` | 912 | lsInvalid | — |
| `TLdReader.ImportIndex` | 952 | lsFull, lsInvalid, lsOk | — |
| `TLdReader.SeekFrame` | 1043 | lsInvalid, lsOk | — |
| `TLdRecordingPlayback.Create` | 1099 | — | ELazDesk: Missing recording reader |
| `TLdRecordingPlayback.AdvanceTo` | 1213 | lsOk | — |
| `TLdPlayer.Create` | 1254 | — | ELazDesk: Missing recording |
| `TLdPlayer.Next` | 1272 | lsClosed, lsOk | — |

<!-- END GENERATED API -->

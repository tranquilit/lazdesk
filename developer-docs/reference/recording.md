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

[Read the complete Pascal source](../assets/source/lazdesk.recording.pas) · interface ends before line 127.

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
  // Values are stable file identifiers, NOT network message identifiers.
  TLdRecordKind = (rkEnd, rkFrame, rkDelta, rkCursor, rkInput,
    rkTextReceipt, rkLayout, rkEpoch, rkMarker);
  TLdRecordEvent = record
    Kind: TLdRecordKind;
    TimeMs: QWord; // milliseconds since start, not UTC or frame sequence
    Encoded: TLdEncoded;
    Delta: TLdEncodedUpdate;
    Cursor: TLdCursor;
    Input: TLdInputEvent;
    Receipt: TLdTextReceipt;
    Layout: TLdDisplayLayout;
    Epoch: QWord;
    Marker: RawByteString; // application-supplied UTF-8 annotation
  end;
  TLdRecordTrack = (rtMouse, rtKeyboard, rtText);
  TLdRecordTracks = set of TLdRecordTrack;

  ILdRecordingWriter = interface
    (ILdEncodedSink)['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A23}']
    function Finish: TLdStatus;
  end;

  ILdSessionRecordingWriter = interface
    (ILdRecordingWriter)['{CB44230E-3934-4BFC-9DD9-B77DF7D29301}']
    function ElapsedMs: QWord;
    function WriteEvent(const Event: TLdRecordEvent): TLdStatus;
  end;

  // Optional exact stop timestamp for asynchronous writers.
  ILdRecordingFinishAt = interface
    ['{55158706-B73D-4C5F-9D91-0A16BA919110}']
    function FinishAt(TimeMs: QWord): TLdStatus;
  end;

  ILdRecordingReader = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A24}']
    // Encoded-frame compatibility API. Rejects differential recordings.
    function Next(out Encoded: TLdEncoded): TLdStatus;
  end;

  ILdSessionRecordingReader = interface
    (ILdRecordingReader)['{CB44230E-3934-4BFC-9DD9-B77DF7D29302}']
    function NextEvent(out Event: TLdRecordEvent): TLdStatus;
    procedure Rewind;
    function BuildIndex: TLdStatus;
    function DurationMs: QWord;
    function FormatVersion: Integer;
    // Restore metadata immediately preceding the nearest independent frame.
    // NextEvent starts at that frame; before the first frame, starts at zero.
    function SeekFrame(TimeMs: QWord; out Cursor: TLdCursor;
      out Layout: TLdDisplayLayout): TLdStatus;
  end;

  // Optional diagnostics, preserved after a failed BuildIndex (including its
  // internal Rewind). No changes to the existing reader interface vtable.
  ILdRecordingDiagnostics = interface
    ['{FB6A6F70-7127-43C1-9CE2-01ED5EFB6C47}']
    function LastError: string;
  end;

  // Owner-thread state machine; never injects recorded input. The caller
  // presents Frame and Cursor and decides how to display optional events.
  TLdRecordEventHandler = procedure(const Event: TLdRecordEvent) of object;

  TLdRecordingPlayback = class
  // Private implementation members omitted.
  public
    constructor Create(const Reader: ILdSessionRecordingReader);
    function Step(out Event: TLdRecordEvent): TLdStatus;
    function AdvanceTo(TimeMs: QWord): TLdStatus;
    function Seek(TimeMs: QWord): TLdStatus;
    property Frame: TLdFrame read fFrame;
    property Cursor: TLdCursor read fCursor;
    property Layout: TLdDisplayLayout read fLayout;
    property LastEvent: TLdRecordEvent read fLast;
    property PositionMs: QWord read fPosition;
    property OnEvent: TLdRecordEventHandler read fOnEvent write fOnEvent;
  end;

// New writes default to LDREC002. Legacy output is explicit.
function CreateRecordingWriter(const FileName: string; const Protector: ILdProtector = nil;
  const FileContext: RawByteString = ''): ILdRecordingWriter;
function CreateLegacyRecordingWriter(const FileName: string; const Protector: ILdProtector = nil;
  const FileContext: RawByteString = ''): ILdRecordingWriter;
function CreateSessionRecordingWriter(const FileName: string; Tracks: TLdRecordTracks = [];
  const Protector: ILdProtector = nil; const FileContext: RawByteString = ''): ILdSessionRecordingWriter;
function OpenRecording(const FileName: string; const Protector: ILdProtector = nil): ILdRecordingReader;
function OpenSessionRecording(const FileName: string;
  const Protector: ILdProtector = nil): ILdSessionRecordingReader;
function CreateRecordingCapture(const Reader: ILdRecordingReader): ILdCapture;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdWriter.Create` | 312 | — | ELazDesk: Encrypted recording requires unique 16-byte context |
| `TLdWriter.WriteEvent` | 384 | lsClosed, lsDenied, lsInvalid, lsUnsupported | — |
| `TLdWriter.FinishAt` | 453 | lsOk | — |
| `TLdReader.Create` | 473 | — | ELazDesk: Encrypted recording requires a protector; ELazDesk: Invalid recording protection mode; ELazDesk: Recording is not encrypted; ELazDesk: Truncated recording header (expected 25 bytes); ELazDesk: Unknown recording signature (expected LDREC001 or LDREC002) |
| `TLdReader.NextEvent` | 567 | lsClosed, lsInvalid, lsOk | — |
| `TLdReader.Next` | 640 | lsUnsupported | — |
| `TLdReader.BuildIndex` | 674 | lsOk | — |
| `TLdReader.SeekFrame` | 765 | lsInvalid, lsOk | — |
| `TLdRecordingPlayback.Create` | 819 | — | ELazDesk: Missing recording reader |
| `TLdRecordingPlayback.AdvanceTo` | 929 | lsOk | — |
| `TLdPlayer.Create` | 967 | — | ELazDesk: Missing recording |
| `TLdPlayer.Next` | 985 | lsClosed, lsOk | — |

<!-- END GENERATED API -->

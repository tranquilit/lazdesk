# Record an authorized capture

`lazdesk.recording.capture`

`TLdCaptureRecorder.Create(Source,Encoder,Writer,CursorProvider,Differential,AllowUnverified)` adapts a native or test source to LDREC002. Non-nil source, encoder, writer; cursor provider may be nil. Source guard and revision are queried. Does not monitor native key presses or inject input. Caller owns capture lifetime and finalizes writer.

| Method | Contract |
|---|---|
| CaptureFrame(out Frame) | `lsOk` acquired (may be unchanged), `lsAgain` no frame; checks guard, geometry, layout, sequence, encoder and write status |
| SampleCursor | `lsOk` changed cursor recorded, `lsAgain` unchanged/unavailable; checks guard and current frame context |
| AddMarker(Value) | Write timestamped marker, <=4096 bytes; status |
| Cursor | Last recorded cursor |
| Captured / VideoUpdates / Blocks | Counters |

```pascal
Recorder := TLdCaptureRecorder.Create(Capture, Encoder, Writer,
  CursorProvider, True, False);
try
  S := Recorder.CaptureFrame(Frame);
  if S = lsOk then Recorder.SampleCursor;
finally
  Recorder.Free;
end;
Require(Writer.Finish, 'finish');
```

**Risk:** do not reuse after terminal error. Call SampleCursor periodically even without fresh frames, when geometry valid. Native capture/guard and writer remain owner-thread operations. Reference GUI may block while encoding; target FPS is not guaranteed. See `session_capture.lpi`.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.recording.capture.pas) · interface ends before line 56.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core,
  lazdesk.capture,
  lazdesk.desktop,
  lazdesk.cursor,
  lazdesk.codec,
  lazdesk.processing,
  lazdesk.recording;

type
  // Owner-thread adapter from a capture to LDREC. No native input monitoring,
  // network or LCL dependency. Caller owns the capture and finalizes the writer.
  // Stop using this instance after a terminal error (including a write error).
  TLdCaptureRecorder = class
  // Private implementation members omitted.
  public
    constructor Create(const Source: ILdCapture; const Encoder: ILdEncoder;
      const Writer: ILdSessionRecordingWriter; const CursorProvider: ILdCursorProvider;
      Differential, AllowUnverified: Boolean);
    // lsOk = acquired frame (possibly no changed pixels). lsAgain = no frame.
    function CaptureFrame(out Frame: TLdFrame): TLdStatus;
    // lsOk = a changed cursor snapshot was written. lsAgain = no update.
    function SampleCursor: TLdStatus;
    function AddMarker(const Value: RawByteString): TLdStatus;
    property Cursor: TLdCursor read fCursor;
    property Captured: QWord read fCaptured;
    property VideoUpdates: QWord read fVideoUpdates;
    property Blocks: QWord read fBlocks;
  end;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdCaptureRecorder.Create` | 63 | — | ELazDesk: Missing recording capture, encoder or writer |
| `TLdCaptureRecorder.CaptureFrame` | 102 | lsAgain, lsDenied, lsInvalid, lsOk, lsUnsupported | — |
| `TLdCaptureRecorder.SampleCursor` | 208 | lsAgain, lsDenied, lsInvalid, lsUnsupported | — |
| `TLdCaptureRecorder.AddMarker` | 254 | lsDenied, lsInvalid | — |

<!-- END GENERATED API -->

# Deferred presentation queue

`lazdesk.presentation`

`ILdFrameUpdateSink.ConsumeUpdate(Frame,BaseSequence,Areas)` accepts a **complete immutable frame** plus optional damage hints. Base 0 means full refresh; if consumer does not hold exact base, redraw all. `DeliverFrame` uses optional update interface or ordinary `Consume`.

`TLdPresentationQueue.Create(Sink)` requires nonnil sink. `Submit(Frame,BaseSequence,Areas)` validates monotonic sequence, max128 areas, full snapshot and damage. Coalesces latest pending frame, retains damage only for continuous compatible bases, otherwise full refresh. `SubmitCursor(Cursor)` validates and retains latest cursor if sink supports it. `Drain` calls sink on owner thread, returns lsAgain with no pending work, otherwise sink status; on failure retries future presentation as full refresh. `Reset` clears sequence/pending (not cumulative stats). `PresentedSequence` reflects successful consumption; `Stats` counts submitted/presented/coalesced/full refreshes.

```pascal
Q := TLdPresentationQueue.Create(Sink);
try
  Require(Q.Submit(Frame, 0, nil), 'submit');
  S := Q.Drain; // on consumer thread; no pending work is normal
finally
  Q.Free;
end;
```

**Risk:** owner-thread only, not a synchronized queue. Submit/ACK means ownership accepted, not rendered pixels. `TLdRemoteClient` integrates it via EnableDeferredPresentation + PresentPending. Never run LCL sink off-thread.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.presentation.pas) · interface ends before line 68.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core,
  lazdesk.pipeline,
  lazdesk.cursor;

type
  /// Optional renderer capability. Frame is always a complete immutable
  // snapshot. BaseSequence=0 requests a full refresh. A renderer must fall
  // back to a full refresh if it does not hold that exact base sequence.
  ILdFrameUpdateSink = interface
    ['{F31B238D-2C75-4AFB-A954-C25D286B0DA1}']
    /// Present an updated frame using damage relative to the supplied base sequence.
    function ConsumeUpdate(const Frame: TLdFrame; BaseSequence: QWord;
      const Areas: TLdRects): TLdStatus;
  end;

  /// Counters for submitted, presented, coalesced and fully refreshed frames.
  TLdPresentationStats = record
    Submitted, Presented, Coalesced, FullRefreshes: QWord;
  end;

  /// One pending snapshot plus one cursor. Owner-thread only; no network,
  // widgetset or codec dependency. Submit acknowledges ownership transfer,
  // not successful painting. Drain is called at the consumer's cadence.
  TLdPresentationQueue = class
  // Private implementation members omitted.
  public
    /// Initialize a presentation queue targeting the supplied frame sink.
    constructor Create(const Sink: ILdFrameSink);
    /// Queue a frame for presentation, coalescing any obsolete pending update.
    function Submit(const Frame: TLdFrame; BaseSequence: QWord;
      const Areas: TLdRects): TLdStatus;
    /// Queue cursor state for presentation independently of frame pixels.
    function SubmitCursor(const Cursor: TLdCursor): TLdStatus;
    /// Present queued updates on the renderer's owner thread.
    function Drain: TLdStatus;
    /// Discard pending frame/cursor data and invalidate the remembered presentation sequence.
    procedure Reset;
    /// Return the sequence of the last successfully presented frame.
    property PresentedSequence: QWord read fPresented;
    /// Return presentation counters and timing information.
    property Stats: TLdPresentationStats read fStats;
  end;

/// Clear a sink if it implements the optional frame-clear interface.
procedure ClearFrameSink(const Sink: ILdFrameSink);

/// Use the update-aware sink when available, otherwise deliver the complete frame.
function DeliverFrame(const Sink: ILdFrameSink; const Frame: TLdFrame;
  BaseSequence: QWord; const Areas: TLdRects): TLdStatus;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `DeliverFrame` | 84 | lsInvalid | — |
| `TLdPresentationQueue.Create` | 97 | — | ELazDesk: Missing presentation sink |
| `TLdPresentationQueue.Submit` | 116 | lsInvalid, lsOk | — |
| `TLdPresentationQueue.SubmitCursor` | 170 | lsInvalid, lsOk | — |
| `TLdPresentationQueue.Drain` | 179 | lsAgain | — |

<!-- END GENERATED API -->

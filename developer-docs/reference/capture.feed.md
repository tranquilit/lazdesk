# Shared capture feed

`lazdesk.capture.feed` bridges an acquisition and multiple independent pull consumers. Create a feed bound to one `ILdCapture`; call `Pump` **or** attach it as an `ILdSampleSink` to a pipeline bound to the same source. Never use both producers. `Snapshot` is non-consuming; `NewReader` returns an independent `ILdCapture` implementing the sample, layout, guard and revision interfaces. A reader returns `lsAgain` if no newer publication is available; closing a reader does not close the feed. Closing the feed invalidates all readers but does not close the physical capture.

The feed uses latest-wins publication (not an archival queue), one monotone generation, immutable pixel buffers and detached layout arrays. By default snapshots expire after 1000 ms. Native or upstream share revision changes invalidate the old snapshot. Guard failures invalidate the snapshot and latch denial; create a new explicitly authorized source/feed after revocation. A source without a guard is treated as host-owned/synthetic, as in the session API. An explicit `AllowUnverified` only allows `lsUnsupported`, never denial.

**Ownership:** owner-thread only, including reader calls. A native desktop worker can run acquisition internally; callers must not use a feed concurrently. Submit original samples associated with the bound physical source if using geometry/input adapters. Do not retain or publish snapshots after authorization loss. See [shared capture guide](../guides/shared-capture.md).

## Constructor and operation details

| Parameter | Default | Meaning |
|---|---|---|
| `Source` | Required | One physical source; non-nil. The feed retains a reference but does not close it. |
| `AllowUnverified` | False | Tolerate only an unavailable (`lsUnsupported`) guard. Never allows explicit denial or revocation. |
| `MaxAgeMs` | 1000 | Positive age limit of stored publication, in monotonic milliseconds. This is snapshot expiry, not a desktop permission cache or a frame-rate setting. |

| Method | What to expect |
|---|---|
| `Pump` | Acquire one coherent sample and publish it; returns source or publication status. Use only if no pipeline pumps the same source. |
| `Snapshot(out Sample)` | Non-consuming latest publication, `lsOk` if valid and not expired, `lsAgain` when absent/expired or invalidated. Guard error is terminal. |
| `NewReader` | Independent pull cursor; use `AcquireSample`/`NextSample`; a slow reader skips intermediate frames. |
| `CheckAccess` | Checks bound guard and revisions; invalidates stale samples; denial latches. |
| `Revision` / `ShareRevision` | Last observed upstream epochs, not time or peer ID. Call after access check. |
| `Close` | Invalidate feed and readers, release references; caller still owns physical capture. |

```pascal
Feed := CreateCaptureFeed(Source, False, 1000);
Pipeline := TLdPipeline.Create(Source);
Pipeline.AddSampleSink(Feed as ILdSampleSink);
ReaderA := Feed.NewReader;
ReaderB := Feed.NewReader;
// One Pipeline.Step per acquisition; each reader can independently
// AcquireSample(ReaderA, SampleA) / AcquireSample(ReaderB, SampleB).
```

Use a latest-wins feed for interactive preview or remote sharing, not as a lossless recorder buffer. Do not set expiry so long that a stalled producer can display outdated content indefinitely. See [application integration](../guides/integration.md).

## Shared derived surfaces and counters

The feed caches one transformed sample for an identical source generation, rectangle, dimensions and format. The cache may reuse immutable source-identical buffers across successive generations. It is bounded to one derived result, not a general-purpose surface pool. Readers retain layout/sequence metadata rather than keeping old pixels solely for `DescribeLayout`. Revocation and revision changes invalidate cached samples. Query `ILdCaptureFeedMetrics` for access checks, published samples, snapshots and transform hits/misses; these are counters, not CPU measurements.

## Shared retained-byte budget

`CreateCaptureFeed(Source, AllowUnverified=False, MaxAgeMs=1000, Budget=nil)` may share an `ILdQueueBudget` with other components. The feed accounts for the retained source sample and its one derived entry; a derived frame sharing the same immutable buffer is not charged twice. Under budget pressure, it first evicts the optional derived entry. If source retention still fails, publication returns `lsFull` and invalidates the old sample. A derived result that cannot be cached can still be returned to its caller. Counters `RetainedBytes`, `BudgetDrops`, `UncachedTransforms` describe this behavior. `Close`/destruction releases reservations. Caller-held buffers, transient transformations, native and GPU allocations are outside this accounting. `AccessDetails` on the feed and its readers reports the last check, without a new native call; `CheckAccess` retains its existing fail-closed behavior.

## Revocation and unchanged samples

The optional trailing `Revocation` argument to `CreateCaptureFeed` lets a host invalidate its context independently of the native guard. A set signal is terminal; retained frames, derived cache and their budget reservations are released on the next check. Exact unchanged hints can reuse the previous immutable buffer even when a backend supplies a different allocation. `UnchangedReuses` counts that path; stale damage references never authorize reuse. Managed SDK previews keep the last rendered sequence separate from skipped unchanged samples and rebase their next update accordingly. If an application clears a sink independently, reset/recreate its managed preview rather than relying on a skipped unchanged sample to repaint it.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.capture.feed.pas) · interface ends before line 65.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  SysUtils,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.desktop,
  lazdesk.pipeline,
  lazdesk.transport;

type
  /// Owner-thread only, like ILdCapture. Frames are immutable. Each reader has
  // its own publication cursor; slow readers skip intermediate samples.
  TLdCaptureFeedStats = record
    AccessChecks, Published, Snapshots, TransformHits, TransformMisses: QWord;
    BudgetDrops, UncachedTransforms, RetainedBytes, UnchangedReuses: QWord;
  end;

  /// Optional feed interface exposing retained-buffer and reuse statistics.
  ILdCaptureFeedMetrics = interface
    ['{C7849273-5CA0-4A56-A429-690D5523C8B5}']
    /// Return the current capture-feed counters.
    function Stats: TLdCaptureFeedStats;
  end;

  /// Optional feed service for sharing a derived frame between consumers.
  ILdDerivedFrameCache = interface
    ['{C7849273-5CA0-4A56-A429-690D5523C8B6}']
    /// Obtain a transformed sample frame, reusing an identical cached transformation when
    // possible.
    function Transform(const Source: TLdCaptureSample; const Area: TLdRect;
      W, H: Integer; Fmt: TLdPixelFormat; out Frame: TLdFrame): TLdStatus;
  end;

  /// Owner-thread latest-sample feed with independent capture readers.
  ILdCaptureFeed = interface
    ['{910F36B5-59A7-4F86-9CC9-BC9438C22702}']
    /// Acquire and publish a sample directly from the source; do not also pump it through a
    // pipeline.
    function Pump: TLdStatus;
    /// Return the current fresh authorized sample without advancing a reader.
    function Snapshot(out Sample: TLdCaptureSample): TLdStatus;
    /// Create an independent reader of this feed's latest published samples.
    function NewReader: ILdCapture;
    /// Check authorization and invalidate retained data on loss of access.
    function CheckAccess: TLdStatus;
    /// Return the native desktop revision observed by the feed.
    function Revision: QWord;
    /// Return the source selection revision observed by the feed.
    function ShareRevision: QWord;
    /// Invalidate the feed and all readers; release retained sample references.
    procedure Close;
  end;

/// Create a feed over Source with a maximum sample age and optional retention budget.
function CreateCaptureFeed(const Source: ILdCapture;
  AllowUnverified: Boolean = False; MaxAgeMs: Cardinal = 1000;
  const Budget: ILdQueueBudget = nil;
  const Revocation: ILdDesktopRevocation = nil): ILdCaptureFeed;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdCaptureFeed.CheckAccess` | 215 | lsClosed, lsDenied, lsOk | — |
| `TLdCaptureFeed.Snapshot` | 392 | lsAgain | — |
| `TLdCaptureFeed.Transform` | 412 | lsAgain, lsOk | — |
| `TLdFeedReader.CheckAccess` | 484 | lsClosed | — |

<!-- END GENERATED API -->

# Asynchronous media jobs

`lazdesk.video.worker`

Use these helpers for CPU work only. `TLdEncodeJob` supplies immutable Current/Previous, full-frame flags, delta byte limit, tile-cache flag and acknowledged Bases/RefreshBases. `TLdPreparedVideo` holds frame metadata/snapshot plus serialized full/delta data or per-base Variants. `TLdDecodeJob` selects Full or Delta + Base with IsDelta.

| API | Result |
|---|---|
| `PrepareVideo` | Full/delta serialization; `lsAgain` if unchanged and no required full; propagates codec errors |
| `PrepareCachedVideo` | Update cache, create variants for up to 8 requested bases (duplicates coalesced); uses full fallback where necessary |
| `DecodeVideo` | Full decode or transactional delta; validates frame/sequence, resets decoder on failure; `lsFailed` for caught exceptions |
| `TLdEncodeWorker.Create(Encoder,Detector,TileSize=256)` | Starts single-job worker with optional tile cache |
| `TLdDecodeWorker.Create(Decoder)` | Starts single-job decoder with persistent pooled compositor |
| `Submit(Job)` / `Take(Status,Result)` | Boolean accepted/available; one job until result taken |
| `Busy` | True for queued/running/completed but not consumed job |

```pascal
if not W.Busy then W.Submit(Job);
if W.Take(S, Prepared) then
  if S = lsOk then
    Body := Prepared.FullData;
```

Free workers before releasing dependencies. Do not access encoder/decoder/cache concurrently. Jobs share reference-counted snapshots: no mutation through pointers. A prepared result is not a protocol envelope; an epoch change may require discarding it. See [session](session.md).

## Cache retention and reset

`TLdEncodeWorker.Create` accepts an optional shared budget for its tile cache. `TileStats` returns a synchronized snapshot of retained/peak bytes and budget rejections. `ResetCache` clears an idle cache immediately or schedules clearing after the outstanding result is taken. It does not cancel native encoding; an in-flight job must finish and its result be discarded if obsolete. Use the existing owner-thread Submit/Take protocol.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.video.worker.pas) · interface ends before line 150.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  Classes,
  SysUtils,
  SyncObjs,
  lazdesk.core,
  lazdesk.codec,
  lazdesk.processing,
  lazdesk.tiles,
  lazdesk.compositor,
  lazdesk.transport;

type
  /// Immutable encoding input containing current/base frames, damage and consumer requirements.
  TLdEncodeJob = record
    Current, Previous: TLdFrame;
    Damage: TLdFrameDamage;
    ForceFull, NeedFull: Boolean;
    MaxDeltaBytes: Integer;
    UseTileCache: Boolean;
    Bases, RefreshBases: array of QWord;
  end;

  /// Serialized video update for a particular consumer base sequence.
  TLdVideoVariant = record
    BaseSequence: QWord;
    Status: TLdStatus;
    Data: RawByteString;
  end;

  /// Collection of prepared variants for different acknowledged bases.
  TLdVideoVariants = array of TLdVideoVariant;

  /// Media serialization only: no session, socket or protocol envelope.
  TLdPreparedVideo = record
    Frame: TLdFrame;
    BaseSequence: QWord;
    ForceFull: Boolean;
    FullData, DeltaData: RawByteString;
    TileMode: Boolean;
    Variants: TLdVideoVariants;
  end;

  /// Decode request containing a full image or a delta and its base frame.
  TLdDecodeJob = record
    Base: TLdFrame;
    Full: TLdEncoded;
    Delta: TLdEncodedUpdate;
    IsDelta: Boolean;
  end;

  /// Lifecycle states of the single-slot video worker job.
  TLdVideoJobState = (vjsIdle, vjsQueued, vjsRunning, vjsDone);

  /// A bounded single-job worker. The owner submits an immutable snapshot
  // and retrieves the result. No native desktop, LCL or transport calls.
  // Codec/detector implementations must support exclusive use on a worker
  // thread; their owner must not call them between Submit and Take.
  TLdVideoJobThread = class(TThread)
  protected
    fJobLock: TRTLCriticalSection;
    fJobWake: TEvent;
    fJobState: TLdVideoJobState;
    fWorkStatus: TLdStatus;
    fWorkerStarted: Boolean;
    /// Initialize the synchronization state of a suspended single-job worker.
    constructor Create;
    /// Start the initialized worker after its subclass is ready.
    procedure StartWorker;
    /// Terminate and join the worker before releasing its resources.
    procedure StopWorker;
    /// Process queued jobs and publish their results under the job synchronization contract.
    procedure Execute; override;
    /// Execute the current job exclusively on the worker thread.
    function Work: TLdStatus; virtual; abstract;
  public
    /// Stop the worker and release synchronization resources.
    destructor Destroy; override;
    /// Report whether the job slot is occupied.
    function Busy: Boolean;
  end;

  /// Single-job worker owning the encoder, damage detector and optional tile cache.
  TLdEncodeWorker = class(TLdVideoJobThread)
  // Private implementation members omitted.
  protected
    /// Execute the current job exclusively on the worker thread.
    function Work: TLdStatus; override;
  public
    /// Initialize and start an encoding worker with optional tile retention budget.
    constructor Create(const Encoder: ILdEncoder; const Detector: ILdDamageDetector;
      TileSize: Integer = 256; const Budget: ILdQueueBudget = nil);
    /// Join the worker before releasing encoder and cache resources.
    destructor Destroy; override;
    /// Idle cache is released immediately. If encoding is in flight, release
    // it at Take; the caller must discard an obsolete prepared result.
    procedure ResetCache;
    /// Return the last published tile-cache statistics.
    function TileStats: TLdTileCacheStats;
    /// Submit a job only when the worker slot is available.
    function Submit(const Job: TLdEncodeJob): Boolean;
    /// Retrieve a completed job result and release the slot; false if no result is ready.
    function Take(out Status: TLdStatus; out Video: TLdPreparedVideo): Boolean;
  end;

  /// Single-job worker owning the decoder and composition state.
  TLdDecodeWorker = class(TLdVideoJobThread)
  // Private implementation members omitted.
  protected
    /// Execute the current job exclusively on the worker thread.
    function Work: TLdStatus; override;
  public
    /// Initialize and start a decoding worker using the supplied decoder.
    constructor Create(const Decoder: ILdDecoder);
    /// Submit a job only when the worker slot is available.
    function Submit(const Job: TLdDecodeJob): Boolean;
    /// Retrieve a completed job result and release the slot; false if no result is ready.
    function Take(out Status: TLdStatus; out Frame: TLdFrame): Boolean;
  end;

/// Prepare serialized full and/or differential updates for an encoding job.
function PrepareVideo(const Job: TLdEncodeJob; const Encoder: ILdEncoder;
  const Detector: ILdDamageDetector; out Video: TLdPreparedVideo): TLdStatus;
/// Prepare updates using the tile cache and the requested consumer base sequences.
function PrepareCachedVideo(const Job: TLdEncodeJob; const Encoder: ILdEncoder;
  Cache: TLdTileCache; out Video: TLdPreparedVideo): TLdStatus;
/// Decode a full or differential video job into a portable frame.
function DecodeVideo(const Job: TLdDecodeJob; const Decoder: ILdDecoder;
  out Frame: TLdFrame): TLdStatus;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `PrepareVideo` | 156 | lsAgain, lsInvalid, lsOk | — |
| `PrepareCachedVideo` | 205 | lsAgain, lsInvalid, lsOk | — |
| `TLdEncodeWorker.Create` | 421 | — | ELazDesk: Missing encode worker components |
| `TLdDecodeWorker.Create` | 531 | — | ELazDesk: Missing decoder |

<!-- END GENERATED API -->

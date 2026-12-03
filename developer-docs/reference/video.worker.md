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

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.video.worker.pas) · interface ends before line 114.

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
  lazdesk.compositor;

type
  TLdEncodeJob = record
    Current, Previous: TLdFrame;
    ForceFull, NeedFull: Boolean;
    MaxDeltaBytes: Integer;
    UseTileCache: Boolean;
    Bases, RefreshBases: array of QWord;
  end;

  TLdVideoVariant = record
    BaseSequence: QWord;
    Status: TLdStatus;
    Data: RawByteString;
  end;
  TLdVideoVariants = array of TLdVideoVariant;

  // Media serialization only: no session, socket or protocol envelope.
  TLdPreparedVideo = record
    Frame: TLdFrame;
    BaseSequence: QWord;
    ForceFull: Boolean;
    FullData, DeltaData: RawByteString;
    TileMode: Boolean;
    Variants: TLdVideoVariants;
  end;

  TLdDecodeJob = record
    Base: TLdFrame;
    Full: TLdEncoded;
    Delta: TLdEncodedUpdate;
    IsDelta: Boolean;
  end;

  TLdVideoJobState = (vjsIdle, vjsQueued, vjsRunning, vjsDone);

  // A bounded single-job worker. The owner submits an immutable snapshot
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
    constructor Create;
    procedure StartWorker;
    procedure StopWorker;
    procedure Execute; override;
    function Work: TLdStatus; virtual; abstract;
  public
    destructor Destroy; override;
    function Busy: Boolean;
  end;

  TLdEncodeWorker = class(TLdVideoJobThread)
  // Private implementation members omitted.
  protected
    function Work: TLdStatus; override;
  public
    constructor Create(const Encoder: ILdEncoder; const Detector: ILdDamageDetector;
      TileSize: Integer = 256);
    destructor Destroy; override;
    function Submit(const Job: TLdEncodeJob): Boolean;
    function Take(out Status: TLdStatus; out Video: TLdPreparedVideo): Boolean;
  end;

  TLdDecodeWorker = class(TLdVideoJobThread)
  // Private implementation members omitted.
  protected
    function Work: TLdStatus; override;
  public
    constructor Create(const Decoder: ILdDecoder);
    function Submit(const Job: TLdDecodeJob): Boolean;
    function Take(out Status: TLdStatus; out Frame: TLdFrame): Boolean;
  end;

function PrepareVideo(const Job: TLdEncodeJob; const Encoder: ILdEncoder;
  const Detector: ILdDamageDetector; out Video: TLdPreparedVideo): TLdStatus;
function PrepareCachedVideo(const Job: TLdEncodeJob; const Encoder: ILdEncoder;
  Cache: TLdTileCache; out Video: TLdPreparedVideo): TLdStatus;
function DecodeVideo(const Job: TLdDecodeJob; const Decoder: ILdDecoder;
  out Frame: TLdFrame): TLdStatus;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `PrepareVideo` | 120 | lsAgain, lsInvalid, lsOk | — |
| `PrepareCachedVideo` | 169 | lsAgain, lsInvalid, lsOk | — |
| `TLdEncodeWorker.Create` | 385 | — | ELazDesk: Missing encode worker components |
| `TLdDecodeWorker.Create` | 456 | — | ELazDesk: Missing decoder |

<!-- END GENERATED API -->

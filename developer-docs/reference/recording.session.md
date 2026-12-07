# Remote session recording

`lazdesk.recording.session` · LazDeskCore · owner-thread only.

`CreateSessionRecorder(Writer, Encoder, Tracks=[], Differential=True)` returns a reference-counted observer. It requires a separate RAW, RLE or JPEG encoder and an LDREC002 writer configured with the same tracks. Nil dependencies or H.264 raise `ELazDesk`. The observer holds both interfaces and does not own the session. `Frame` accepts validated, increasing snapshots and matching layout; `Cursor` deduplicates snapshots; `Input`, `Receipt` and `Notice` write typed blocks and metadata markers. `LastStatus` latches the first write/encode failure. `Finish` closes the writer reference and returns the final status; call once after detaching/destroying the session. Do not write separately to the same writer. Custom observer implementations must not raise, reenter the session or access native resources.

```pascal
Recorder := CreateAsyncSessionRecorder(
  CreateSessionRecordingWriter('demo.ldrec.part', [rtMouse]),
  CreateEncoder(lcRle), [rtMouse]);
Server.SetRecorder(Recorder); // also valid with active peers
// Server.Step repeatedly.
Server.SetRecorder(nil); // detach before Finish
Require(Recorder.Finish, 'recording');
Recorder := nil;
```

The server records authorized prepared source snapshots, not the exact compressed stream per peer. The viewer records successfully decoded/submitted snapshots, not necessarily every image drawn by LCL. Both use a separate reference chain, epoch/layout blocks, optional deltas and full frames at least every two seconds **when updates arrive**. A marker precedes input/receipt blocks: `peer=N`, where positive IDs identify connections within one server instance and 0 is the viewer. Server input status is the logical injector's return, not proof of a physical event; viewer status means queued, not injected. Text receipts report the accepted prefix. Input tracks default off. No local global keyboard monitoring, clipboard contents, token or credentials are recorded as metadata. Pixels themselves may contain secrets. Marker attribution is compatible with LDREC002, not a new binary participant field.

**Warning:** the synchronous observer adds CPU and disk I/O to the session owner; reference apps now use the async observer. The included observer latches failures and stops recording; it does not stop sharing. A file with an error remains incomplete. Reference apps use `.part`, reject existing files and publish on successful finish. API accepts a protected writer; GUI/CLI demo files are cleartext. See [recording guide](../guides/recording.md).

## Async recorder

`CreateAsyncSessionRecorder(Writer, Encoder, Tracks=[], Differential=True, MaxJobs=256, MaxBytes=128*1024*1024)` returns the same observer contract. Queue limits: 1–4096 jobs and 1 byte–1 GiB accounted snapshot memory (including the in-flight job, excluding encoder internals and its previous frame). A job uses an immutable frame/cursor snapshot; layout arrays are copied. Calls submit in FIFO order and capture timestamps immediately. Do not mutate published buffers or access the writer/encoder concurrently. Worker exceptions latch `lsFailed`; queue saturation latches `lsFull`, drops pending work and prevents a finalized file. No silently truncated successful recording.

`ILdRecorderQueue.QueueStats` reports pending and peak jobs/bytes, completed jobs. `Finish` drains and joins the worker, returns first failure or `lsOk`; it can block while encoding/writing. The built-in writer supports `ILdRecordingFinishAt` to retain the stop timestamp, not worker drain time. Destroying without Finish aborts. Caller must detach before Finish; a new observer seeds from the currently available frame/layout, if any. The reference server starts recording via CLI before sharing; viewer can start and stop while connected. Participant attribution remains marker-based in LDREC002.

## Optional reuse of complete network images

The synchronous and asynchronous factory functions append `ReuseNetworkFull=False`. `ILdSessionEncodedRecorder` is an optional trusted local producer interface. `FrameWithFull` can use a complete independent image of the same codec, sequence, timestamp and dimensions instead of encoding those pixels again. H264 and peer-specific deltas are not accepted for reuse. An incompatible/missing full frame falls back to the recorder's own encoder and reference chain. Network JPEG quality may vary; opt out to retain a separately controlled recording quality. The caller must only supply encoded data known to represent the exact source sample; this is not validation of arbitrary untrusted compressed bytes. The server offers available full frames from its preparation path; independent SDK recording still encodes independently.

The asynchronous factory additionally accepts `Budget: ILdQueueBudget=nil`. Retained jobs (including the in-flight job and optional full encoded bytes) reserve this budget; completion/cancellation releases it. Overflow latches `lsFull` and leaves an incomplete file, never silently drops recording events. The budget counts jobs, not native encoder workspaces or all downstream memory. Existing callers and defaults are unchanged.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.recording.session.pas) · interface ends before line 84.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core,
  lazdesk.codec,
  lazdesk.cursor,
  lazdesk.input,
  lazdesk.processing,
  lazdesk.recording,
  lazdesk.transport;

type
  /// Observer, called only on the session owner thread. A separate encoder
  // is required (never reuse the network encoder while it owns a worker).
  // Peer=0 is the local viewer; positive IDs are server-local connection IDs.
  // LDREC002 attribution is a marker immediately before the input/receipt.
  ILdSessionRecorder = interface
    ['{F77F7CA8-0C82-43F8-8304-BC0C1AB441F2}']
    /// Submit a frame and its authorized layout for the supplied session epoch.
    procedure Frame(const Value: TLdFrame; const Layout: TLdDisplayLayout; Epoch: QWord);
    /// Record a cursor update when its track is enabled.
    procedure Cursor(const Value: TLdCursor);
    /// Record an authorized input event when its track is enabled.
    procedure Input(Peer: QWord; const Value: TLdInputEvent; Status: TLdStatus);
    /// Record an input-operation receipt when its track is enabled.
    procedure Receipt(Peer: QWord; const Value: TLdTextReceipt);
    /// Record a session notice when its track is enabled.
    procedure Notice(Peer: QWord; const Value: RawByteString);
    /// Return the latest recorder operation status.
    function LastStatus: TLdStatus;
    /// Finalize the recorder and return its status.
    function Finish: TLdStatus;
  end;

// Optional trusted local producer contract, not for untrusted wire data.
// A recorder may reuse a complete independent network frame of its codec.
// Its own base/timeline remain independent; peer-specific deltas are not reused.
type
  /// Optional recorder contract for reusing a compatible independent network encoding.
  ILdSessionEncodedRecorder = interface
    ['{F77F7CA8-0C82-43F8-8304-BC0C1AB441F3}']
    /// Report whether the recorder opted into compatible full-frame reuse.
    function ReuseNetworkFullFrames: Boolean;
    /// Submit a frame with its available independent network encoding for optional reuse.
    procedure FrameWithFull(const Value: TLdFrame; const Layout: TLdDisplayLayout;
      Epoch: QWord; const Full: TLdEncoded);
  end;

/// Create a session recorder with the supplied writer, encoder and track policy.
function CreateSessionRecorder(const Writer: ILdSessionRecordingWriter;
  const Encoder: ILdEncoder; Tracks: TLdRecordTracks = [];
  Differential: Boolean = True; ReuseNetworkFull: Boolean = False): ILdSessionRecorder;

/// FIFO worker with bounded snapshot memory. Overflow latches lsFull and
// leaves an incomplete file; no event is silently discarded in a valid file.
// Writer/encoder must permit exclusive ownership on a worker thread.
function CreateAsyncSessionRecorder(const Writer: ILdSessionRecordingWriter;
  const Encoder: ILdEncoder; Tracks: TLdRecordTracks = [];
  Differential: Boolean = True; MaxJobs: Integer = 256;
  MaxBytes: Int64 = 128 * 1024 * 1024; ReuseNetworkFull: Boolean = False;
  const Budget: ILdQueueBudget = nil): ILdSessionRecorder;

type
  /// Counters for the asynchronous recording queue and its retained bytes.
  TLdRecorderQueueStats = record
    PendingJobs, PeakJobs: Integer;
    PendingBytes, PeakBytes: Int64;
    ProcessedJobs: QWord;
  end;

  /// Optional interface exposing asynchronous recorder queue metrics.
  ILdRecorderQueue = interface
    ['{E3F10681-0AA4-4823-A5DE-DA562740DAB7}']
    /// Return queue activity and retention statistics.
    function QueueStats: TLdRecorderQueueStats;
  end;
```

<!-- END GENERATED API -->

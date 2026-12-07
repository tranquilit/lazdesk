# Pipelines and branch sinks

`lazdesk.pipeline`

`TLdPipeline.Create(Source)` requires nonnil source. `AddProcessor(P)` appends global processors; `AddSink(S)` appends raw frame destinations. `SetEncoder(E)` supplies shared encoder; `AddEncodedSink(S)` appends destinations for its output. Nil required processor/sinks raise `ELazDesk`; setting encoder nil is allowed but encoded sinks then make `Step` invalid.

`Step` calls capture, validates, runs processors, delivers to frame sinks in order, encodes once and delivers to encoded sinks. It returns first non-ok sink status, not atomic rollback of prior sinks; a slow sink blocks owner thread. Stats: Captured, Delivered, Encoded, Dropped (again/full), Failed (other errors). Source/processor failure stops that step. `ILdFrameSink.Consume` and `ILdEncodedSink.ConsumeEncoded` return operation-specific status; implement them to add destinations.

| Adapter | Contract |
|---|---|
| `TLdProcessSink.Create(Processor,Dest)` | Frame -> processor -> frame sink |
| `TLdEncodeSink.Create(Encoder,Dest)` | Frame -> encoder -> encoded sink |
| `TLdDecodeSink.Create(Decoder,Dest)` | Encoded -> decoder -> frame sink |
| `TLdLatestFrame.Create/Consume/Snapshot` | Thread-safe latest immutable frame; `Snapshot` False until valid frame; keep interface reference |

```pascal
P := TLdPipeline.Create(Capture);
try
  P.AddProcessor(CreateResize(320,200));
  Latest := TLdLatestFrame.Create;
  Sink := Latest;
  P.AddSink(Sink);
  Require(P.Step, 'pipeline');
  if Latest.Snapshot(F) then SavePpm('preview.ppm', F);
finally
  P.Free;
  Capture.Close;
end;
```

**Ownership:** free pipeline class; interface sinks retained until free. Pipeline does not close capture or finish recordings; caller does. Adapter classes are interfaced, do not manually Free when held as interfaces. Use `TLdPipelineWorker` for a worker-owned pipeline; never attach raw LCL sink on worker thread.



## Shared-capture development update

Sample processors run before sample sinks and legacy frame processors. Sample processors must preserve source/native/share revisions while updating geometry consistently. Sample sinks receive the coherent sample; legacy frame sinks and encoded sinks receive the legacy branch after its processors. `Remove*` and `Clear*` permit owner-thread reconfiguration between steps; `LastSourceStatus` and `LastSinkStatus` distinguish acquisition failure from the first branch failure. They do not identify every failing branch.

## Choosing the right branch and interpreting status

| Operation | Scope / parameters |
|---|---|
| `Create(Source, AllowUnverified=False)` | One caller-owned acquisition; optional unavailable-guard policy. No scheduling thread or FPS setting. |
| `AddSampleProcessor(P)` | Transform sample including layout and revisions, in order, before sample sinks. Use `CreateSelectionProcessor` for geometry. |
| `AddSampleSink(S)` | Consume coherent sample; feed is one such sink. |
| `AddProcessor(P)` | Transform raw legacy frame branch only, after sample sinks. Does not automatically rewrite layout. |
| `AddSink(S)` | Deliver resulting raw frame; sequential calls, so slow sink delays Step. |
| `SetEncoder(E)` / `AddEncodedSink(S)` | Encode legacy branch once for all encoded sinks; encoder nil removes encoder, but existing encoded sinks then make Step invalid. |
| `RemoveSink/Processor/EncodedSink/SampleSink/SampleProcessor` | Remove first matching interface reference; True if found. Between Step calls on owner thread. |
| `ClearSinks` / `ClearProcessors` | Remove all corresponding branches; do not close sinks or native capture. |

`LastSourceStatus` reports acquisition result and `LastSinkStatus` reports first branch failure; inspect both before deciding whether to stop acquisition or remove a failed preview/record branch. Not every branch has an individual diagnostic. `Step=lsAgain` may mean no new source sample or a temporarily busy branch; `lsFull` is bounded backpressure. `Require` raises on either, so use a status case in a continuously serviced GUI timer. The pipeline does not roll back prior successful deliveries when a later sink fails.

For independent preview/remote sharing attach the feed as a sample sink before any legacy frame-only transforms. See [feed](capture.feed.md) and [integration](../guides/integration.md).

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.pipeline.pas) · interface ends before line 166.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core,
  lazdesk.capture,
  lazdesk.processing,
  lazdesk.codec;

type
  /// Consumer of capture samples carrying pixels and metadata.
  ILdSampleSink = interface
    ['{910F36B5-59A7-4F86-9CC9-BC9438C22703}']
    /// Deliver one authorized capture sample to the sink.
    function ConsumeSample(const Sample: TLdCaptureSample): TLdStatus;
  end;

  /// Processor that transforms sample pixels and associated metadata.
  ILdSampleProcessor = interface
    ['{910F36B5-59A7-4F86-9CC9-BC9438C22704}']
    /// Transform a sample and its geometry/damage into the output sample.
    function ProcessSample(const Source: TLdCaptureSample; out Dest: TLdCaptureSample): TLdStatus;
  end;

  /// Consumer of complete portable frame values.
  ILdFrameSink = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A1A}']
    /// Deliver an immutable frame to the consumer.
    function Consume(const Frame: TLdFrame): TLdStatus;
  end;

  /// Optional invalidation of locally retained pixels, owner thread unless the
  // sink documents otherwise. Clear is used on revocation and epoch changes.
  ILdFrameClearSink = interface
    ['{EFAD7E24-72BC-46E8-AFB7-E9ACDFB9A244}']
    /// Discard retained or displayed frame state.
    procedure ClearFrame;
  end;

  /// Consumer of encoded frame values.
  ILdEncodedSink = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A1B}']
    /// Deliver an encoded frame to the consumer.
    function ConsumeEncoded(const Encoded: TLdEncoded):
      TLdStatus;
  end;

  /// Counters for acquisitions, delivered frames and pipeline failures.
  TLdPipelineStats = record
    Captured, Delivered, Encoded, Dropped, Failed: QWord;
  end;

  /// Caller-owned synchronous scheduler. No threads or network dependencies.
  // Compose branches with AddSink; shared encoded output via AddEncodedSink.
  // Sinks are called sequentially; a slow sink must queue itself if desired.
  TLdPipeline = class
  // Private implementation members omitted.
  public
    /// Create an owner-thread pipeline over a capture source.
    constructor Create(const Source: ILdCapture; AllowUnverified: Boolean = False);
    /// Append a frame processor to the processing chain.
    procedure AddProcessor(const P: ILdProcessor);
    /// Append a complete-frame consumer.
    procedure AddSink(const S: ILdFrameSink);
    /// Remove the specified complete-frame consumer.
    function RemoveSink(const S: ILdFrameSink): Boolean;
    /// Remove the specified frame processor.
    function RemoveProcessor(const P: ILdProcessor): Boolean;
    /// Remove the specified encoded-frame consumer.
    function RemoveEncodedSink(const S: ILdEncodedSink): Boolean;
    /// Remove the configured frame, sample and encoded sinks.
    procedure ClearSinks;
    /// Remove the configured frame and sample processors.
    procedure ClearProcessors;
    /// Sample processors transform image+layout together. Sample sinks receive
    // their output BEFORE legacy frame-only processors.
    procedure AddSampleProcessor(const P: ILdSampleProcessor);
    /// Remove a sample-aware processor from the processing chain.
    function RemoveSampleProcessor(const P: ILdSampleProcessor): Boolean;
    /// Append a consumer of complete capture samples.
    procedure AddSampleSink(const S: ILdSampleSink);
    /// Remove a sample-aware consumer.
    function RemoveSampleSink(const S: ILdSampleSink): Boolean;
    /// Set the encoder used by the encoded branch of the pipeline.
    procedure SetEncoder(const E: ILdEncoder);
    /// Append an encoded-frame consumer.
    procedure AddEncodedSink(const S: ILdEncodedSink);
    /// Acquire and process at most one sample, returning the pipeline operation status.
    function Step: TLdStatus;
    /// Status of the most recent source acquisition.
    property LastSourceStatus: TLdStatus read FLastSourceStatus;
    /// Status observed while delivering to the pipeline sinks.
    property LastSinkStatus: TLdStatus read FLastSinkStatus;
    /// Return a snapshot of pipeline statistics.
    property Stats: TLdPipelineStats read FStats;
  end;

  /// Adapter decoding encoded frames before forwarding them to a frame sink.
  TLdDecodeSink = class(TInterfacedObject, ILdEncodedSink)
  // Private implementation members omitted.
  public
    /// Bind a decoder and the destination frame sink.
    constructor Create(const Decoder: ILdDecoder; const Dest: ILdFrameSink);
    /// Deliver an encoded frame to the consumer.
    function ConsumeEncoded(const Encoded: TLdEncoded): TLdStatus;
  end;

  /// Adapter applying a frame processor before forwarding to a frame sink.
  TLdProcessSink = class(TInterfacedObject, ILdFrameSink)
  // Private implementation members omitted.
  public
    /// Bind a frame processor and the destination frame sink.
    constructor Create(const Processor: ILdProcessor; const Dest: ILdFrameSink);
    /// Deliver an immutable frame to the consumer.
    function Consume(const Frame: TLdFrame): TLdStatus;
  end;

  /// Adapter encoding frames before forwarding to an encoded sink.
  TLdEncodeSink = class(TInterfacedObject, ILdFrameSink)
  // Private implementation members omitted.
  public
    /// Bind an encoder and the destination encoded sink.
    constructor Create(const Encoder: ILdEncoder; const Dest: ILdEncodedSink);
    /// Deliver an immutable frame to the consumer.
    function Consume(const Frame: TLdFrame): TLdStatus;
  end;

  /// Thread-safe latest-frame holder for a producer and snapshot reader.
  TLdLatestFrame = class(TInterfacedObject, ILdFrameSink, ILdFrameClearSink)
  // Private implementation members omitted.
  public
    /// Initialize the latest-frame holder and its lock.
    constructor Create;
    /// Release the retained frame and synchronization resources.
    destructor Destroy; override;
    /// Deliver an immutable frame to the consumer.
    function Consume(const Frame: TLdFrame): TLdStatus;
    /// Discard retained or displayed frame state.
    procedure ClearFrame;
    /// Read the currently retained immutable frame, if available.
    function Snapshot(out Frame: TLdFrame): Boolean;
  end;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdPipeline.Create` | 168 | — | ELazDesk: Missing source |
| `TLdPipeline.AddProcessor` | 177 | — | ELazDesk: Missing processor |
| `TLdPipeline.AddSink` | 185 | — | ELazDesk: Missing sink |
| `TLdPipeline.AddSampleProcessor` | 266 | — | ELazDesk: Missing sample processor |
| `TLdPipeline.AddSampleSink` | 289 | — | ELazDesk: Missing sample sink |
| `TLdPipeline.AddEncodedSink` | 302 | — | ELazDesk: Missing encoded sink |
| `TLdDecodeSink.Create` | 401 | — | ELazDesk: Missing decoder/sink |
| `TLdProcessSink.Create` | 419 | — | ELazDesk: Missing processor/sink |
| `TLdEncodeSink.Create` | 437 | — | ELazDesk: Missing encoder/sink |
| `TLdLatestFrame.Consume` | 467 | lsInvalid, lsOk | — |

<!-- END GENERATED API -->

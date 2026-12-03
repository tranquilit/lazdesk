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

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.pipeline.pas) · interface ends before line 88.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core,
  lazdesk.capture,
  lazdesk.processing,
  lazdesk.codec;

type
  ILdFrameSink = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A1A}']
    function Consume(const Frame: TLdFrame): TLdStatus;
  end;

  ILdEncodedSink = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A1B}']
    function ConsumeEncoded(const Encoded: TLdEncoded):
      TLdStatus;
  end;

  TLdPipelineStats = record
    Captured, Delivered, Encoded, Dropped, Failed: QWord;
  end;
  // Caller-owned synchronous scheduler. No threads or network dependencies.
  // Compose branches with AddSink; shared encoded output via AddEncodedSink.
  // Sinks are called sequentially; a slow sink must queue itself if desired.
  TLdPipeline = class
  // Private implementation members omitted.
  public
    constructor Create(const Source: ILdCapture);
    procedure AddProcessor(const P: ILdProcessor);
    procedure AddSink(const S: ILdFrameSink);
    procedure SetEncoder(const E: ILdEncoder);
    procedure AddEncodedSink(const S: ILdEncodedSink);
    function Step: TLdStatus;
    property Stats: TLdPipelineStats read FStats;
  end;

  TLdDecodeSink = class(TInterfacedObject, ILdEncodedSink)
  // Private implementation members omitted.
  public
    constructor Create(const Decoder: ILdDecoder; const Dest: ILdFrameSink);
    function ConsumeEncoded(const Encoded: TLdEncoded): TLdStatus;
  end;

  TLdProcessSink = class(TInterfacedObject, ILdFrameSink)
  // Private implementation members omitted.
  public
    constructor Create(const Processor: ILdProcessor; const Dest: ILdFrameSink);
    function Consume(const Frame: TLdFrame): TLdStatus;
  end;

  TLdEncodeSink = class(TInterfacedObject, ILdFrameSink)
  // Private implementation members omitted.
  public
    constructor Create(const Encoder: ILdEncoder; const Dest: ILdEncodedSink);
    function Consume(const Frame: TLdFrame): TLdStatus;
  end;

  TLdLatestFrame = class(TInterfacedObject, ILdFrameSink)
  // Private implementation members omitted.
  public
    constructor Create;
    destructor Destroy; override;
    function Consume(const Frame: TLdFrame): TLdStatus;
    function Snapshot(out Frame: TLdFrame): Boolean;
  end;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdPipeline.Create` | 90 | — | ELazDesk: Missing source |
| `TLdPipeline.AddProcessor` | 98 | — | ELazDesk: Missing processor |
| `TLdPipeline.AddSink` | 106 | — | ELazDesk: Missing sink |
| `TLdPipeline.AddEncodedSink` | 119 | — | ELazDesk: Missing encoded sink |
| `TLdDecodeSink.Create` | 181 | — | ELazDesk: Missing decoder/sink |
| `TLdProcessSink.Create` | 199 | — | ELazDesk: Missing processor/sink |
| `TLdEncodeSink.Create` | 217 | — | ELazDesk: Missing encoder/sink |
| `TLdLatestFrame.Consume` | 247 | lsInvalid, lsOk | — |

<!-- END GENERATED API -->

# Pipeline worker

`lazdesk.worker`

`TLdPipelineWorker` owns a pipeline created and destroyed on its worker thread. Supply a non-nil plain function returning a `TLdPipeline` and FPS 1–60; invalid settings raise `ELazDesk`. Starts suspended: call inherited `Start`. Worker accepts `lsOk`, `lsAgain`, `lsFull`; other results and exceptions stop execution and populate `ErrorText`. `Stats` returns a synchronized snapshot.

```pascal
W := TLdPipelineWorker.Create(@MakePipeline, 10);
try
  W.Start;
  // owner loop: inspect W.Stats and W.ErrorText
finally
  W.Terminate;
  W.Free;
end;
```

**Risk:** factory and sinks execute on worker; no direct LCL access. Include `cthreads` first on Unix. Destruction joins the worker, so blocking capture/sink code can delay shutdown. No direct access to the worker-owned pipeline.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.worker.pas) · interface ends before line 34.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  Classes,
  SysUtils,
  lazdesk.core,
  lazdesk.pipeline;

type
  // Factory is invoked ON worker thread. Owns/free pipeline on same thread.
  // Sink implementations must either be worker-safe or enqueue for UI.
  TLdPipelineFactory = function: TLdPipeline;
  TLdPipelineWorker = class(TThread)
  // Private implementation members omitted.
  protected
    procedure Execute; override; public constructor Create(Factory: TLdPipelineFactory;
      FPS: Integer);
    destructor Destroy; override;
    function ErrorText: string;
    function Stats: TLdPipelineStats;
  end;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdPipelineWorker.Create` | 36 | — | ELazDesk: Worker settings |
| `TLdPipelineWorker.Execute` | 55 | — | ELazDesk; ELazDesk: Missing pipeline |

<!-- END GENERATED API -->

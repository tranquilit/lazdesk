# Desktop services worker

`lazdesk.desktop.worker` · LazDeskCore · one session owner thread.

`CreateDesktopWorker(Options, Factory, NeedClipboard, AllowUnverified, RequireGuard=True)` creates one thread-owned context. `Factory` must create new `TLdDesktopServices` on that thread, never transfer already-created native handles. Initialization waits for the factory; missing capture, required guard, input or clipboard, or refused authorization raises `ELazDesk`. `RequireGuard=False` is intended for synthetic or host-owned test sources, not as a native authorization bypass.

| Contract | Behavior |
|---|---|
| `ILdCapture.Next` | Request/poll one immutable snapshot; `lsAgain` while pending or after a geometry change, `lsClosed` after Close |
| `ILdCapturePending.Pending` | True while queued, running or completed but not yet taken |
| `ILdCaptureLayout.DescribeLayout` | Layout of the last returned snapshot; rejects mismatched sequence/geometry or superseded revision |
| `ILdDesktopGuard.CheckAccess` | Synchronous guard call on worker; raw status, including `lsUnsupported` |
| `ILdDesktopRevision.Revision` | Last revision observed by owner through CheckAccess |
| `ILdCursorProvider`, `ILdInputInjector`, `ILdInputRecovery` | Synchronous commands; guard and revision checked before native access; unsupported optional service returns `lsUnsupported` |
| `ILdClipboard`, `ILdClipboardCancel` | Worker commands; preserve backend text-only/busy semantics |
| `ILdDesktopWorkerMetrics.WorkerStats` | Lock-protected copy; actual worker execution durations and errors, pending state; no native RPC |
| `Close` | Joins worker; releases resources on worker; not a cancellation of stuck native APIs |

For Windows GDI/DXGI and X11, prefer [CreateNativeDesktopWorker](platform.native.md). The reference server uses `--async-capture` to select this path.

```pascal
O := DefaultCaptureOptions;
O.Backend := 'auto';
O.AllowInput := True;
O.SeparateCursor := True;
Capture := CreateNativeDesktopWorker(O, True, False);
if not Supports(Capture, ILdInputInjector, Input) then
  raise ELazDesk.Create('No input proxy');
Supports(Capture, ILdDesktopGuard, Guard);
Supports(Capture, ILdClipboard, Clip);
// Build TLdRemoteServer with Capture, Input, Clip, then set the guard.
// Free server and release proxies before Capture.Close.
```

**Warning:** one owner only. Guards, cursor, input and clipboard RPCs can wait behind a running capture. Thread affinity is isolated, not full nonblocking session scheduling; no guaranteed latency or cancellation. Keep guard checks before publishing frames and injecting input. Do not use the proxy for Wayland portal or macOS in this release. Native checks and performance still require OS validation. See [threading](../technical/threading.md).



## Shared-capture development update

`TLdDesktopProxy` exposes `ILdCaptureSample` using the worker's frame/layout/revision result. Commands still synchronize with the worker; diagnostics preserve caught command exceptions.

## Command deadline

Synchronous commands after worker initialization now have a five-second deadline. A timed-out context is marked closing and cannot accept subsequent requests. Pending capture/reply state is invalidated. Inspect `CommandTimeouts` in the worker statistics. This is a logical deadline: the underlying native function cannot be forcibly interrupted, and initialization or joining/destruction can still block. Test native providers under real driver/API failures before relying on bounded shutdown.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.desktop.worker.pas) · interface ends before line 57.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core,
  lazdesk.capture,
  lazdesk.desktop,
  lazdesk.cursor,
  lazdesk.input,
  lazdesk.clipboard,
  lazdesk.metrics;

type
  /// All services are created, called and destroyed on ONE worker thread.
  // The factory must not return previously created thread-affine resources.
  TLdDesktopServices = record
    Capture: ILdCapture;
    Cursor: ILdCursorProvider;
    Input: ILdInputInjector;
    Clipboard: ILdClipboard;
  end;

  /// Factory invoked on the native worker thread to construct its desktop services.
  TLdDesktopServicesFactory = procedure(const Options: TLdCaptureOptions;
    NeedClipboard: Boolean; out Services: TLdDesktopServices);

  /// Worker-side durations include native guard checks; they are not CPU time.
  TLdDesktopWorkerStats = record
    CaptureTime, CommandTime: TLdTiming;
    CaptureFailures, CommandFailures, CommandTimeouts: QWord;
    CapturePending: Boolean;
  end;

  /// Optional interface for retrieving native desktop worker counters.
  ILdDesktopWorkerMetrics = interface
    ['{4D73B1BE-C641-4279-9C3A-1975E63F238B}']
    /// Return a snapshot of the worker's command and timing statistics.
    function WorkerStats: TLdDesktopWorkerStats;
  end;

/// The returned capture also exposes ILdCapturePending, ILdCaptureLayout,
// ILdDesktopGuard/Revision/Diagnostics, ILdCursorProvider, ILdInputInjector/
// Recovery and ILdClipboard/Cancel. Use only from one session owner thread.
// Next is request-driven/nonblocking. Guard, input and clipboard commands
// are synchronous and can wait behind a running native acquisition. No
// cached authorization is used as a substitute for checking on the worker.
// Close joins the worker; it is not a cancellation of a stuck native API.
function CreateDesktopWorker(const Options: TLdCaptureOptions;
  Factory: TLdDesktopServicesFactory; NeedClipboard, AllowUnverified: Boolean;
  RequireGuard: Boolean = True): ILdCapture;
```

<!-- END GENERATED API -->

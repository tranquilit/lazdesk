# Threaded standalone capture

`lazdesk.capture.worker`

`CreateThreadedCapture(Options)` creates the source, calls Next and closes it on one worker thread. Returns `ILdCapture` and supports optional `ILdCapturePending`. Constructor waits for initialization; startup exceptions are reported as `ELazDesk`. `AllowInput=True` is rejected.

```pascal
O := DefaultCaptureOptions;
O.Backend := 'synthetic';
C := CreateThreadedCapture(O);
try
  repeat
    S := C.Next(F); // queues a request or collects the completed result
    if S = lsAgain then Sleep(5);
  until S <> lsAgain;
  Require(S, 'worker capture');
finally
  C.Close;
end;
```

Use a deadline in a host loop. Next is nonblocking on the owner thread; a single request/frame is retained, no unbounded queue. Worker exceptions become `lsFailed`; invalid returned frame becomes `lsInvalid`. Close joins worker and can block until native capture returns.

**Risk:** this wrapper does not forward native guard, cursor, revision, layout or input interfaces. Do not use it to bypass remote desktop verification. Reference server allows it only for `synthetic`; native remote capture remains on its owner thread. On Unix include `cthreads` before thread-dependent units.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.capture.worker.pas) · interface ends before line 20.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.capture;

/// Standalone, request-driven capture. Factory, Next and Close all execute
// on one worker thread. Next on the owner thread is nonblocking: lsAgain
// while a request is pending. At most one frame is retained by the worker.
// No native context, guard, cursor or input interface crosses this boundary.
// Use for local capture/pipelines or synthetic remote tests. A native remote
// server must keep the shared desktop context on its owner thread for now.
function CreateThreadedCapture(const Options: TLdCaptureOptions): ILdCapture;
```

<!-- END GENERATED API -->

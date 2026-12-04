# Timing counters

`lazdesk.metrics` · LazDeskCore.

`TLdTiming` contains sample count, cumulative milliseconds, last sample and maximum. `ObserveTiming(var Timing, ElapsedMs)` adds one nonnegative sample. `MeanMs(Timing)` returns 0 for no samples; otherwise total/count as Double. Initialize with `Default(TLdTiming)`. Owner-thread only, not atomic or a high-resolution benchmark.

```pascal
Stats := Server.Stats;
WriteLn('Encode ms: ', MeanMs(Stats.EncodeTime):0:1);
```

Server metrics cover `Capture.Next` call durations, encode submit-to-take (including queue/poll delay) and accepted current-epoch logical frame commit-to-ACK latency. Client metrics cover decode submit-to-completion and synchronous delivery or successful deferred drain durations; `VideoBytes` counts accepted logical payload bytes, not TCP/TLS overhead. Server `VideoBytes` retains its existing logical message accounting including the 8-byte envelope, per peer. `ActivePeers`, `OutstandingFrames`, and `QueuedMessages` are snapshots, not counters. These measurements do not measure screen-to-screen latency or CPU time. Recording I/O is additional; do not infer CPU utilization from elapsed time.

For worker capture, the session timing above measures `Next` request/poll duration only. Query `ILdDesktopWorkerMetrics.WorkerStats` for actual capture and RPC durations on the worker, including guard checks. `ILdRecorderQueue.QueueStats` reports queue pressure, not total process RSS. Server `--stats` prints both when present.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.metrics.pas) · interface ends before line 16.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
type
  TLdTiming = record
    Count, TotalMs, LastMs, MaxMs: QWord;
  end;

procedure ObserveTiming(var Timing: TLdTiming; ElapsedMs: QWord);
function MeanMs(const Timing: TLdTiming): Double;
```

<!-- END GENERATED API -->

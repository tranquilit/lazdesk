# Timing counters

`lazdesk.metrics` · LazDeskCore.

`TLdTiming` contains sample count, cumulative milliseconds, last sample and maximum. `ObserveTiming(var Timing, ElapsedMs)` adds one nonnegative sample. `MeanMs(Timing)` returns 0 for no samples; otherwise total/count as Double. Initialize with `Default(TLdTiming)`. Owner-thread only, not atomic or a high-resolution benchmark.

```pascal
Stats := Server.Stats;
WriteLn('Encode ms: ', MeanMs(Stats.EncodeTime):0:1);
```

Server metrics cover `Capture.Next` call durations, encode submit-to-take (including queue/poll delay) and accepted current-epoch logical frame commit-to-ACK latency. Client metrics cover decode submit-to-completion and synchronous delivery or successful deferred drain durations; `VideoBytes` counts accepted logical payload bytes, not TCP/TLS overhead. Server `VideoBytes` retains its existing logical message accounting including the 8-byte envelope, per peer. `ActivePeers`, `OutstandingFrames`, and `QueuedMessages` are snapshots, not counters. These measurements do not measure screen-to-screen latency or CPU time. Recording I/O is additional; do not infer CPU utilization from elapsed time.

For worker capture, the session timing above measures `Next` request/poll duration only. Query `ILdDesktopWorkerMetrics.WorkerStats` for actual capture and RPC durations on the worker, including guard checks. `ILdRecorderQueue.QueueStats` reports queue pressure, not total process RSS. Server `--stats` prints both when present.

## Latency distribution

`TLdTiming.Buckets` is a fixed 18-counter logarithmic histogram: 0 ms, 1 ms, 2–3 ms, 4–7 ms, and so on, with a final bucket for durations >= 65,536 ms. `PercentileUpperMs(Timing, Percentile)` accepts integer percentiles 1–100, finds the nearest-rank bucket and returns its upper bound capped at the observed maximum. It returns zero for no samples and raises `ELazDesk` for invalid percentiles. Use `Count` to distinguish no observations from sub-millisecond samples. These are conservative approximate elapsed-time quantiles, not exact latency or CPU measurements.

```pascal
Stats := Server.Stats;
WriteLn('Encode P95 upper ms: ', PercentileUpperMs(Stats.EncodeTime,95));
```

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.metrics.pas) · interface ends before line 27.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
const
  /// 0 ms; 1 ms; 2..3; 4..7; ...; last bucket >= 65536 ms.
  LDTimingBucketCount = 18;

type
  /// Allocation-free elapsed-time accumulator with logarithmic millisecond buckets.
  TLdTiming = record
    Count, TotalMs, LastMs, MaxMs: QWord;
    Buckets: array[0..LDTimingBucketCount - 1] of QWord;
  end;

/// Add one elapsed-time observation and update its aggregate and histogram.
procedure ObserveTiming(var Timing: TLdTiming; ElapsedMs: QWord);
/// Return the arithmetic mean in milliseconds, or zero when no samples exist.
function MeanMs(const Timing: TLdTiming): Double;
/// Nearest-rank approximate percentile (1..100). Returns the upper bound of
// its bucket, capped by the observed maximum. No samples returns zero.
// This is an upper bound, not an exact quantile or a CPU-time measurement.
function PercentileUpperMs(const Timing: TLdTiming; Percentile: Integer): QWord;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `PercentileUpperMs` | 60 | — | ELazDesk: Percentile must be 1..100 |

<!-- END GENERATED API -->

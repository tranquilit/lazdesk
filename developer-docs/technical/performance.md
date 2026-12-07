# Performance model and benchmarks

Measure before tuning. This revision reduces unnecessary acquisition and temporary image copies. It does not establish a measured CPU/RAM improvement on native desktops.

| Mechanism | What changes | Boundary |
|---|---|---|
| Demand scheduling | No video acquisition without demand after initial sample | Guard and session polling continue |
| Fused transform | Crop + resize + conversion in one destination allocation | CPU buffers, nearest-neighbour only |
| Derived cache | One reusable transformed sample | Bounded, invalidated on revision/revocation |
| DXGI cached read | Reuse immutable RGB buffer when backend reports unchanged | Rebuild ABI3 bridge with optional damage export; exact-predecessor hints only |
| Delta serialization | Write final payload directly | Same protocol v9 |
| Queue budget | Aggregate admitted mailbox payload limit | Not total process memory |
| Buffered I/O | Optional independent per-connection worker | Experimental; native ownership validation pending |

Run `python tools/build.py benchmarks` with FPC installed. `benchmarks/bench_resources.lpr` emits a CSV baseline for idle/demand acquisition and full-HD/4K transforms. The Linux integration workflow also measures process resource usage with `/usr/bin/time`. These are portable/synthetic measurements, not real DXGI/X11/Wayland/GPU benchmarks. `bench_multipeer.lpr` measures 1, 2 and 8 in-memory viewers and eight viewers with the last viewer polled only every 200 ms. Each measured run lasts approximately three seconds after all viewers receive a frame. Session/frame/byte counters include warm-up, as identified in the CSV headers; Step timing excludes it. The slow-poll scenario simulates delayed servicing, not a real constrained socket.

Capture reference runs on the same machine, compiler, backend and resolution; compare idle/active CPU, RSS/peak, time per operation, acquisition count and copied bytes. Add static/text/scroll/video, 1/2/8 peers including a slow peer, recording, and lock/revoke tests. Measure native calls/handles and latency distributions (P50/P95/P99) separately. Keep the results with the commit and build settings. Do not compare debug/range-check builds to optimized release builds.

The facade exposes successful acquisition counts; the feed exposes transform/cache counters and guard calls; queue budget exposes current and peak admitted bytes. These do not replace process-level profiling. Full damage metadata, surface mapping/GPU paths, resource-wide budgets, JPEG reuse, temporal H.264, persistent recording indexes and comprehensive native benchmarks remain follow-up work. See [roadmap](roadmap.md).

## 0.6 development changes

DXGI ABI 3 has an optional `kvm_dxgi_last_damage` extension. New bridges expose output-coordinate rectangles or unchanged/unknown. Exact predecessor, unchanged geometry and authorization revision are required; skipped generations or invalid hints fall back to pixel comparison. No performance numbers are claimed until benchmarks run. Portable CPU surface views can avoid cropping copies for consumers accepting stride; packed media APIs remain supported. JPEG Pascal uses per-encoder workspaces; TurboJPEG region composition can decode into a private canonical BGR surface, invalidating a pooled base on failure. Managed previews use damage metadata and opt-in clear sinks.

## 0.6.1-dev: retained resource accounting and redundant encoding

A shared `ILdQueueBudget` may now account for the capture feed's retained source/derived sample and the async recorder's pending jobs. Opt-in full-frame reuse skips the recording encoder when a compatible complete network image exists. Both changes have focused portable regression sources, not measured gains. Use `ILdCaptureFeedMetrics.Stats` and the queue budget `Stats` to inspect pressure; keep in mind that transient native/codec allocations and independent consumer references are excluded. Compare recording with and without reuse under identical full-frame workloads and measure CPU, recording size and quality. Test budget exhaustion, cache eviction and repeated Start/Stop, as well as native per-monitor captures, before selecting production defaults.

## 0.6.2-dev: display sets, tile budgets and latency

Capture selected physical Windows monitors independently with [display sets](../reference/capture.displays.md). This avoids acquiring unused displays, but composition still uses CPU buffers; compare individual capture to full desktop plus crop on the same hardware. The cache's optional shared budget includes raw comparison pixels and encoded tile payloads, with full-frame fallback when eviction invalidates peer reference chains. WebSocket receive mailboxes can now share this budget. Use `--resource-budget-mib` and `--stats` in the console server. The fixed-size timing histogram exposes P50/P95/P99 bucket upper bounds without storing every sample. These values are approximate millisecond elapsed times; they are not high-resolution CPU times, nor a measurement of screen-to-screen latency.

The new CSV columns contain timing sample count, percentile upper bounds and maximum. Measure process RSS/CPU separately using the workflow's `/usr/bin/time -v` outputs. No thresholds or performance gains have been measured in this delivery.

## 0.6.3 display routing and damage

The optional approved-catalogue planner avoids opening unneeded physical sources. An entire desktop or region needs the full catalogue. Multiple selected displays still produce one complete CPU composition, with one direct transform into each destination region rather than a temporary scaled frame per display. This reduces intermediate allocations, not necessarily native acquisition time. Damage is projected against the last published group; missing predecessor hints conservatively mark the child area. The feed can reuse unchanged buffers and managed previews skip successive unchanged generations. Measure these paths with the portable regressions and native desktop acceptance tests before assigning a numerical gain. A temporary display-open failure can delay network progress; route transitions are synchronous and not bounded by the SDK.

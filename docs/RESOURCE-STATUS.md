# LazDesk 0.6.2-dev — resource and display-set ledger

Base: `lazdesk-0.6.1-dev.zip`. Source-only development snapshot. The root MIT license and integrated original sources are retained. Protocol 9 (`lazdesk-9`) and LDREC002 remain unchanged. Recompile all dependent packages because timing and statistics records and some interfaces have grown.

## Delivered

| Area | Changes | Boundaries |
|---|---|---|
| Display sources | Portable `ILdDisplayCaptureFactory`, `ILdDisplayCaptureSet`, `CreateDisplayCaptureSet`; native Windows `CreateNativeDisplayCaptureSet` and read-only `display_set` example | Explicit IDs and owner-thread synchronous acquisition. Does not automatically select displays based on individual consumer demand. No GPU or new backend implementations. |
| Composition | Single-display pixel reuse, multi-display signed logical grid, RGB24 composition, black gaps, identity/revision/guard checks | Mixed DPI resampling, sequential acquisition, overlap rejected, bounded dimensions; no cross-display damage propagation yet. |
| Resource accounting | Tile cache charges retained raw base and encoded patches; eviction forces complete frames; idle/epoch cache clearing. WebSocket receive queues accept a shared budget. CLI `--resource-budget-mib` and telemetry. | Logical retained-payload accounting, not global process memory. Transient encoding, GPU/native buffers, independent references and mORMot socket send queues not covered. Same shared pixels can be charged more than once. |
| Latency | Fixed 18-counter logarithmic histogram in `TLdTiming`, percentile upper bounds, server P95/P99 and two CSV benchmarks | Millisecond elapsed time, not exact quantiles, CPU time or screen-to-screen latency. No measurements or thresholds established here. |
| Documentation | English display-set contract, updated SDK/CLI/resource references, example project and site | Offline HTML export is not a genuine Material build. |

## Safety and integration

- Use actual enumerated nonzero display IDs; no fallback to all displays. Only read-only Windows native contexts are supported by the new factory. Custom sources must return exactly the requested physical display, with a matching full-frame layout. Missing guards are accepted only with the explicit trusted-host option; guard denial is terminal. A failed open generally preserves the previous set; loss of authorization still revokes it. Opening candidates may briefly coexist with old captures, subject to OS/backend resources. New child frame identity is checked on the first acquisition, not by opening alone.
- Multi-display composition acquires every active child; one unavailable child prevents publication of a partial composite. Retained source revisions and identity are checked again before publication. This is not a simultaneous hardware snapshot. Change selection while local-only or stop/pause remote sharing when switching active source sets. Validate a fresh selection before resuming; never implicitly share an alternate display.
- Use one shared budget for participating components. With a small budget, frame-cache eviction can increase full-frame traffic and cause recording or receive queues to fail closed. No per-component fairness guarantee. Keep reservations conservative; independent downstream aliases can outlive a cache. Observe the actual process footprint separately.
- Tile cache resets on epoch transitions, changes of encoded mode/quality and last-peer removal. The worker clears its cache only when it is idle or its outstanding result has been taken; it cannot cancel blocking native encoding. Protocol-level cancellation remains limited to unsent fragments.

## Regression and benchmark sources

- `test_display_sets.lpr`: synthetic physical IDs, reused capture sources, failed open rollback, signed composition and gaps, mixed density, immutable old samples, no partial output, identity/guard revocation, SDK ownership.
- `test_resource_limits.lpr`: histogram bounds, cache pressure/full fallback, absent baseline budget, idle/deferred worker reset and released reservations.
- `test_ws.lpr`: shared receive budget on actual WebSocket sessions, positive peak and released reservations after close.
- `bench_resources.lpr`: idle/preview, fused transforms, elapsed-time buckets; `bench_multipeer.lpr`: 1/2/8 memory peers and one delayed-poll peer; CSV includes warm-up counters as labelled. No real network latency model.

## Open engineering and acceptance work

- GPU-backed surfaces, automated per-consumer display graph, native multi-display paths beyond Windows, fully integrated leases and rebased group damage.
- Stateful H264 GOP/reference model and codec renegotiation. Preserve independent-frame current behavior until protocol changes and native tests are available.
- Native event-driven authorization monitor, safe deduplication and bounded native shutdown. Current security checks were deliberately not weakened.
- Global resource accounting including native allocations and codecs, fair admission between components, native transport congestion and cancellation validation.
- Complete server/client/GUI SDK migration and split remaining large native/recording units and historical regression suites.
- Independent SDK recorder encoded reuse where compatible; further recording/transport performance work.
- Execute full FPC/Lazarus and native CI, native performance benchmarks and regression thresholds; no measured CPU/RAM improvements in this delivery.

`docs/validation-resource-run.txt` records checks actually executed. Prior status ledgers remain historical. This snapshot should not be represented as compiled, production-ready or a finished roadmap.

# LazDesk 0.5.0-dev — implementation and validation status

## Scope and compatibility

This snapshot is a substantial but incomplete implementation of the resource and architecture review of `lazdesk-0.4.1-windows-console-guard.zip`. It is not a validated release. The project is named **LazDesk**, the replacement for the original project. The integrated platform adapters and native bridges retain their original MIT copyright and permission notice in the root LICENSE. There is no vendor tree. External mORMot2 and codec dependencies are not relicensed.

The Pascal unit names, protocol v8, historical network route, LDREC002 format and certificate arguments remain unchanged. The packages and physical source paths change. The reference applications are renamed LazDeskServer, LazDeskClient and LazDeskRelay. The default SDK profiles are design choices, not measured recommendations. `Step`/`Poll` remain application-owner-thread operations; no mandatory session worker is introduced.

## Implementation matrix

| Review item | Implementation | Remaining work / acceptance |
|---|---|---|
| Capture on demand | `lazdesk.scheduler`, `TLdSharing.Step`, `TLdRemoteServer.NeedsCapture`; preview demand leases and one-shot requests | Verify inactive/hidden/paused and backpressure scenarios at runtime, native acquisition costs |
| Independent cadences | Separate capture ceiling, preview and stream rates; independent recording reader | Native/backend cadence changes and dynamic complete settings transactions |
| Native change detection | Optional DXGI cached read ABI3; immutable buffer reuse on unchanged pixels; pointer-identity fast paths | Native dirty/move regions propagated to samples, multi-generation damage, unchanged vs unavailable status throughout engine; rebuild and test bridge |
| Reduce surface copies | Fused crop/resize/conversion; metadata-only retained readers; one-entry derived cache | General surface lifetime/mapping/stride contract, pooled/native/GPU buffers, multi-surface selection |
| JPEG and video | Existing asynchronous and cache paths retained; no-op identical stream configuration | JPEG fallback object/buffer reuse, transactional direct region decode, improved delta choice, refresh/ACK policy, inter-frame H.264 |
| Serialization | Direct final delta allocation/write/read without encoded-region temporary messages | Further protocol/fragment/socket copies and buffer ownership |
| Isolate connections | Optional `BufferConnection` exclusive I/O worker with bounded queues; memory transport regression source | Validate with mORMot and native transports; retain opt-in only; in-flight messages and shutdown remain bounded by adapter behavior |
| Resource budgets | `ILdQueueBudget` for aggregate mailbox payloads; optional OpenDirect budget | Total surface/codec/recording/native/in-flight resource accounting and operational profile limits |
| Guard and native workers | Existing Windows local-console RPC avoidance retained; five-second post-initialization command deadline and fail-closed timed-out context | Shared access monitor, native validation timestamps and redundant-check reduction; startup/join can still wait for blocked native APIs |
| Preview | Managed preview sinks, independent FPS/selection/resolution, disable/re-enable demand | Native dirty-region presentation and cursor shape caching; GUI/native verification |
| Recording | Independent selected capture demand and epoch tracking through SDK | Encoded-block reuse, persistent authenticated index, asynchronous index generation |
| SDK server | Extended `TLdSharing` with options, managed previews, connections, recording, optional input/cursor/clipboard adapters | Full state machine, atomic configuration, unified capability discovery, automatic native service configuration |
| SDK client | `TLdViewer`, options, polling/presentation, input, clipboard, recorder | Full application migration and higher-level clipboard synchronizer integration |
| Connection ownership | `ILdConnection`, `OwnTransport`, `OwnOpenDirect`, peer ownership in Sharing | Nonblocking invitation/accept/handshake/commit connector; multiple pending invitations |
| Errors | `TLdErrorInfo`, component-scoped managed preview/recording handling, server failure keeps authorized preview | Comprehensive per-branch errors/events, reliable recovery state, renderer clearing contracts |
| Native dependency resolution | Dynamic Xext/XTest/XCB; original capture/input capabilities retained where available | Windows/Linux/macOS and cross-compilation tests; Xlib still required for X11 |
| Project organization | No vendor; original MIT LICENSE; grouped source tree; Core/Engine/SDK packages, updated paths | Split monolithic session/native/recording units and test suites; organize examples by audience |
| Applications | Client facade ownership, server connection ownership, synthetic share and remote snapshot facade migration | GUI/CLI advanced paths still use low-level composition, application LPR split, full SDK examples |
| Documentation | English SDK, migration, performance, exact API snapshots, roadmap, offline site | Further task-oriented recipes and actual MkDocs Material build |
| Regression tests | `tests/test_sdk.lpr` covering transforms, demand, derived cache, queues, memory integration | Execute with FPC; full native, certificate and slow-peer tests |
| CI/benchmarks | New pinned Linux SDK integration workflow and portable resource benchmark | Run CI; Windows/macOS matrix, native runners, real measurements and historical regression thresholds |
| Protocol evolution | Intentionally deferred: retain v8 and LDREC002 | Immediate committed fragment cancellation, codec renegotiation, H.264 references, per-profile streams |

## Validation performed

See `validation-refactor-run.txt` for exact command output. The static source/package checker passes: 53 LazDesk units, 139 Pascal sources/programs, 755 checked references, 10 packages and 21 paired example projects. Python regression suite: 15 passed. C logind harness: 23 assertions passed. The native C guard test uses simulated session data, not a real interactive lock/unlock test. Documentation: 53 source snapshots, 76 HTML pages, 7,241 links/anchors checked.

FPC, lazbuild and MkDocs Material are unavailable. The Pascal test/benchmark/tunnel/app commands were attempted and could not start because their executables were missing. The native DXGI extension and optional X11 bindings were not compiled or executed. The benchmark has no measured results. Static checks do not prove Pascal correctness, thread safety, security or performance. CI is supplied, not executed here.

## First acceptance run

Use FPC 3.2.2+, Lazarus, and the pinned external mORMot2 revision `883701d6ac32a7d4394298538bcc5638abc50e49` (the revision of the supplied source archive). Rebuild all packages with clean outputs. Run:

```sh
python tools/check_sources.py --mormot /path/to/mORMot2-master
python -m unittest discover -s tests -p 'test_*.py' -v
python tools/build.py test
python tools/build.py session
python tools/build.py jpeg
python tools/build.py jpeg-fallback
python tools/build.py tunnel --mormot /path/to/mORMot2-master
python tools/build.py ws --mormot /path/to/mORMot2-master
python tools/build.py apps --mormot /path/to/mORMot2-master
python tools/build.py examples-ide --mormot /path/to/mORMot2-master
python tools/build.py examples-smoke --mormot /path/to/mORMot2-master
python tools/build.py benchmarks
```

Then use real Windows GDI/DXGI and X11 desktops to verify local preview, authenticated relay peers, locking/session changes, denied access, reconnect, shutdown, cross-compilation, multiple monitors and slow peers. Do not deploy the experimental I/O worker or new native ABI based solely on static verification. Record the optimized build's baseline (CPU, RSS, p95/p99 latency, native acquisition count and queue peaks). For full completion of the original review, implement and validate the remaining items in the matrix above.

# LazDesk 0.6.3-dev — delivery ledger

Base: 0.6.2-dev. Protocol v9, WebSocket subprotocol, LDREC002 and original MIT license unchanged. Source development snapshot, not compiled or benchmarked in the delivery environment.

## Delivered in source

- `TransformFrameInto`: one private destination, checked rectangular writes, conversion and nearest-neighbor scaling, overlapping-source safety. Used for direct multi-display composition.
- Multi-display damage: validate each child against the last successfully published group, project regions through nearest-neighbor geometry, mark a full child for stale/unknown damage; reset base on layout/revision change. Failed partial acquisitions do not advance the group reference. Multiple displays still allocate a complete CPU composition.
- `ILdDisplayDemand`, `ILdDisplayDemandPlanner`, `TLdSharing.EnableAutomaticDisplays`, `RequestDisplay`: opt-in read-only routing with fixed initial approved physical IDs. Union of active preview/recording, applied share and one-shot requests. Whole desktop/region pins all approved sources. Unused sources are closed; idle keeps a native context but no scheduled pixel acquisition. No automatic expansion of the catalogue or implicit input permission.
- `ILdDesktopRevocation`, feed propagation and Windows `ForwardWindowsSessionChange`: thread-safe monotonic host signal, first reason preserved, no reset, native guard checks retained. No WTS registration inside SDK; host forwards its already-received notifications. Revocation is observed at guard boundaries, cannot interrupt native calls or recall bytes accepted by transport.
- Feed buffer reuse for proven unchanged samples, `UnchangedReuses` metric; managed preview distinguishes observed/presented sequence and rebases patches after skipped unchanged samples.
- Portable regressions in `test_display_sets`, duplicate interface GUID validation, native read-only `routed_preview` LPI/LPR, migration and SDK/reference documentation.

## Constraints and decisions

Routing remains synchronous, read-only and Windows native GDI/DXGI/auto (or custom factory). The catalogue is set once from the source's initial approved IDs. Physical source changes may temporarily coexist and exhaust native duplication capacity. When routing returns a temporary `lsAgain`/`lsFull`, the current step is deferred, including server progress; persistent failure may time out peers. An unavailable requested ID requires recovery or a new authorized context. A one-shot request is cleared after successful acquisition; apply the preview selection before the next step. Do not mutate the underlying physical set manually while routing. A full-layout request can reopen all approved IDs. Guard, routing and UI calls still use the owner thread; only the revocation signal is safe for callbacks on other threads.

A managed renderer must not be externally mutated without resetting/recreating its reader; otherwise unchanged-sample suppression may leave a cleared renderer unchanged. Budgets remain partial and no measured savings are claimed.

## Remaining engineering and acceptance work

- Per-display independent cadences and noncomposited routing, GPU-backed surfaces, broader native backend support, full lease integration and native damage coverage.
- Temporal H264/GOP, negotiated reference recovery, codec changes and refresh scheduling.
- Native event registration/monitoring, safe deduplication of guard checks and bounded native operations/teardown. Host latch is not a complete native monitor.
- Global native/codec allocation accounting, network congestion tests and bounded transport shutdown, deeper recording reuse with valid reference chains.
- Full application migration, remaining large-unit/test-suite splits, native CI and measured CPU/RSS/GPU/network benchmark baselines. All new Pascal code and examples require FPC/Lazarus compilation and real platform validation.

See `validation-routing-run.txt` for checks actually performed. Static analysis is not a substitute for compilation or acceptance testing.

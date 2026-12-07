# LazDesk 0.6.1-dev — implementation ledger

Base: `lazdesk-0.6.0-dev.zip`. Source-only development snapshot. The project is LazDesk, with the original integrated native sources and unmodified root MIT license. Protocol 9 (`lazdesk-9`) and LDREC002 are unchanged. Recompile dependent packages: the session split preserves source-level names, not old compiled units or binary ABI.

## Progress and remaining work

| Area | Work delivered in this iteration | Still required |
|---|---|---|
| SDK live configuration | `TLdLiveSharingOptions`, `LiveOptions`, `ConfigureLive`, explicit-source configured constructor, prepare/commit selection, validation before applying settings, cadence-only changes without an epoch | Codec/source/worker/trust changes are not live; custom component exceptions are not generally rollbackable; complete app migration |
| Capability probes | Open/check/close capture, optional first authorized sample, actual small synthetic codec encode/decode | Platform-specific capability diagnostics, native validation, no guarantee of future availability |
| Native capture | Open independent read-only Windows display by enumerated identity; verify selected identity after open | Automatic multisurface scheduler, composition, GPU surfaces, other OS contexts, full lease integration |
| Desktop guard | Forward last native-check details through feed and selection without another query | Event-driven native monitor and safe deduplication; native check frequency unchanged; bounded native shutdown still unresolved |
| Resource accounting | Optional shared budget for retained source/derived feed buffers and queued/in-flight recording jobs; existing transport and surface accounting retained | Not an allocator-wide cap: native/GPU/codec/cache/renderer/downstream references and transient allocations not all counted |
| Recording | Opt-in compatible independent network full-frame reuse, fallback encode, independent LDREC timeline; CLI option and async queue budget | No peer-specific deltas or H264 reuse, no reuse in independent SDK recorder, further compatible-block reuse and performance validation |
| Session organization | Split into common types, server+peer and client; compatibility facade with canonical aliases; SDK imports specific roles | Server+peer still share unit-private state; recording/native decomposition, remaining large suites and examples organization |
| Applications | `shared_preview` uses configured SDK transaction; console server has explicit JPEG recording reuse option | Complete official server/client/GUI SDK migration and native runtime validation |
| H264 | Independent frame contract unchanged | Temporal GOP, reference/recovery model, renegotiation |
| Transport | Protocol 9 and async OpenDirect retained without changes | Native congestion/stress, cancellation and bounded shutdown validation |
| CI/benchmarks | New focused Pascal regression programs wired into `test` and `sdk` targets | Full execution of portable and native matrices, expanded benchmarks and measured thresholds |

## Semantics to verify

- `ConfigureLive` is an owner-thread operation. Read `LiveOptions`, change only the requested fields, then apply. Normal invalid/retry results before commit do not apply the proposed settings. Preparation checks actual geometry; a commit token is single-use and bound to the known revisions. Do not retain it across owner-loop ticks or mutate/free components from callbacks. A stale commit or unexpected exception during application stops sharing instead of publishing inconsistent state. This is not a general rollback/authorization lease for third-party components.
- Active probing opens a real native source. It may prompt for OS consent, block, or conflict with an exclusive source. `ProbeCapture(..., True)` attempts one sample, so `lsAgain` is not proof of missing support. Registration and actual runtime availability are different. A missing native guard is explicit in the probe, not proof of an authorized physical desktop.
- Per-display Windows capture is read-only and manual. Obtain the current nonzero display ID via `CreateNativeDisplays`. No fallback to the entire desktop on missing identity. DXGI runtime limits may restrict concurrent duplication contexts.
- Feed accounting charges retained cache bytes, not the lifetime of copies retained by callers. Under pressure it evicts the derived entry before dropping a source sample; a dropped sample cannot expose an older cached image. A derived result may still be returned without caching. The async recording budget charges job data until completion/cancellation; overflow fails the recording rather than silently dropping events. Use `ILdQueueBudget.Stats` to inspect aggregate reservations.
- Recording reuse defaults to off. The trusted local producer must supply a complete independent image of the same codec, sequence/time and geometry. Network JPEG quality may vary; reused images can therefore differ from the separately configured recording quality. The fallback encoder remains necessary. The on-disk format and reference chain are unchanged.

## Added regression sources

- `tests/test_sdk_config.lpr`: prepared token lifetime/staleness, geometry validation, live configuration rejection and successful commit, peer IDs, no cadence-only epoch, feed pressure/cleanup, metadata without a new check, active synthetic and raw probes.
- `tests/test_recording_reuse.lpr`: compatible and mismatched full images, opt-out, synchronous/asynchronous recording, decoded file contents, shared budget overflow and release.
- `examples/shared_preview.lpr`: configured facade, two authenticated clients, independent preview, live selection and stream/capture cadence changes, pause/resume and per-peer removal.

These Pascal tests are supplied but have not run here. `docs/validation-continuation-run.txt` records actual static, Python and C checks and attempted build targets. FPC/Lazarus are absent and Debian repository DNS failed. No native Windows test or performance benchmark has run. The offline documentation export is not a genuine MkDocs Material rendering. This ledger deliberately leaves unfinished work open rather than treating source edits as validated features.

# LazDesk 0.6.0-dev — implementation ledger

Base: LazDesk 0.5.0-dev refactor. The original MIT license and integrated native/platform sources are retained. The project is LazDesk, not a separate vendor fork. This is a source delivery, **not a compiled or validated release**.

## Progress against the previous remaining-work list

| Work item | Delivered in this snapshot | Still required |
|---|---|---|
| Surfaces | CPU immutable storage, region views, read leases, stride, optional budget, packed compatibility output | Native multisurface scheduler, GPU textures and full engine migration to leases |
| Damage | Exact-predecessor sample hints, selection transforms, tile-cache use, optional DXGI export | Other native backends, direct non-sample consumers, native hotplug/rotation/skip validation |
| JPEG | Encoder workspace reuse, read-only input stream, private direct-region TurboJPEG compositing with invalidation on failure | Compile, quality/equivalence and allocation benchmarks; further fallback tuning |
| H264 | Independent-frame contract preserved | Inter-frame GOP/reference/recovery model and codec renegotiation |
| Desktop access | Native validation timestamp/error details and worker propagation; previous console optimization retained | Centralized event-driven monitor, safe deduplication, bounded native startup/join |
| Transport | Protocol 9 incomplete-fragment cancellation, optional worker-owned async OpenDirect, certificates and queue budget | Test native I/O and cancellation under backpressure; accepted bytes cannot be recalled |
| Resource limits | CPU storage lease accounting, queues and outbound send accounting | One end-to-end allocator/resource budget including native GPU/codec/cache/recorder memory |
| Recording | Incremental index with progress/cancellation, authenticated binary export/import bound to full recording digest | Host-managed cache persistence, compatible encoded-block reuse, index performance measurements |
| SDK | Viewer control/clipboard/receipt wrappers, sharing state, registration capabilities, asynchronous invitations | Actual native capability probing, unified transactional configuration, complete application migration |
| Organization | Previous physical reorganization maintained; new surface unit and API docs | Split major units and suites by responsibility, organize examples by audience |
| Applications | Async connection used in synthetic_share and remote_snapshot; old calls retained | Complete official server/client/GUI SDK migration and executable validation |
| CI and benchmarks | Windows/macOS portable build/test workflow definitions; new regression sources | Execute the matrix, native interactive tests, expand benchmarks and establish measured thresholds |

## Compatibility and security

- Both endpoints must use protocol 9 (`lazdesk-9` for the WebSocket subprotocol). The existing relay only forwards tunnel traffic. No change to LDREC002 or to the original MIT license.
- An epoch abandons an incomplete transfer's unsent suffix. Bytes already accepted by an adapter may still arrive; fully accepted transfers drain final acknowledgement. Revocation still requires fail-closed handling; no claim of retroactive erasure.
- Damage hints are an optimization, not authority to bypass access validation. If the reference does not match exactly, the comparison path remains necessary. The optional DXGI entry point requires a rebuilt native bridge; older bridges fall back to ordinary capture.
- Surface views own the backing storage through a read lease. They expose read-only pixels; callers must retain the lease and respect stride. Budget charging is per opted-in backing store, not a total-process-memory guarantee.
- Asynchronous OpenDirect owns native tunnel construction, handshake and I/O in its worker. Step/Poll remain owner-thread operations. Certificate trust is supplied by the host. Native cancellation/shutdown may still wait for an underlying blocking API.
- Recording indexes are authenticated with a host-provided protector and bound to the hash of the full opened recording. Use an immutable recording; host persistence should be atomic. Hashing still requires a sequential read.

## Verification

See `validation-next-run.txt`. No FPC or Lazarus toolchain is installed in this environment, and package repository access failed. Pascal regression sources, CI definitions, native platform changes and benchmarks are provided but not executed here. No performance gain is asserted. The offline documentation generator is used; MkDocs Material rendering is not certified.

This ledger deliberately does not mark the original remaining-work list as complete. The unimplemented changes above must not be treated as features of 0.6.0-dev.

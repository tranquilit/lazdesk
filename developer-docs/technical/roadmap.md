# Roadmap — 0.7.0-dev

This development snapshot completes the common SDK session lifecycle. See `docs/SDK-STATUS.md` for the detailed delivery ledger; implementation does not imply a successful compile or measured performance improvement.

| Area | State |
|---|---|
| CPU surface views, leases and stride | Implemented; existing engine still uses TLdFrame in many paths |
| Native display sources | Windows GDI/DXGI read-only open by enumerated identity; explicit display sets reuse and compose requested sources; opt-in authorized SDK routing; no separate per-display cadence |
| Damage | DXGI hints, sample/selection, exact predecessor, composed display damage and tile cache; other backends pending |
| JPEG | Workspace reuse and private direct-region compositor path; validation pending |
| Fragment cancellation | Protocol v9; unsent fragments only |
| OpenDirect | Worker-owned async connector and certificates; stress validation pending |
| Resource accounting | Partial: queues (including WebSocket receives), retained feed, recorder jobs, optional surface leases, retained tile cache |
| Desktop access | Last native-check metadata reaches feed/readers/selections; host revocation latch and optional Windows notification forwarding; native monitor/registration still pending |
| Recording | Incremental/authenticated indexes; opt-in compatible independent full frames; LDREC002 unchanged |
| SDK | Live configuration, probes, native service bundles, managed preview/recording, queued admissions, viewer states and clipboard sync; reference server/client use facades |
| Organization | Separate server/client/session types; facade retained; new focused regression suites |
| CI | Cross-platform compile/test definitions; native runtime validation pending |

## Remaining engineering and acceptance work

- Compile and run all Pascal, native, certificate and GUI tests. Run Windows independent display-set, live reconfiguration, recording reuse and guard revocation acceptance scenarios.
- Implement GPU-backed surfaces, per-display cadences and noncomposited surface routing, native multisurface support beyond Windows and full integration of leases and native damage hints across platforms.
- Finish native event registration/monitoring and centralize access validation without weakening revocation; bound native startup/shutdown safely.
- Implement temporal H264 with a negotiated reference/recovery model, dynamic codec changes and improved refresh scheduling.
- Finish global memory accounting, native transport stress validation and safe cancellation across adapters.
- Extend recording reuse beyond compatible complete frames where the reference chain permits it; independent recording still has its own encoder.
- Validate migrated applications; advanced server_gui still uses low-level composition. Complete remaining large-unit/test-suite splits, example organization and native performance/CI coverage. Run the new 1/2/8-peer and delayed-poll benchmarks and establish measured native baselines and thresholds.

Protocol v9 and LDREC002 are unchanged from 0.6.0-dev. Upgrade both endpoints when migrating from v8. The relay can remain unchanged when its rendezvous/transport implementation is compatible. Existing Pascal unit names are retained; recompile all dependent packages.

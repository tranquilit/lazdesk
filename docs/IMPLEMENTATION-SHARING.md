# Shared capture development revision (0.4.1)

Base: supplied `lazdesk-lazdesk2.zip` (b831aca468994810b7ade97b8ad6ffaa0cbe5165). This is a source development revision, not a validated binary release. mORMot2 and vendored native backends are unchanged. Protocol v8 and LDREC002 are unchanged.

## Implementation delivered

| Area | Source and behavior |
|---|---|
| Coherent acquisition | `lazdesk.capture`: `TLdCaptureSample`, optional `ILdCaptureSample`, `ILdShareRevision`, guarded `AcquireSample`; desktop worker exposes its capture result as a sample. |
| Guard diagnostics | `lazdesk.desktop`, `platform.native`, `desktop.worker`: detailed status/coarse reason, original exception message, Windows WTS/OpenInputDesktop error code in the diagnostic. Fail closed; no longer lose the native exception message. |
| Shared source | `lazdesk.capture.feed`: independent latest-wins readers, detached layouts, generation, expiry, guard and revision invalidation. One owner thread. |
| Selection | `lazdesk.capture.selection`: display ID, entire surface, pixel region, aspect-preserving maximum size, transformed signed layout, native/share revisions, input/cursor coordinate adapters. |
| Server | `lazdesk.session`: independent native/share epoch detection, transient layout retry, `TryAddPeer`, `RemovePeer`, `Peers`, `GetPeerInfo`, owner-thread events, peer limit; `Configure`, `InvalidateVideo`, `PauseVideo`, `ResumeVideo`. |
| Limits | Default eight server peers, hard cap 32; default CLI/listener four. `video.worker` and WebSocket admission use the same hard bound. Actual throughput/maximum load is not validated. |
| Pipeline | Optional sample sinks/processors, removal/clear operations, source/first-branch statuses. Legacy frame pipeline remains usable. |
| Integration | `lazdesk.sharing` optional read-only facade; server GUI uses lower-level feed/selection with native input/cursor and separate preview; multiple relay invitations, peer list/disconnect; CLI uses new peer admission; client labels epoch suspension. |
| Examples and docs | `shared_preview.lpi/.lpr` and updated `server_gui`; package membership and generation; source-linked API reference, updated guides, changelog, generated offline website. |
| Regressions | `TestCaptureFeedAndSelection` in `tests/test_core.lpr`, plus two-peer end-to-end memory example included in the smoke target. Existing tests retained. |

## Design decisions and remaining work

- Keep `ILdCapture.Next` and `AddPeer` backward compatible at source level. New behavior is opt-in via sample interfaces, a feed or the facade. Rebuild all packages with the new units.
- Preserve v8 compatibility. A committed fragmented video transfer may drain when switching display or pausing. Wire-level abort and codec renegotiation are **not implemented**. Use explicit peer removal/revocation for immediate cessation; already delivered bytes cannot be recalled.
- Keep native source fixed. Selection crops/resizes the authorized capture. Native multi-surface acquisition, backend replacement and support for virtual desktops exceeding the existing pixel limit are **not implemented**. No change to platform permissions or Linux single-context constraints.
- Guard diagnostics are richer, but not a definitive fix for Windows RPC 1722. Access denial/unverifiable previously verified desktop remains terminal. Existing checks and timeouts are retained; systematic coalescing of synchronous guard commands and performance tuning are **not implemented**. The access-reason enum is intentionally coarse, not a complete OS error taxonomy.
- Pipeline source/first-branch error separation is provided, not a full per-sink result registry. Preview errors in the GUI disable preview independently; network failure stops sharing without destroying an authorized capture. Recording retains its existing behavior and format.
- Stream reconfiguration covers FPS, supported encoder quality, damage and an already available asynchronous tile cache. Explicit configuration clears the adaptive policy. Changes of codec, source backend, tile size, dynamic permission grants and per-peer video settings are not included. `OnPeerPermissionsChanged` is a notification hook, not a new rights-grant API.
- Input/cursor adapters map geometry; keyboard/clipboard control is not confined to the selected display. Native remote control requires explicit authorization. The facade intentionally excludes input, cursor and clipboard; the GUI composes them explicitly.
- A feed is not a thread-safe multi-producer queue. Use one acquisition scheduler; all feed/selection/session mutations run on one owner thread. Native worker stays optional. No new Step/Poll thread.
- The CLI relay still prepares a single invitation per process; the GUI can create successive invitations while keeping active peers. The relay program is unchanged because no wire change is needed.

## Validation and release gate

See `validation-sharing-run.txt` for actual results. The source/package checks and documentation integrity checks are structural, not a Pascal compiler or proof of behavior. The delivered site is the project's offline fallback, not a verified MkDocs Material rendering. FPC/Lazarus are unavailable in the delivery environment, and dependency installation failed because the package repository was unreachable. Pascal builds, new regressions, GUI interaction, live OpenDirect interoperability, real Windows WTS behavior and native performance are **not validated**.

Before merging/releasing, run on a development machine with FPC/Lazarus and the supplied mORMot2:

```sh
python tools/check_sources.py --mormot /path/to/mORMot2
python tools/build.py test
python tools/build.py examples-smoke
python tools/build.py jpeg
python tools/build.py tunnel --mormot /path/to/mORMot2
python tools/build.py ws --mormot /path/to/mORMot2
python tools/build.py apps --mormot /path/to/mORMot2
python tools/build.py examples-ide --mormot /path/to/mORMot2
```

Manual Windows/Linux acceptance: `server_gui` with full authorized desktop and two remote viewers; choose a different preview monitor without applying; confirm both viewers unchanged; apply and confirm same transport/session IDs and new layout/full frame; repeat with same-size displays, resized region and during JPEG encoding; pause/resume; disconnect one viewer; stop/restart sharing while preview continues. Verify cursor mapping, releases of held input, unavailable display fail-closed behavior, lock/logoff, WTS/RPC failures, a slow peer and actual relay disconnection. The synthetic example exercises the transport-independent subset; native and live network scenarios require these real tests.

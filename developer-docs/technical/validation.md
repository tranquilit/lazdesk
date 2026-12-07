# Current development validation — 0.7.0-dev

`docs/SDK-STATUS.md` and `docs/validation-sdk-run.txt` describe this delivery. The portable `test_sdk_facade` regression covers one-shot admission, pending/cancelled/rejected clients, managed previews, native-service bundle using synthetic capture, viewer states, clipboard exclusivity, and the three recording destinations. `test_tunnel` includes a one-shot asynchronous OpenDirect handoff. These Pascal cases require execution with FPC; source inspection is not compilation. `sdk_host` is a new manual GUI acceptance example. Run the full build/test matrix before use. FPC/Lazarus and native desktop validation are unavailable here. No performance gain or successful Pascal execution is claimed.

# Validation and known limitations

Historical development 0.5.0-dev, resource and SDK refactor. The table below describes that snapshot only. The project is LazDesk, with integrated original platform sources and the original MIT license. This is not a compiled release.

| Check | Result in delivery environment |
|---|---|
| Source interfaces | 53 unit excerpts and checksums in [manifest](../assets/source-manifest.json) |
| Project and unit paths | Pass: 10 packages, 21 example pairs, 755 internal/external references, package coverage and isolation |
| Python regression tests | 15 pass |
| Native Linux logind harness | 23 assertions pass (simulated session data) |
| Pascal unit syntax/compile and SDK tests | Attempted; FPC unavailable |
| Lazarus GUI/native/network execution | Attempted; lazbuild unavailable; no interactive native validation |
| Native DXGI ABI3 and dynamic X11 adapters | Source changes; not compiled/tested |
| Benchmarks | Source supplied, no measurements: FPC unavailable |
| CI | Workflow supplied, not executed here |
| MkDocs Material | Configuration supplied; module unavailable |
| Offline HTML export | 76 pages, 7,241 local links/anchors checked |

See the [current roadmap](roadmap.md) and [performance model](performance.md). The distribution includes `docs/REFACTOR-STATUS.md` and `docs/validation-refactor-run.txt`. Historical test descriptions below are retained for context; they do not represent new executed Pascal results.

## Inherited limitations (0.4.1 and later)

- One logical video update in flight per peer (three fragment credits, not three frames). FPS and JPEG quality are global, not per-client. No automatic codec negotiation.
- Opt-in Windows/X11 desktop worker owns the whole context; synchronous guard and input RPC can still block behind capture; the five-second command deadline does not cancel native calls or guarantee bounded teardown. Wayland/macOS remain synchronous. Reauthorization after real identity change requires a new share; secure Windows desktop is not supported.
- Native control, local display placement and multi-screen routing need OS validation. Grouped shortcuts are available (server-contiguous, not OS-atomic); native cursor replacement and safe hotplug remain open. Shared controllers share one physical keyboard/pointer, including modifiers.
- Remote recording and automatic text clipboard are explicit opt-ins. Reference remote recording uses a bounded worker and supports hot attach/detach; Finish joins, participant attribution uses markers; clipboard polling does not synchronize files/images or empty values. Local capture records actual pixels and cursor, not global input events.
- LDREC indexing/GUI playback are synchronous and in memory; encrypted playback in console/API only. No MP4/AVI muxer. Cleartext storage has no integrity MAC.
- The relay is a trusted-group demonstration, not production access control. Review transport, authentication, native permission and retention policy before deployment.

The reference pages distinguish direct status/exception evidence from propagated dependency errors. Exact public signatures are not a guarantee of implementation correctness; test under your actual OS, widgetset, compiler and mORMot2 snapshot.

New regressions in `test_core.lpr`: `TestDesktopWorker` checks factory, guard, capture, input and cleanup ownership plus stale-revision rejection and worker timings; `TestAsyncRecorderOverflow` verifies failure latching and incomplete storage; `TestP1RemoteRecordingAndClipboard` checks active-session recording attachment/detachment and clipboard; `TestSharedSession` checks shortcut validation, held-input rejection, full and partial receipts. These are source-level additions, not executed results.

## Shared-capture development update

New `TestCaptureFeedAndSelection` and `shared_preview` exercise reader independence, layout isolation, guard revocation, selection and coordinate mapping, multiple peers, pause/resume and peer removal. Run `python tools/build.py test` and `python tools/build.py examples-smoke`. This revision has not been compiled in the delivery environment.

## Certificate and integration documentation update

The structural checker now rejects fields declared after a method/property in the same class visibility section. New `test_tunnel.lpr` scenarios exercise matching mutual certificates, incorrect peer certificates, missing required signing identity, one-way signing and the explicit file loader. They are supplied as Pascal regression sources, not verified execution results. Run `python tools/build.py tunnel --mormot /path/to/mORMot2` on the supplied compatible mORMot snapshot. The protocol is still v8 and the relay is unchanged. See [certificate guide](../guides/tunnel-certificates.md) for a manual two-process test.

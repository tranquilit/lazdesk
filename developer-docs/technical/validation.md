# Validation and known limitations

Development v0.4.1, partial P1. Async recording, hot attachment, native desktop owner worker, grouped v8 shortcuts, worker/queue metrics and updated examples. Pascal regressions are supplied but not executed.

| Check | Result in delivery environment |
|---|---|
| Source interfaces | 46 unit excerpts extracted; exact current source snapshots, checksums in [manifest](../assets/source-manifest.json) |
| Project and unit paths | Pass: 8 packages, 18 example pairs, 564 internal/external unit references and Core isolation (source-level) |
| Python regression tests | 14 pass |
| Native Linux logind test | 23 assertions pass using C test harness |
| Pascal unit syntax/compile and smoke examples | Not run: FPC unavailable |
| Lazarus GUI/native/network execution | Not run: Lazarus unavailable; no Windows/desktop recipe executed |
| MkDocs Material | Configuration supplied; actual build not run, packages unavailable |
| Offline HTML export | Generated from current Markdown; local links/anchors checked; browser interaction and visual layout not verified |

## Known limitations in v0.4.1

- One logical video update in flight per peer (three fragment credits, not three frames). FPS and JPEG quality are global, not per-client. No automatic codec negotiation.
- Opt-in Windows/X11 desktop worker owns the whole context; synchronous guard and input RPC can still block behind capture. Wayland/macOS remain synchronous. Reauthorization after real identity change requires a new share; secure Windows desktop is not supported.
- Native control, local display placement and multi-screen routing need OS validation. Grouped shortcuts are available (server-contiguous, not OS-atomic); native cursor replacement and safe hotplug remain open. Shared controllers share one physical keyboard/pointer, including modifiers.
- Remote recording and automatic text clipboard are explicit opt-ins. Reference remote recording uses a bounded worker and supports hot attach/detach; Finish joins, participant attribution uses markers; clipboard polling does not synchronize files/images or empty values. Local capture records actual pixels and cursor, not global input events.
- LDREC indexing/GUI playback are synchronous and in memory; encrypted playback in console/API only. No MP4/AVI muxer. Cleartext storage has no integrity MAC.
- The relay is a trusted-group demonstration, not production access control. Review transport, authentication, native permission and retention policy before deployment.

The reference pages distinguish direct status/exception evidence from propagated dependency errors. Exact public signatures are not a guarantee of implementation correctness; test under your actual OS, widgetset, compiler and mORMot2 snapshot.

New regressions in `test_core.lpr`: `TestDesktopWorker` checks factory, guard, capture, input and cleanup ownership plus stale-revision rejection and worker timings; `TestAsyncRecorderOverflow` verifies failure latching and incomplete storage; `TestP1RemoteRecordingAndClipboard` checks active-session recording attachment/detachment and clipboard; `TestSharedSession` checks shortcut validation, held-input rejection, full and partial receipts. These are source-level additions, not executed results.

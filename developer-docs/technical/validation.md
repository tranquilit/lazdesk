# Validation and known limitations

Documentation revision of the v0.3.9 snapshot. No production Pascal source changes. The example projects `quick_start` and `tutorial_session` are new; build scripts generate their `.lpi` and smoke-test targets.

| Check | Result in delivery environment |
|---|---|
| Source interfaces | 42 unit excerpts extracted; original source bytes preserved, checksums in [manifest](../assets/source-manifest.json) |
| Project and unit paths | Pass: 8 packages, 17 example pairs, 516 internal/external unit references and Core isolation (source-level) |
| Python regression tests | 14 pass |
| Native Linux logind test | 23 assertions pass using C test harness |
| Pascal unit syntax/compile and smoke examples | Not run: FPC unavailable |
| Lazarus GUI/native/network execution | Not run: Lazarus unavailable; no Windows/desktop recipe executed |
| MkDocs Material | Configuration supplied; actual build not run, packages unavailable |
| Offline HTML export | 59 pages; local links/anchors and JavaScript syntax checked; Chromium navigation blocked by environment policy, so browser interaction and visual layout not verified |

## Known limitations in v0.3.9

- One logical video update in flight per peer (three fragment credits, not three frames). FPS and JPEG quality are global, not per-client. No automatic codec negotiation.
- Native capture remains on its owner thread; worker wrapper has no guard/input/cursor proxy. Reauthorization after real identity change requires a new share; secure Windows desktop is not supported.
- Native control and multi-screen routing need OS validation. Shared controllers share one physical keyboard/pointer, including modifiers.
- Clipboard synchronization is manual. Remote session recording is not automatically connected to input or transport. Local capture records actual pixels and cursor, not global input events.
- LDREC indexing/GUI playback are synchronous and in memory; encrypted playback in console/API only. No MP4/AVI muxer. Cleartext storage has no integrity MAC.
- The relay is a trusted-group demonstration, not production access control. Review transport, authentication, native permission and retention policy before deployment.

The reference pages distinguish direct status/exception evidence from propagated dependency errors. Exact public signatures are not a guarantee of implementation correctness; test under your actual OS, widgetset, compiler and mORMot2 snapshot.

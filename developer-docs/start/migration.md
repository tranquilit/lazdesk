# Migrating to LazDesk 0.7.0-dev

This project is LazDesk, the successor to the original LazDesk implementation. Former compatibility/backend sources are now integrated directly in `src/platform/` and `native/`. The original MIT copyright and permission notice are preserved verbatim in the root `LICENSE`. See `docs/PROVENANCE.md` in the source distribution for provenance. No separate vendor tree is required.

* Delete stale build outputs and reopen the new packages. `LazDeskCore` now contains portable foundations; session, pipeline and recording users need `LazDeskEngine`; facade users need `LazDeskSDK`. `LazDeskFull` is the convenience aggregator.
* Unit names remain unchanged. For direct FPC builds use the recursive source directories (the build script discovers them). If your project lists `src/` or the old vendor directories explicitly, update those paths.
* The application projects are now `LazDeskServer`, `LazDeskClient`, `LazDeskRelay`. Update scripts/shortcuts that reference their previous names. Protocol 9 changes epoch cancellation semantics. Upgrade both endpoints; the relay rendezvous, historical WebSocket route and LDREC002 remain unchanged.
* The previous `TLdSharing.Create(Source, FPS)` constructor still works, but acquisition is now demand-driven. Keep an active preview/recording reader, a ready remote peer or call `RequestCapture`. A layout request may return `lsAgain` until the next authorized `Step`.
* The `SignCert`/`VerifyCert` API remains available. `OwnOpenDirect` is optional and transfers object ownership; never free the transferred object separately.
* Rebuild the native DXGI bridge for the optional cached read ABI. Existing dynamic bridges retain the legacy full-copy fallback. X11 extensions Xext, XTest and XCB are optional at runtime; unavailable functions reduce capabilities rather than silently granting access.

This is a development snapshot, not a compiled release. Run the validation commands before deployment.

## From 0.5.0-dev

Rebuild all Lazarus packages, the applications and the optional DXGI bridge. Use the same protocol version on both media endpoints. Existing synchronous OpenDirect methods and the `SignCert` / `VerifyCert` arguments remain available. `StartOpenDirect` is optional and its worker owns network I/O; keep invitation polling on the application thread, then hand the connected interface to `TLdSharing` or `TLdViewer`. Existing application `Step` / `Poll` ownership is unchanged.

## From 0.6.0-dev

No wire or file-format changes. Recompile all dependent packages after the split of `lazdesk.session`. The old unit aliases the canonical types and roles; new code can import `lazdesk.session.server` or `lazdesk.session.client` plus `lazdesk.session.types` directly. This is source compatibility, not binary/PPU compatibility.

The configured `TLdSharing.Create(Source, Options, OwnSource=False)` overload preserves SDK options for a host-supplied native worker or custom source. `ConfigureLive` applies supported live settings; backend, codec, permissions, worker mode and trust are still fixed for a context. No automatic multi-display scheduler is introduced. Existing recording behavior is unchanged unless explicitly opting into full-frame reuse.

## From 0.6.1-dev

Recompile all packages: public timing and server-stat records have grown. Existing source calls still work; the optional trailing budget arguments have defaults. Protocol v9 and LDREC002 are unchanged. `CreateNativeDisplayCaptureSet` is opt-in and read-only; it does not replace existing native capture contexts. Configure a shared resource budget only after measuring the retained-payload requirements of your workload. Budget exhaustion can require full frames or close a transport/recorder; it is not transparent bandwidth throttling.

## 0.6.2-dev to 0.6.3-dev

Recompile all packages: public record layouts and optional interfaces changed. Protocol 9 and LDREC002 remain unchanged. Existing manual capture-set and SDK calls work without enabling routing. To opt in, create a read-only display set containing only authorized IDs, configure preview/share selection, then call `EnableAutomaticDisplays` before starting a share. For a preview change to an unopened display call `RequestDisplay`, step until a fresh layout contains the requested ID, and apply options before the next step. Region and entire-desktop selections use the complete approved catalogue; avoid polling `RequestCapture` every tick. A new host revocation signal is terminal for the current SDK instance. See [SDK integration](../guides/sdk.md).

## 0.6.3-dev to 0.7.0-dev

Recompile packages and applications; no wire or recording-format change. `TLdSharingOptions` grows `TileSize`. Existing direct and synchronous calls remain. Prefer `CreateNativeDesktopServices` and `StartDesktopSharing` for same-context native services, `CreatePreview` with SDK preview methods, and `Prepare` before starting. Replace manual invitation polling with `QueueConnection`/`TakeAdmission` and viewer `BeginConnect`. Keep invitation references only for the session ID; never mix legacy `Connection` and single-use handoff. `TLdViewer.State` remains the protocol state; `ConnectionState` includes pending rendezvous. Managed recorders are finalized by the relevant SDK shutdown; check status. Legacy borrowed `SetRecorder` remains available on the viewer. `sdk_host.lpi` shows integration into an LCL form; `server_gui` remains advanced lower-level composition.

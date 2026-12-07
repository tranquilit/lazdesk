# SDK applications and advanced examples refresh

Base: `lazdesk-0.7.0-dev-formatted.zip`. The version remains 0.7.0-dev, protocol 9 and recording format LDREC002. No changes were made to `src/`, `native/` or the original MIT license. This is an application/example refresh, not a resolution of the outstanding security audit.

## Reference programs

- LazDeskServer: groups native capture, input, cursor and clipboard services through `CreateNativeDesktopServices`; retains CLI options, custom encoders and recorder telemetry. Synthetic mode refuses real desktop input and clipboard.
- LazDeskClient: uses SDK connection states, managed recording lifecycle and existing separate poll/presentation timers. Relay remains unchanged (transport-only).

## Migrated or extended examples

`memory_session`, `tutorial_session`, `recorded_session`, `local_preview`, `preview_record`, `shared_preview`, `sdk_host`. The examples use the public SDK for normal session/preview/recorder tasks. The `sdk_host` GUI adds peer selection/removal, pending invitation cancellation, pause/resume, live stream configuration and recording finalization.

## Added projects

- `sdk_lab`: synthetic dual-display LCL laboratory with an independent preview, two in-memory viewers, live configuration, per-peer disconnect, pause/resume, local recording and resource statistics.
- `sdk_admissions`: host-provided `ILdConnectionAttempt`, delayed one-shot transfer, cancellation, peer capacity rejection and authentication.
- `embedded_opendirect`: existing host-owned SOA/WebSocket integration with a logical connection owner implemented in the example-only `direct_embedding` unit. Retains the callback and relay, performs synchronous handshake and commit, closes the logical channel and checks the host WebSocket with a further SOA call. This is not a new SDK API.
- `sdk_recording_index`: incremental indexing and timestamp snapshot export of unencrypted recordings.

Low-level primitives and specialist examples remain available, including `server_gui`, `session_capture`, `session_capture_cli`, codecs, custom pipelines and recording playback. Not all examples are intended to use the high-level facade.

## Build and verification

28 example projects, including four new .lpi/.lpr pairs. Project dependencies were regenerated from unit imports. The synthetic admission example is in the console smoke target, and all new projects are covered by the appropriate console or Lazarus build target. The advanced guide is `developer-docs/guides/sdk-advanced.md`; the offline HTML export is in `site/`.

The structural checks, Python tests and simulated Linux session guard C tests passed. FPC and lazbuild were not installed; no Pascal compilation or runtime test, native GUI or OpenDirect validation has taken place. The demonstrations use synthetic data, private output paths and explicit permission grants; they are not production security guarantees. Existing SDK issues (revocation, connection ownership misuse, nonblocking shutdown, memory accounting and file creation races) remain open. The embedded helper is synchronous and must follow the host network owner's lifetime/thread contract. The example uses the standard LazDesk relay; a different host relay needs compatible service semantics. See the advanced guide for credential handling, output restrictions and commands.

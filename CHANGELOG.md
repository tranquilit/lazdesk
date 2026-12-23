# Changelog

## Unreleased — video preparation

Protocol 16: rebuild both endpoints.

- A video update can move pixels already shown by the viewer (`mkMoveDelta`).
- Vertical scrolling is detected and sent as such (`ScrollCopy`, on by default).
- Pixel comparison 32 bytes at a time instead of FPC's `CompareMem`.
- Two or three JPEG regions are encoded in parallel: `ParallelFullFrames` and
  `IndependentDisplays` were sequential with the default three threads.
- Images waiting on a slow link are limited in time, not only in number: about
  half the delay at the same frame rate.
- One tile path for one or several displays. Changed regions are encoded only
  when a viewer needs them, and no longer encoded before a complete image which
  replaces them. `TLdTileCache.UpdateLayout` becomes `Update`; the snapshot API
  (`TLdTileSnapshot`, `TileDelta`) is removed. `MultiScreenDeltaCandidates` and
  `MultiScreenFullFallbacks` become `DeltaCandidates` and `FullFallbacks`.

## Unreleased — capture P0/P1 implementation candidate

- Input and clipboard no longer wait for a capture on GDI, DXGI and X11.
- A new image is still reported as new when an identical capture replaced it
  before being read.
- Native capture split into guard, portable context and system backends; one
  owner for the access checks; see [native units](docs/CAPTURE_ENGINE.md).
- `kvm_monitors` no longer keeps a process-wide selected monitor.
- A bridge library lacking an export is refused with the name of that export.
- `build.py test` runs the X11 backend and its input on a private Xvfb server.
- Faster filtered scaling on X11, DXGI and Wayland; X11 filters only
  changed rows.
- Auto mode falls back to GDI when DXGI cannot open an output; temporary DXGI
  open errors are retried.
- TLdSharing tolerates up to five seconds of native acquisition failures.
- `build.py test` compiles the host's native adapters; portal cadence regression.
- Autonomous capture workers on Windows, X11, Wayland and ScreenCaptureKit.
- Shared revocation, guarded sample metadata, source/geometry generations,
  bounded mailboxes, independent source engine and native output controls.
- Native ROI on all five backends; filtered/fast CPU scaling; Wayland multi-stream
  consent and separate cursor metadata; SCK sourceRect and dirty-rectangle counts.
- Metadata-only sharing diagnostics, per-native-output/stream counters,
  optional view-only isolated helper and independent native/sharing rate controls.
- DXGI ABI 5, portal ABI 3 and new ScreenCaptureKit bridge entry points.
- Native qualification remains outstanding; see [capture engine](docs/CAPTURE_ENGINE.md).

## Unreleased

Protocol 15: estimated delta/full selection by default (exact and full-only
remain selectable), native continuous capture mailbox, dedicated latest-state
JPEG planner, ordered autonomous decode FIFO, pooled surfaces and separate
composition/presentation feedback. Add a background session loop and GUI
presentation mailbox, mandatory feedback retry, per-peer video pacing/freshness
and adaptive window, up to 16 frames in flight, optional parallel JPEG strip
refresh, and independent absolute display updates with per-display cadence
and per-peer subscriptions. Extend public stream settings and worker metrics.
Rebuild both endpoints. See [Streaming](docs/STREAMING.md).


Schedule capture at request time, poll the one outstanding worker result on
the next authorized Step, and preserve independent preview/video cadence
without replaying overdue slots. Discard results from invalidated epochs.
Expose request/poll/discard counts, request and video intervals, and waiting
time. For a known non-overlapping multi-display layout, use display-aligned
tiles, coalesce dense or contiguous changes within each partition, and plan
bounded deltas lazily against each peer's reference. Retain the strict
serialized delta/full JPEG comparison and protocol 14. Single/opaque/overlap
layouts keep the legacy grid. See [Streaming](docs/STREAMING.md).


Protocol 14 supports multiple ordered frames per viewer. Rebuild both endpoints.
The new frame limit defaults to three and can be changed while connected.
Bound queued video bytes, track individual ACK times, recover broken delta
chains and adjust adaptive FPS for the window size. Keep control tied to
the last presented frame. A change of DXGI pointer embedding alone no longer
clears the viewer or revokes control. See [Streaming](docs/STREAMING.md).

Protocol 13 adds correlated ping/pong probes. Rebuild both endpoints.
Expose RTT, traffic totals, session and video rates, and transferred FPS in
`NetworkMetrics` on sharing, peers and viewer. The video format and automatic
rate selection are unchanged. See [measurements](docs/STREAMING.md#rtt-and-throughput).

Fix the Win64 internal FPC linker failure on `eh_exception.o` in the
static DXGI profile. Remove the bridge dependency on libstdc++ and
validate its unresolved symbols before linking.

Protocol 12 requires both endpoints to be rebuilt. Add transient stream
suspension, access polling, asynchronous decoding, configurable parallel
region encoding, fixed tiles, strict delta selection, optional FPS control,
cursor updates, local display sets, F11 and per-peer diagnostics. Add optional
static DXGI and Linux portal profiles. See [Streaming](docs/STREAMING.md)
and [Validation](docs/VALIDATION.md) for trade-offs and limits.

### Earlier changes

Adapt the original LazDesk static builder to a dedicated TurboJPEG profile.
Select it with `LAZDESK_TURBOJPEG_STATIC`, independent of `KVM_STANDALONE`.
Retain MinGW CRT archive merging without executable startup, reject imports
and mismatched architectures, require SIMD, and audit C/Pascal smoke binaries.
Add Lazarus Core package linkage and isolated reference app builds. The
ordinary dynamic and Pascal fallback profiles remain available; no codec
strategy, protocol, capture or metrics changes.


Route LCL keyboard input through a portable `TLdKeyboardState`. Preserve UTF-8
commits for AltGr (including native right-Alt and ambiguous Ctrl+Alt reports),
normal typing and dead-key composition. Defer ambiguous printable Ctrl+Alt
keys until a text commit or the next input boundary, rather than sending both
forms. Preserve normal shortcuts, navigation, modifier/button releases and
input reset. Reject control bytes and invalid UTF-8 before transmitting text.
Add portable keyboard routing regression tests; no wire protocol change.

Replace sharing lifecycle booleans with the public, atomically readable
`TLdSharingStatus`. Distinguish creation, startup, running, pause, shutdown,
normal stop, authorization revocation and failure. Preserve owner-thread
mutations, terminal Stop and fail-closed authorization; clean up on startup
exceptions and preserve terminal failures across repeated Stop. Show status
in the reference server and add lifecycle regression tests. No wire protocol
or core dependency changes.

## 0.8.5-minimal-dev

Handle persistent stale logind UID-list entries under X11. After the existing
single re-enumeration, check an ENXIO entry using the live login1 Manager
`GetSession` method. Only the exact `org.freedesktop.login1.NoSuchSession`
error permits exclusion of an unrelated missing session. A still-registered
session, a failed/invalid D-Bus reply or an unreadable previously pinned
session remains a refusal. Preserve uniqueness, consent, lock/state and
creation-timestamp checks; never reuse an absence result on a later poll.
Report stale entries in successful guard diagnostics and preserve native
errors on refusal. Release sd-bus errors using their C ABI and never replace
the cached selected-session path during the probe. Add mock regression cases.
The protocol, public SDK, native bridges and Wayland path are unchanged.

## 0.8.4-minimal-dev

Fix X11 logind UID enumeration when another active session has no declared
`Display`. Distinguish an empty display or `-ENODATA` from a failed query;
never authorize the session without a declared display. Keep PID binding,
unique declared-display matching, lock/active checks and timestamp pinning.
Retry once on `-ENXIO` during enumeration. Include session, property, API
and errno in diagnostics, and propagate the positive errno in `NativeError`.
Extend the mock logind regression suite. Wayland, wire protocol v11 and
public sharing/viewer APIs are unchanged.

## 0.8.3-minimal-dev

Port the Linux X11 logind guard to Free Pascal. Load the system
`libsystemd.so.0` directly, preserve captured-display/PID binding, unique UID
matching, lock/active checks, timestamp pinning and fail-closed revocation.
No LazDesk session bridge is deployed for X11; the Wayland path is unchanged.
Add isolated mocked logind ABI regression tests and their Linux CI target.
Fix the LCL inherited `Controls[]` name collision in wheel handling.
The public SDK, wire protocol v11 and audit format are unchanged.

## 0.8.2-minimal-dev

Transmit authorized monitor IDs and projected pixel rectangles, with layout
changes invalidating the desktop epoch. Add interactive `TLdRemoteView` mirrors
and `TLdRemoteForm.CreateDisplay`; one viewer, one connection and one decoded
surface serve all windows. The reference client selects a screen locally and
opens detached windows. Focus loss resets held input without withdrawing local
consent; explicit control withdrawal still revokes the grant. Protocol v11
requires updating both endpoints. Add a synthetic multi-monitor LCL example
and Pascal regression coverage for display projection, input mapping and reset.

## 0.8.1-minimal-dev

Fix FPC local-name collisions in the sharing preview and LCL viewer. Reference
applications and OpenDirect examples use only command-line configuration. TLS
remains enabled and verified by default for direct WebSockets; `--no-tls` is
an explicit test-only opt-in at both session endpoints. The audit identifies
cleartext admissions. Remove hidden GDI, DXGI and renderer environment switches.
Add CLI and loopback cleartext regression tests. Protocol v10 is unchanged.

## 0.8.0-minimal-dev

Breaking rewrite of the 0.7 SDK. One owner-thread sharing/viewer path, single
options record, automatic common JPEG/tile cache, bounded peer-local references,
consent-driven control, local JSONL audit and independent reader, native LCL view,
embedded OpenDirect owner, reference apps and nine examples. Protocol v10.
Optional H264/file-video primitives remain separate. Six packages; no compatibility
layer. Original MIT licence retained. See `docs/VALIDATION.md` for limits.

## Performance instrumentation

- Expose owner-thread sharing, viewer and per-peer metrics snapshots and reset operations; expose capture/JPEG backend diagnostics. No protocol change.

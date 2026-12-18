# Development validation and release blockers

The refactor is a **source delivery**, not a stable release. It is intentionally
breaking. The original refactor was delivered without compiler validation.
The static TurboJPEG follow-up has now been partially compiled and executed
(see below); this is not a full native-platform or Lazarus qualification.

## Streaming update on Linux x86_64

The FPC 3.2.2 portable suite passes, including the previous `test_minimal`
failure. `test_fragments` covers seven boundary cases after removing an
optimizer-sensitive length expression. `test_stream` covers screen loss,
pause, resumption, separate cursor, live settings, both size decisions,
damage projection, ACK throttling and expired decoder output.
`test_worker_guard` holds the capture path behind an event. Ten owner polls
complete while capture is blocked. Stale results never reach the test sink.

The static TurboJPEG C and Pascal probes pass, as do the static versions
of `test_minimal`, `test_stream` and `test_worker_guard`. The C session
tests, Pascal X11 mocks, Python tests and structural checks pass.
The native Linux capture example compiled and ran with synthetic input.
The encoding, memory session and two-peer examples passed. The separate
`video_file` example hits `EFOpenError` on reopening the recording, also
reproduced on the original revision. The recording module was left unchanged.

The Wayland Pascal static branch compiled without linking. GIO/PipeWire
development packages were absent. MinGW, Windows, macOS, LCL and mORMot2
integration were unavailable. Real locks, topology changes, keyboard focus,
static bridge linking and live GPU capture still need target validation.
See [Streaming](STREAMING.md) for the limits of the synthetic measurements.

## Earlier static TurboJPEG follow-up (Linux x86_64)

Executed with GCC, binutils and FPC 3.2.2 RTL/FCL, locally extracted from
Debian trixie packages. Used libturbojpeg0-dev 2.1.5-4 from Debian; the
downloaded package digest matched Debian's published SHA-256. No installed
TurboJPEG shared library was required.

- Native archive checks: real ar format, classic API definitions, x86_64
  object format, SIMD symbols. C round-trip passed (4:4:4 and BGR).
- FPC static smoke (including compilation of the generated LazDeskCore unit), JPEG odd-width/parallel parity and explicit software
  fallback: all three passed; direct dependency audits contain no TurboJPEG
  or MinGW runtime DLL dependencies.
- Portable sharing lifecycle, keyboard, layout and both JPEG tests passed
  individually in the default build. CLI smoke passed.
- The full portable test command stops at `test_minimal` with
  `ELazDesk: sharing step: failed`. Reproduced on the unchanged input archive
  with the same compiler, and also in the static build. Not repaired by this
  linkage-only patch.
- Linux C session test (23 assertions) and Pascal session-x11 with mock
  logind (457 assertions per invocation, plus missing symbol) passed.
- 17 Python tests and source/package structural checks passed (116 Pascal
  files, 479 references, 6 packages).
- NOT RUN: compiling libjpeg-turbo from source (CMake/NASM absent);
  MinGW Windows x86/x64 runtime/link verification; macOS/ARM SIMD;
  Lazarus reference applications and mORMot2 integration (lazbuild absent).
  No performance improvement measurement or compatibility claim.


## Earlier source-only checks (historical)

- Source/package/project structural checker with the provided mORMot2 revision:
  43 LazDesk units, 113 Pascal source/program files, 464 checked references,
  six packages, ten paired examples, 54 unique interface GUIDs. This is not a
  syntax/type check.
- Twelve Python tests: ten JSONL reader cases and two structural checks against
  runtime configuration through product-specific environment variables.
- The existing Linux guard C test: 23 assertions, using mocked logind metadata.
  This is the legacy implementation retained for Wayland, not the new Pascal guard.
- Both full and missing-symbol logind mock libraries compile with `cc -Werror`.
  All 17 dynamically resolved symbols are present in the installed system
  libsystemd; symbol inspection does not exercise the Pascal ABI or logind.
- `session-x11` adds Pascal regression cases for display parsing, PID/UID
  resolution, hints, ambiguity, locks, replacement, failures and cleanup.
  The 0.8.4 regression cases cover two active X11 sessions with only one
  declared Display, both empty-string and ENODATA responses, real metadata
  errors, bounded ENXIO retries, missing matching Class/Type, no PID fallback,
  native property errors, preserved session identity and positive errno
  propagation. The 0.8.5 tests add persistent stale UID-list entries, multiple
  confirmed absent sessions, continued rejection of still-registered entries,
  timeout/access-denied/unnamed errno/malformed replies, duplicate displays,
  locked targets, and loss of a pinned or PID-bound session. The mock also
  checks the C sd_bus_error layout and the release of allocated error strings.
  At that stage Pascal execution was blocked; the Linux mocked suite now passes.
- Licence comparison and ZIP CRC verification.

## Not executed / unresolved

1. Test real X11 desktop
   capture and revocation without a LazDesk session bridge. Compile the GUI applications.
   Run the `multimonitor.lpi` GUI example, verify window creation/destruction,
   focus changes, missing IDs and root destruction.
   Run the new real loopback cleartext test (`network-smoke`), including default
   rejection, explicit opt-in, wrong-token denial and local audit warnings. Fix all
   failures before publishing. The new CI workflow is included but not run here.
2. Qualify Windows XP SP3 x86 and Windows 7 SP1 (including TLS, imports and
   DLL toolchains), modern Windows GDI/DXGI, X11, Wayland and macOS. No complete
   native platform validation is claimed. macOS defaults fail closed because
   the reused guard cannot establish unlock; a real verified host policy or
   improved native guard is necessary. Wayland selection is portal-dependent.
3. Custom inline guards, synchronous encodes/sends, modal UI and shutdown may
   block. Revocation latch is processed on the owner Step; no guarantee of
   immediate cross-thread abort or cancellation of a native operation. Real
   congestion, resource budget and latency benchmarks are outstanding.
4. Audit writes are local and bounded, not signed or fsynced per event. A write
   failure stops subsequent peer actions but cannot undo an already injected
   action. The default Windows directory must have private ACLs. The host
   supplies verified identity and enforces unique private invitation tokens.
5. The reference applications are deliberately small demonstrations. The relay
   is not a public multi-tenant identity provider. No unattended access mode.
   Independent video-file capture/playback and H264 primitives are optional;
   live video recording, advanced playback UI, GPU and temporal H264 are not
   part of this source delivery. Clipboard and shortcut APIs are implemented;
   GUI grants/controls are not exhaustive. Horizontal scroll requires backend
   support; the changed Wayland bridge has not been built here.
6. No new compatibility layer or old generated HTML site. The new English
   Markdown documentation and a MkDocs configuration replace historical docs.
   No old API/protocol compatibility is promised. No measured performance gain.

## Sharing lifecycle change (unreleased)

The structural checker passes against the provided mORMot2 source snapshot
(43 LazDesk units, 114 Pascal source/program files, 470 unit references).
The new `tests/test_sharing_status.lpr` is registered in `tools/build.py test`.
It covers initial and terminal states, invalid transitions, paused local
preview, observation from another thread during Start and Stop, reentrant
Stop rejection, startup/close/capture failures, stop before Start, and
revocation while paused. The existing consent integration test also checks
Revoked after Step. The portable lifecycle test now passes with FPC 3.2.2; live GUI/native
qualification remains outstanding.

## Viewer keyboard routing (unreleased)

`tests/test_keyboard_state.lpr` is registered in `tools/build.py test`.
It covers text and physical routing, AltGr and native right-Alt variants,
ambiguous Ctrl+Alt fallback, modifier ordering, repeats, dead-key and IME
commits, Unicode validation, focus/reset and shortcut handling. The structural
checker and portable Pascal keyboard test pass. The LCL build remains untested. Test actual French AZERTY keyboard events
and different remote layouts on each supported LCL widgetset/backend, including
right Alt reported as generic Alt, held/released modifiers, and shortcut
accelerators. The Ctrl+Alt fallback assumes the normal LCL commit ordering;
ambiguous physical chords can be delayed until the next input boundary.
No native clipboard or native input implementation changes are included.

## Acceptance gate

Run `tools/build.py session-x11` on Linux, `test`, `examples-smoke`, `network`, `network-smoke`, `apps`, `examples-ide`;
run actual lock/revoke, consent, slow-client, change-screen, encrypted connection,
clipboard, audit-failure and recovery tests on each qualified platform. Review
native dependencies and global TLS initialization before integrating into a host
process. Complete platform support and production release remain gated on these
results.

## Sharing and viewer performance metrics

`TLdSharing.Metrics` and `TLdViewer.Metrics` return cumulative value snapshots
on the owner thread, outside callbacks. `ResetMetrics` clears counters and
histograms without changing the session. Peer snapshots (`Sharing.Peers`)
include per-peer metrics and `WaitingAck`. Removed peers remain represented in
sharing totals but not in the current peer list. Metrics persist across viewer
reconnections until reset. Reset during a transfer may count its completion in
the new window even though its start was in the old window.

All durations are elapsed monotonic milliseconds (`GetTickCount64`), not CPU
time. Use `MeanMs` and `PercentileUpperMs` from `lazdesk.metrics`; percentiles
are histogram upper bounds. Very short calls may measure zero. Timings are
nested and must not be added together. `StepInterval` measures start-to-start
intervals of active calls; `CaptureTime` measures acquisition calls including
`lsAgain`, not asynchronous native capture duration. `TileTime` includes tile
comparison and encoding. `EncodeTime` measures full JPEG encoding only.
`SelectionTime` covers shared selection; `PreviewTime` covers sink consumption.
`AckTime` measures scheduled transfer to validated ACK or NACK, not network RTT.
`AssemblyTime` measures first-to-last fragment including polling and transport.
`DeltaTime` combines delta decoding and composition; `DecodeTime` and
`CompositionTime` cover full frames only. `PresentTime` measures sink acceptance,
not physical paint. `FullFrames` and `DeltaFrames` on sharing count scheduled
peer transfers, on viewer count accepted presentations. Bytes count successful
logical protocol sends/receives, not TCP bytes or confirmed delivery.

Example (call from the respective owner threads):

```pascal
SM := Sharing.Metrics;
VM := Viewer.Metrics;
WriteLn('Capture backend: ', Sharing.CaptureBackend);
WriteLn('JPEG backend: ', Sharing.JpegBackend);
WriteLn('Region decode: ', Viewer.AcceleratedRegionDecode);
WriteLn('Sharing Step P95: ', PercentileUpperMs(SM.StepTime, 95));
WriteLn('Viewer Step P95: ', PercentileUpperMs(VM.StepTime, 95));
WriteLn('ACK/NACK mean: ', MeanMs(SM.AckTime):0:2);
```

Declare `SM: TLdSharingMetrics`, `VM: TLdViewerMetrics` and import
`lazdesk.metrics`. For rates, divide counter differences between snapshots by
actual elapsed seconds. For interval histograms, reset at the start of a test.
The memory-session integration test (`test_minimal`) checks metrics and reset.

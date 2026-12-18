# Development validation and release blockers

The refactor is a **source delivery**, not a stable release. It is intentionally
breaking. The original refactor was delivered without compiler validation.
The static TurboJPEG follow-up has now been partially compiled and executed
(see below); this is not a full native-platform or Lazarus qualification.

## Protocol 15: asynchronous pipeline

Linux x86_64, FPC 3.2.2:
- Portable suite (`python3 tools/build.py test`), including consent/input/
  clipboard, suspended/revoked epochs, decode/NACK recovery, worker capture,
  pacing, subscriptions and parallel full refresh.
- Twenty Python tests passed.
- Static TurboJPEG (without `KVM_STANDALONE`) with range/overflow checking:
  stream, flight, multi-display, session-loop, feedback/RTT and worker-guard
  tests; the package-based static JPEG round trip and JPEG/fallback tests.
- `test_session_loop` deliberately withholds GUI presentation while both session
  threads continue. It checks ACK progress, actual presentation confirmation,
  token-bucket rate limiting and epoch clearing. `test_worker_guard` confirms
  that the native-style continuous worker captures without Step/Next and
  stops on zero demand. `test_network_metrics` blocks viewer feedback sends
  and verifies ordered retry without false credits. `test_flights` tests
  an eight-frame window as well as smaller windows and failure recovery.
  `test_multiscreen_delta` checks both estimated and exact policies, a
  three-display subscription, resubscription, and parallel full strips.

The optional `tests/benchmark_pipeline.lpr` compares exact and estimated
policies in the **same new pipeline**, not against the prior release. One
FHD synthetic source changes a 128×128 area per frame, JPEG 80, 60 FPS
ceiling, eight logical frames in flight, static TurboJPEG, no rate cap,
a 30 ms per-direction in-memory ordered relay and ~2 ms owner polling.
A one-second warmup precedes a four-second observation; the sink retains
the latest immutable image, not physical LCL painting.

| Policy | Sink FPS | Complete JPEG encodes in measured interval | Avoided full encodes | Payload Mbit/s | Mean RTT (ms) |
|---|---:|---:|---:|---:|---:|
| Exact | 58.00 | 240 | 0 | 0.537 | 63.7 |
| Estimated (80%) | 60.23 | 0 | 241 | 0.556 | 63.7 |

This single short run shows the eliminated comparison encodes, not a
guarantee of measured 60 FPS. Sampling boundaries can give a measured rate
slightly above the configured ceiling. Actual byte rate is slightly higher
in the estimated case as more updates were delivered. The startup baseline
is outside the measured interval. There is no physical display, DXGI/GDI,
real mORMot tunnel, packet loss, or 3×FHD motion in this benchmark.
Retest in the target application. Windows/Wayland/macOS native execution,
the LCL applications and production encrypted tunnel remain unverified
for this revision.

The following sections describe earlier revisions and their historical test
results, not new measurements of protocol 15.

## Capture cadence and multi-display deltas

`test_capture_cadence` exercises a two-call nonblocking capture at 20 FPS
with a 15 ms owner timer, pending polls, stale epoch discard, no-consumer
draining and independent preview geometry. `test_multiscreen_delta` exercises
a 5760×1080 lossless three-display base, 135 changed tiles on one monitor,
lagging references, compaction below the 128-patch limit, byte bounds,
staggered display gaps, overlapping-layout fallback, full-frame recovery,
and actual grouped JPEG transfer to the unchanged viewer. Run both with
`python tools/build.py test`. An optional `tests/benchmark_multiscreen.lpr`
compares the old global and new display-aware planners at three FHD
displays, quality 80, using the same full JPEG candidate. Compile it with
the portable test paths and static TurboJPEG options when available.
Local Linux x86_64 measurements with FPC 3.2.2 (two-second runs, synthetic
two-call worker) showed 13.43 completed FPS on the previous revision and
19.90 FPS on the revised request cadence. With static TurboJPEG 2.1.5,
six synthetic 5760×1080 frames with one changing display averaged
1,653,154 → 551,641 bytes per video body (about 67% smaller).
The new delta used one bounding patch. Mean codec/planner time including
the mandatory full JPEG candidate was 28.17 → 38.33 ms. The byte reduction
comes at a cost in encode work: results depend on image content, CPU and
actual damage. The data is synthetic; rates projected at 20 FPS exclude
network overhead and do not imply that actual capture/encode/display can
sustain 20 FPS. Real DXGI desktop capture and pointer handoff still need
Windows validation.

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
sharing totals but not in the current peer list. The original `Metrics` persist
across viewer reconnections until reset. `NetworkMetrics` starts a fresh
series on each connection. Reset during a transfer may count its completion in
the new window even though its start was in the old window.

All durations are elapsed monotonic milliseconds (`GetTickCount64`), not CPU
time. Use `MeanMs` and `PercentileUpperMs` from `lazdesk.metrics`; percentiles
are histogram upper bounds. Very short calls may measure zero. Timings are
nested and must not be added together. `StepInterval` measures start-to-start
intervals of active calls; `CaptureTime` measures acquisition calls including
`lsAgain`, not asynchronous native capture duration. `CaptureRequestInterval`
is start-to-start for physical requests; `CaptureWaitTime` includes worker
duration and polling latency until a successful result (manual request mode). Native continuous cadence is measured in `WorkerMetrics.CaptureInterval`; `VideoCaptureInterval`
is start-to-start for the Steps accepting a video sample (not network FPS).
`TileTime` includes cache comparison and any eager tile encoding.
`DeltaPlanTime` records per-peer delta planning, including lazy region
encoding on multi-display layouts. `EncodeTime` measures complete JPEG (or parallel complete set) and absolute display batch encoding; `EncoderWorkTime` and `EncoderQueueTime` measure actual planner work/queue delay including superseded jobs. `MultiScreenDeltaFrames` counts scheduled peer transfers, whereas
`TileMetrics.MultiScreenDeltaCandidates` counts legal candidates before the
size decision (estimated or exact).
`SelectionTime` covers shared selection; `PreviewTime` covers sink consumption.
`AckTime` measures scheduled transfer to validated ACK or NACK, not network RTT.
`AssemblyTime` measures first-to-last fragment including polling and transport.
`DeltaTime` combines delta decoding and composition; `DecodeTime` and
`CompositionTime` cover full frames only. `PresentTime` measures sink acceptance,
not physical paint. `FullFrames` and `DeltaFrames` on sharing count scheduled
peer transfers, on viewer count successful compositions. `PresentedFrames` separately counts accepted presentations; `PresentationLagTime` measures composition-to-confirmation delay. Bytes count successful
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
`lazdesk.metrics`. Use [NetworkMetrics](STREAMING.md#rtt-and-throughput)
for measured RTT and throughput. For other rates, divide counter differences
between snapshots by actual elapsed seconds. For interval histograms, reset at the start of a test.
The memory-session integration test (`test_minimal`) checks metrics and reset.
`test_network_metrics` verifies probe correlation and expiry, malformed messages,
queue pressure, real elapsed windows, two-peer accounting and RTT during pause.
`test_stream` also checks delta bytes and separate cursor accounting.

### Protocol 13 verification

The Linux x86_64 tests used FPC 3.2.2. The two-peer memory test and
`network-smoke` (local unencrypted WebSocket) passed with both the Pascal
codec and static TurboJPEG. The test copy of mORMot2 used its fallback
implementations for CRC32C, SHA512 and compression because its prebuilt
objects were absent. This does not qualify TLS, a deployed tunnel or WAN
performance. No changes to mORMot2 are distributed here.

The Win64 Pascal-codec network test cross-compiled. Windows execution and
the static Win64 build remain unverified. On this cross-toolchain the
internal linker error 200603061 with static libraries also occurs on the
previous sources. In the separate examples suite, `memory_session` passed
and `video_file` failed reopening its recording on both revisions.

### Protocol 14 verification

`python tools/build.py test` runs the new `test_flights` alongside the
portable tests. It checks full windows without ACKs, dependent deltas,
corrupted initial JPEG, NACK recovery, out-of-order ACK rejection, pause
with queued video, late feedback, shrinking the window and two independent
peers. `test_stream` also simulates DXGI cursor ownership changes while
control is granted. `network-smoke` withholds viewer processing until the
window fills, then checks that the ACKs return through WebSocket.

Linux x86_64 FPC 3.2.2 passed the portable suite and 20 Python tests.
The flight, stream, network metrics and local WebSocket tests passed with
Pascal JPEG and static TurboJPEG. WebSocket used the same local mORMot2
fallbacks as above. The flight test also passed with range and overflow
checking and cross-compiled for Win64 using Pascal JPEG. The Windows GPU,
LCL applications and deployed relay still need a native run.

One timing comparison used 1920 × 1080 continuously changing synthetic
frames, 30 FPS target, JPEG 80, static TurboJPEG, deltas enabled and
adaptation off. An in-memory relay queued each message for 50 ms in
each direction. Both owner loops ran in one process with a requested
15 ms interval. Each short run included connection startup and measured
accepted presentations over 3.2 seconds with a latest-frame sink.

| Maximum in flight | Mean frame ACK (ms) | Presented FPS |
|---:|---:|---:|
| 1 | 141.9 | 6.25 |
| 3 | 139.3 | 18.75 |
| 4 | 140.0 | 21.56 |

These results illustrate overlap at similar ACK latency. They exclude
physical display painting, DXGI, actual network throughput and tunnel costs.
Compare on the target using the same display and workload, with adaptation
off, changing only `MaxFramesInFlight`. Take differences of
`Viewer.Metrics.PresentedFrames` over the measured elapsed time.

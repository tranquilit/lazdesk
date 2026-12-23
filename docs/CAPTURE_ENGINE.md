# Autonomous native capture — P0/P1

This changes the capture stage, its worker and the sharing facade. It does not
change the network or recording format. This is a source implementation
candidate: complete platform compilation and native qualification remain
required. Do not enable unattended capture as a consequence of this change.

## Simplest sharing API

On Unix, put `cthreads` first in the program's uses clause; link
`lazdesk.platform.native` to register the native backend.

```pascal
Sharing := TLdSharing.Create;
try
  Sharing.Start;                        // automatic backend, view only
  // After explicit local consent, attach a protected connection:
  // PeerID := Sharing.AddPeer(Connection, InvitationToken, VerifiedIdentity);
  // Or attach a local ILdFrameSink:
  // Sharing.SetPreview(PreviewSink);
  // Call Sharing.Step regularly on the session owner thread.
finally
  Sharing.Free;
end;
```

On macOS this example is not sufficient: the system does not expose whether the
screen is locked, so `Start` fails until the host checks the local session itself
and confirms it. Assign `Sharing.VerifyDesktop` before `Start`; never return
`True` without an actual check.

The default native worker stays idle with no authorized video consumer or local
preview. It acquires autonomously when needed, even if encoding/network delivery
temporarily stalls. Default sharing selects the primary display at 15 FPS with
the existing 1920x1080 pipeline ceiling. Desktop selection and authorization
remain local; Start is not remote consent. A protected transport and authentic
invitation are still required for AddPeer. Use `Monitor := -1` to share all
authorized displays, not all displays irrespective of consent.

The application can still construct `TLdSharing.Create(DefaultOptions)` or use
the existing injected-source constructor. No native configuration is necessary
for the ordinary single-screen use case.

## Advanced configuration in TLdSharing

Read, modify and assign the value record, before Start:

```pascal
C := Sharing.NativeCaptureOptions;
C.Backend := 'dxgi';
C.Monitor := 1;                   // native physical source, not pipeline index
C.FPS := 45;                      // acquisition ceiling, independent of delivery
C.MaxWidth := 2560;
C.MaxHeight := 1440;
C.CursorMode := ncmAuto;
C.FastScaling := False;           // filtered scaling where supported
Sharing.NativeCaptureOptions := C;
Sharing.FPS := 15;                // client/publication ceiling
Sharing.Start;
```

The advanced configuration may also be assigned using
`ConfigureNativeCapture(C)`. The facade's getter defaults to `FPS=0` (follow
demand), unlike `DefaultCaptureOptions` for the standalone engine, which uses
15 FPS. A positive advanced FPS overrides demand only when a consumer exists.
Native FPS and the video/preview FPS are not the same setting. An independent
native rate requires asynchronous capture and a drive-capable source. Existing
`TLdOptions.Backend` mirrors the requested backend; `CaptureBackend` reports
the actual one. The native backend, source identity, region, cursor acquisition
mode, filter and isolation policy are initial-only.

| Capture option | Meaning |
|---|---|
| Backend | auto, gdi, dxgi, x11, wayland, sck; explicit unsupported choices fail |
| Monitor | Native source index; 0 is virtual desktop on Windows/X11, first display on macOS, portal-controlled on Wayland |
| ExpectedNativeID | Pin an enumerated display identity; mismatch fails closed; not meaningful for portal selection |
| FPS | 1–60 source acquisition target/ceiling; in Sharing only, 0 follows demand |
| MaxWidth, MaxHeight | Native output limits, preserving aspect ratio; 0 means no additional limit |
| Region | Logical rectangle relative to the selected source; all zero means full source. View only |
| FastScaling | True favours nearest-neighbour/COLORONCOLOR on supported CPU paths; default False requests filtered scaling |
| CursorMode | Auto, hidden, embedded, separate; explicit unsupported configurations fail rather than silently relaxing requested policy |
| PortalMultiple | Wayland: request up to four selected screens in one consent session; view-only, no clipboard |
| Isolated | Optional view-only local helper with bounded IPC waits; no clipboard/input |
| StartupTimeoutMs, OperationTimeoutMs | Helper's startup and individual command deadlines; defaults 180000 and 3000 ms. 0 uses defaults. In-process native operations have backend/OS-specific bounds |
| AllowInput, Revocation, AllowUnverifiedGuard, DisableSessionGuard | Standalone-engine host/security policy; not remotely configurable. TLdSharing supplies its own permission and revocation policy, and refuses injected bypass flags |

For native region capture, the simplest configuration is:

```pascal
C := Sharing.NativeCaptureOptions;
C.Backend := 'gdi';               // DXGI, X11, Wayland or SCK also possible
C.Monitor := 1;                   // use 0 for Wayland portal
C.Region.X := 100; C.Region.Y := 100;
C.Region.W := 1280; C.Region.H := 720;
Sharing.NativeCaptureOptions := C; // Sharing.Monitor=0 or -1; no control
```

For multiple Wayland outputs: set `Backend := 'wayland'`,
`Monitor := 0`, `PortalMultiple := True` on capture options,
`Sharing.Monitor := -1` for the complete consented montage, and choose
`ncmAuto`, `ncmEmbedded` or `ncmHidden`. A group requires every selected
stream to be available and is laid out horizontally with black padding.
It has no absolute input mapping, no clipboard, no global screen IDs and no
single synchronized native presentation timestamp. Selection of individual
items uses the session-relative layout IDs. A single selected stream retains
the opaque-surface layout. The compositor can still reject multiple selection.

Live controls:

```pascal
Require(Sharing.SetNativeCaptureRate(30), 'Acquisition rate');
Require(Sharing.SetNativeCaptureSize(1920,1080), 'Native output size');
Require(Sharing.SetNativeCaptureRate(0), 'Follow demand');
Info := Sharing.CaptureInfo;       // TLdCaptureInfo, metadata only, no pixels
Stats := Sharing.WorkerMetrics;    // TLdDesktopWorkerStats
```

The same setters work before Start for native-managed sharing, by storing the
configuration. On running native workers resize applies to the already
authorized source, clears the mailbox, invalidates video references and clears
preview; it cannot change the source identity or expand the region. A native
generation/layout change invalidates encoding and peer references without
repeatedly restarting the producer. The rate setter does not turn a sharing
session into an unattended source; use `TLdCaptureEngine` for always-on
authorized capture independent of the sharing pipeline.

`TLdOptions.MaxWidth/MaxHeight`, FPS and Quality remain pipeline/encoding
settings. Quality is JPEG quality, not native pixel format. They can be changed
using the existing session API. A native size ceiling is opt-in because shrinking
a whole virtual desktop before per-display selection loses per-display quality.
`IncludeCursor=False` takes precedence: an embedded-only frame is refused if
the cursor cannot be hidden safely. Native hidden mode also disables the
effective stream cursor.

## Standalone capture without a network or session

```pascal
E := TLdCaptureEngine.Create;
try
  C[0] := DefaultCaptureOptions;
  C[0].Backend := 'x11';
  C[0].Monitor := 1;
  C[0].FPS := 30;
  C[0].MaxWidth := 1920;
  C[0].MaxHeight := 1080;
  C[1] := C[0];
  C[1].Monitor := 2;
  E.Start(C);
  // Consumer loop:
  if E.TryGetLatest(0, 15, S) = lsOk then
    ConsumeSample(S);
  // E.SetRate(0,60); E.SetSize(0,1280,720);
  // E.Pause; E.Resume;
  // E.Revocation.Revoke('local stop');
finally
  E.Free;
end;
```

At most four independently configured view-only sources. Each source owns a
worker and a single replaceable latest sample. X11 shares a connection protected
by a lock; capture buffers, damage objects and identity are per instance.
Windows and macOS own native handles per context, and Wayland independent
contexts require separate consent. The Wayland grouped option instead shares
one consent and demultiplexes distinct PipeWire streams within a context.
All engine operations except retained irreversible revocation are single-owner.
`TryGetLatest` never waits for a new frame. The producer's rate is an upper
target, not a real-time guarantee.

## Native units

| Unit | Role |
| --- | --- |
| `lazdesk.platform.native` | Facade: backend registration, options, factories |
| `lazdesk.platform.guard` | Access decision, session identity, revisions |
| `lazdesk.platform.capture` | Portable acquisition: checks, geometry, size, damage |
| `lazdesk.platform.input` | Input and clipboard, on the capture thread or beside it |
| `lazdesk.platform.services` | Services given to one desktop worker |
| `lazdesk.platform.backend` | What a system must provide |
| `kvm_backend_*`, `kvm_desktop_*` | One implementation of it per system |
| `kvm_capture_*`, `kvm_wayland` | Native acquisition only, without policy |
| `kvm_capture_isolated` | Both ends of the isolated helper channel |

A new backend implements `TLdNativeBackend`; it takes no access decision itself.
`TLdNativeCapture` owns the checks around one acquisition
(`ILdGuardedCapture`), its callers keep a single check before publication.

GDI, DXGI and X11 run input and clipboard on a second thread, so a slow
acquisition does not delay them. X11 converts and scales outside the connection
lock for the same reason. The portal and ScreenCaptureKit keep one thread:
their session belongs to it.

## Sample and metric contracts

`TLdCaptureSample` owns reference-counted immutable pixels, layout, damage,
optional cursor, desktop revision and source generation. No borrowed native
buffer escapes. `Frame.Info.Sequence` identifies an observation; native
timestamps are zero when unavailable and cannot be compared across producer
clocks or restarts. `PublishedAtMs` is the local proxy publication time.

- `lsAgain`: no usable sample now, e.g. geometry transition.
- `lsSuspended`: temporary interruption, no pixels.
- `lsDenied` / `lsClosed`: terminal for the authorized context.
- `lsUnsupported`: capability or incomplete guard; only verified explicit local
  host policy can attest an unsupported guard (never a denial).
- `lsInvalid` / `lsFailed`: configuration/data/operation failure.

Exact delta damage is conservative and tied to a known prior frame sequence.
DXGI can use validated dirty/move regions on an uninterrupted chain; for other
CPU paths exact bounded tile comparison prevents lost intermediate damage.
PipeWire VideoDamage and ScreenCaptureKit dirty-rectangle counts are advisory.
They are **not** used to skip correctness checks when buffers can be dropped.

### WorkerMetrics / TLdDesktopWorkerStats

| Field | Definition |
|---|---|
| CaptureTime | Time spent in an acquisition attempt, including native checks |
| CaptureInterval | Measured interval between attempted acquisitions |
| CommandTime | Duration of native command RPC execution |
| GuardTime | Duration of OS guard checks |
| GuardPolls | Access checks requested by worker |
| GuardRefreshes | Asynchronous guard refreshes |
| CaptureFailures | Non-OK and non-Again acquisition outcomes |
| CommandFailures | Failed native command outcomes |
| CommandTimeouts | Synchronous owner commands exceeding their deadline |
| SupersededCaptures | Unpublished mailbox samples replaced by a newer sample |
| CaptureAttempts | Native acquisition attempts, independent of client cadence |
| CapturedSamples | Successful validated acquisition outcomes |
| NoFrameResults | Ordinary `lsAgain` outcomes |
| RejectedSamples | Samples discarded for generation, closure, suspension or revocation |
| NewNativeImages / UnchangedImages | Successful observations classified as changed/unchanged, when a native sequence is available |
| PublishedBytes | Raw pixel bytes delivered to the owner, not network bytes |
| CapturePending | Outstanding request or available unpublished sample state |

`TLdCaptureEngine.Stats(Index, Backend, Value)` gives the worker and backend
for each independent source. `Sharing.WorkerMetrics` provides the worker
aggregate for that sharing instance. `CaptureInfo.Sources` gives the latest
authorized producer counters (where supported; immutable metadata array).
This data is diagnostic, not authorization or an input-coordinate mapping.
A push producer can advance between the image read and the metrics snapshot.

### TLdCaptureSourceMetrics

| Field | Definition |
|---|---|
| DisplayId | Physical HMONITOR/monitor ID when available; Wayland session-relative ID, 0 for a composite opaque source |
| Width / Height | Most recent producer/output dimensions; DXGI uses scaled output, PipeWire its cropped native cache |
| Observations | DXGI successful output reads (including cached reads); PipeWire dequeued buffers while active; other adapters successful capture observations |
| Converted | DXGI changed/converted reads, PipeWire converted image buffers, other adapters changed-pixel observations |
| Skipped | Intermediate native buffers known to have been skipped; DXGI AccumulatedFrames minus the acquired one, PipeWire queue drain/cadence drops |
| NativeTimeNs | Last available producer timestamp in its own clock |
| Flags bit 0 | Skipped is measured; absence means unknown, not necessarily zero |

DXGI virtual desktop and grouped Wayland expose one entry per actual native
output/stream; GDI/X11 virtual-desktop captures are one combined capture source,
not fabricated per-screen counters. Configure one engine context per physical
display for independent measurements on those backends. Counters may reset
when a native handle restarts. Treat generation changes as a new baseline.
All durations are wall-clock measurements including scheduling, not CPU/GPU
utilization; the 1 ms local clock limits scheduler precision.

## Backend support

| Backend | Implemented paths | Boundaries |
|---|---|---|
| GDI | Instance-owned top-down BGR24 DIB, BitBlt or StretchBlt, HALFTONE/fast scaling, direct ROI, exact unchanged/damage | No producer damage/FPS metadata; layered-window policy unchanged |
| DXGI | Per-output duplication, nonblocking AcquireNextFrame, cached pixels, dirty/move damage, QPC presentation timestamp, protected-content mask, guarded restart and explicit unsupported-only acquisition fallback, ROI-only staging copy with rotation, smooth/fast scaling, per-output counters | OS duplicates the entire selected output but copies only ROI to CPU; native cursor composition cannot be guaranteed or removed; HDR/10-bit and texture handoff are not implemented |
| X11 | Independent caches, exact changed-row filtering (scaling retains one additional source-sized buffer), MIT-SHM with XGetSubImage fallback, source ROI, XDamage/XFixes hint, bounded 200 ms full acquisition fallback, exact damage, XRandR-triggered topology recheck, fast/filtered scaling on common 32-bit RGB visual, nearest on uncommon visuals | XDamage is not exact delta metadata; topology polling remains |
| Wayland | Portal consent + separate PipeWire streams, same-consent group up to four, active/pause, newest buffer, format/crop geometry revision, logical ROI clipped inward, SPA PTS, negotiated FPS and conversion ceiling, filtered/fast CPU scaling, cursor metadata on a single stream, advisory VideoDamage and per-stream counters | Compositor owns source selection and native cadence. Explicit mode may be refused. Cursor bitmap formats bounded to BGRA/RGBA, composite uses embedded or hidden |
| macOS | ScreenCaptureKit 12.3+, per-instance SCStream, source native size/output bounds, sourceRect, show/hide cursor, native sample PTS, latest buffer, minimumFrameInterval via updateConfiguration, blank/suspended gating, dirty-rect count | Local Screen Recording permission; incomplete session guard needs verified host attestation. OS-controlled scaling, no public separate cursor shape implementation. Window filters and live topology migration not included |

Maximum 16,777,216 pixels and 32,768 pixels per side, per frame/buffer.
RGB24 is up to 48 MiB and BGRA up to 64 MiB **per buffer**, not a process-wide
budget. Independent caches, retained samples and GPU surfaces consume more.
The grouped Wayland montage uses an aggregate size/pixel limit; sources retain
their own bounded native caches. HDR, DMA-BUF/IOSurface/GPU zero-copy transport,
GPU encoding and window-level selection remain separate work; they are not
claimed here.

## Security and isolated process

A retained `ILdDesktopRevocation` is monotone and thread-safe. It can be
signalled while the worker is idle, acquiring or waiting for consent.
Access, identity, geometry and generation are checked before/after acquisition
and delivery. A revoked or suspended sample cannot be republished. The owner
clears downstream retained samples, transports, preview and peers; pixels
already handed to an authorized consumer cannot be recalled.

In auto mode, GDI replaces DXGI, after a new guard check, when DXGI cannot open
the output at all: no matching output, no usable D3D11 device, too many
duplications or an unsupported format. No fallback from a native denial,
protected content or ambiguous runtime DXGI failure to GDI. TLdSharing tolerates
up to five seconds of consecutive native acquisition failures before stopping;
a denial or revocation always stops immediately. A missing/incompatible optional bridge may select GDI only in
auto mode. No fallback from Wayland to XWayland/X11 or from SCK to another
screen-grabbing API. Never bypass logind or TCC. Keep executable and native
bridge install directories trusted.

In-process cancellation is cooperative: Xlib/GDI/driver calls and synchronous
D-Bus/SCStream operations can still block. Use the optional helper for
view-only captures needing bounded host IPC:

```pascal
C := Sharing.NativeCaptureOptions;
C.Isolated := True;
C.StartupTimeoutMs := 180000;
C.OperationTimeoutMs := 3000;
Sharing.NativeCaptureOptions := C;
```

Build with `python tools/build.py capture-helper` (or its Lazarus project),
install the **matching** LazDeskCaptureHelper executable alongside your host
and native libraries. The helper uses standard Free Pascal FCL Process and
anonymous pipes, no shell, named network listener or temporary screen file.
The host validates the private versioned binary headers, bounded pixel sizes,
layout, cursor and damage. After deadline/revocation it closes the helper pipe,
attempts graceful shutdown and kills only the dedicated process if necessary.
Synchronous worker RPC retains its own five-second limit. Do not set input or
clipboard with isolation. Host-side cancellation has bounded IPC polling and
termination attempts, not a hard real-time OS/process-spawn guarantee. Abrupt
host death during a stuck kernel call is not a guaranteed process-tree cleanup.
The helper may require its own macOS Screen Recording grant. Keep it protected
against substitution. Explicit local verification of unsupported OS guards
remains the host's responsibility, never a remote option.

Automatic registration of every OS lock/revoke notification is not included.
Forward existing WTS callbacks and use the explicit revocation latch. X11
server disconnection can still invoke Xlib fatal I/O handling; isolation
prevents an ordinary helper crash from killing the host.

## Build and qualification

`build.py test` compiles the native adapters of the host platform first.
`build.py portal` (Linux) checks the portal cadence with simulated buffers.

Rebuild Pascal host, helper and native bridges together: DXGI ABI **5**,
portal ABI **3**, matching ScreenCaptureKit configured open/rate/sample/damage
exports. The wire format is unchanged.

```sh
python tools/check_sources.py
python -m unittest discover -s tests -p 'test_*.py'
python tools/build.py test
python tools/build.py session
python tools/build.py native
python tools/build.py portal
cc -std=c11 -O2 -Wall -Wextra -Werror tests/test_capture_pixels.c -o test_capture_pixels
./test_capture_pixels
g++ -std=c++17 -O2 -Wall -Wextra -Werror tests/test_dxgi_buffers.cpp -o test_dxgi_buffers
./test_dxgi_buffers
```

`tests/test_capture_engine.lpr` covers independent autonomous simulated sources,
metadata/resize/pause/revocation. `tests/test_capture_config.lpr` covers
TLdSharing's native options propagation, independent cadence, metadata and
resize. The private helper mock regressions exercise IPC, resize, revocation and
stalled startup/acquisition deadlines without a real desktop. The C test
exhaustively checks small ROI rotations, inward clipping and
bilinear RGB filtering. Existing guard, cadence, sharing and display-layout
tests remain relevant. `examples/native_sharing.lpr/.lpi` demonstrate minimal
native sharing and optional advanced configuration with only local previews
and metadata printed (no network or recording), while `examples/capture_engine`
demonstrates independent capture contexts.

Workspace results: structural/package check, Python suite (20), portable DXGI
buffer test, portable ROI/scaling test and Linux C session probe (23 assertions)
passed. FPC/Lazarus, Windows/DXGI SDK, PipeWire development headers and macOS SDK
are unavailable; **Pascal and complete native integration have not been
compiled or runtime-tested**. No actual screen-performance benchmark or native
security certification is claimed.

Before deployment, test Windows GDI/DXGI including UAC, fast user switching,
DPI/rotation, hotplug and access loss; X11 with/without SHM, damage/RandR,
compositor, lock/logout; Wayland GNOME/KDE with single/multi consent, explicit
cursor modes, ROI, crop/format change and session closure; macOS Intel/Apple
Silicon 12.3+ with Retina, sourceRect, cursor hiding, blank/suspended frames,
permission changes and display removal. Test helper deadline/revocation/crash,
no stale pixels, no input across geometry changes, bounded memory and queue
age; measure p50/p95/p99 latency, CPU/GPU usage and dropped samples at
1080p/1440p/4K.

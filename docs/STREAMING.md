# Streaming and diagnostics

Build the host and viewer together. The envelope is version 12 and the
WebSocket subprotocol is `lazdesk-12`. Version 11 has no stream status
message. A version mismatch is rejected. Use `cthreads` first on Unix.

## Minimal setup

```pascal
O := DefaultOptions;
O.AllowControl := True;
O.Monitor := -1;             // only with consent to share the whole desktop
O.FPS := 30;
O.Quality := 80;
O.SeparateCursor := True;
O.Adaptive := True;
O.JpegThreads := 3;
Sharing := TLdSharing.Create(O);
Sharing.Start;
```

All optional settings above can be omitted. `IncludeCursor` stays enabled by
default. `SeparateCursor` and `Adaptive` default to false. Keep the existing
consent and clipboard calls. One peer can control the desktop at a time.
The host can change the FPS ceiling, adaptation mode and region concurrency
at runtime by editing a copy of `Sharing.Options` and passing it to
`Sharing.Configure`. Cursor policy and tile size are fixed at startup.

## Keep the owner timer running

```pascal
if Sharing.Status in [lssRunning, lssPaused, lssSuspended] then
begin
  S := Sharing.Step;
  if not (S in [lsOk, lsAgain]) then
    WriteLn(Sharing.LastError);
end;
```

| Sharing | Viewer stream | Result |
|---|---|---|
| `lssRunning` | `lvsLive` | Configured streaming while the desktop is authorized |
| `lssPaused` | `lvsPaused` | Local pause, preview may continue, explicit Resume required |
| `lssSuspended` | `lvsSuspended` | Inaccessible desktop, no preview, input, cursor, clipboard content or video. Existing channels keep heartbeats and can resume |
| `lssRevoked` or `lssFailed` | Check `Viewer.State` | Terminal, tear down this instance |

The owner continues calling `Viewer.Step` on a connected viewer. A new
desktop epoch clears the display sink, cursor, in-flight frame and consent to
control. Pending decode output is discarded by generation. Once the same
desktop is verified again the host releases pending native keys and buttons
and sends a fresh baseline. A prior local pause stays in force. A controller
must request permission again.

Only a previously verified desktop can enter automatic suspension. Examples
include an inaccessible protected Windows input desktop and an inactive or
locked X11 session pinned by logind. The worker keeps rechecking. A changed
identity, lost verification, dead portal, explicit revocation or a disconnected
transport still ends access. The existing `ForwardWindowsSessionChange`
helper treats a forwarded lock as an explicit permanent revocation. A transient
desktop suspension does not reconnect a broken socket or bypass a secure desktop.
A custom guard can return `lsSuspended` for a known temporary interruption.
Use `lsDenied` for a definitive loss. Ordinary capture `lsAgain` means pending.

Windows and Linux native services use the desktop worker. Each owner Step
polls the guard once. A decision at least 100 ms old requests one asynchronous
refresh, with duplicate requests coalesced. Pending decisions cannot authorize
publication. A pending refresh has a five-second failure limit. Native checks
around each capture and input operation remain on the worker. They use the
native cache where allowed. A host-supplied synchronous guard, startup,
admission, input, encoding, transport, audit and teardown can still block.
macOS retains its synchronous adapter. The timer period alone does not set FPS.

## Viewer and screens

```pascal
Root.F11Fullscreen := True;
L := Root.Viewer.Layout;
if Length(L.Items) >= 3 then
  Root.ShowDisplays([L.Items[0].Id, L.Items[2].Id]);
```

The merged area preserves relative positions. The omitted middle display
is black and rejects pointer events. An empty list or a list of missing IDs
produces a blank view. `ShowDesktop` restores the full shared surface.
`ShowDisplay` selects one display. Mirrors can use different lists on the same
connection. Rebuild the choices on a new host. These are local view filters.
The recipient still receives the entire authorized surface and a keyboard
grant still operates on the native desktop. Use the host monitor selection
to limit what leaves the machine. F11 is forwarded as usual unless reserved
locally by the view.

With a separate cursor, the host sends a shape and then position-only
updates when possible. The cursor is sampled with capture and projected
through crop and resize. After the first frame ACK, movement alone can
update the overlay without a new JPEG. The LCL sink implements
`ILdCursorSink`. Other sinks can read `Viewer.RemoteCursor`. By default
`Viewer.HideCursorDuringControl` hides the remote overlay for the controller
and leaves it visible to observers. An embedded cursor cannot be removed
from pixels. If a shape exceeds the transport's maximum message size the
overlay is hidden for that peer.

## Video policy

- A dedicated decoder thread starts on the first frame of each viewer. It
  owns decompression and composition. The owner thread alone presents the
  result and sends the frame ACK after sink acceptance. There is one logical
  image in flight per peer and a sliding window of three fragment credits,
  each at most 512 KiB. No unbounded decode queue is created.
- The common JPEG pool processes independent regions in parallel. The limit
  includes the calling thread, defaults to three and accepts 1 through 8.
  Zero selects serial operation for a zero-initialized field. A full JPEG
  remains one synchronous encode. Dense changes affecting at least half the
  tiles, or over 128 changed tiles, start a new baseline. The grid remains
  fixed at the requested edge, 128 pixels by default.
- Sparse changes use the acknowledged base for each peer. The packed delta
  including patch metadata must be strictly smaller than the packed full
  JPEG. Equality selects the full image. One full candidate is reused across
  peers for that sequence. Exact comparison costs a full encode even when
  the delta wins. Unchanged tiles alone need neither candidate until a
  keyframe is due. Measure this cost on the Pascal fallback in particular.
- DXGI dirty rectangles and move destinations constrain comparisons only on
  a valid continuous sequence. The host projects damage through selection
  and nearest-neighbour scaling and includes old and new cursor footprints
  when painted. A missing or invalid chain falls back to pixel comparison.
  There is no remote copy or scroll command. The existing optional surface
  pool is separate from the fragment window.
- Once per second, optional adaptation chooses the shortest recent ACK delay
  among authenticated peers, taking outstanding waits into account. Above
  1.25 frame periods the FPS cap drops by about 25 percent. Below 0.85 it
  rises by two. The floor is five FPS or the configured ceiling if lower.
  Quality, geometry and consent stay unchanged. A single slow observer does
  not dictate the shared rate when a faster one is active.

## What to inspect

| Owner-thread snapshot | Interpretation |
|---|---|
| `Sharing.CaptureBackend`, `Sharing.DesktopAccess.BackendFallback` | Actual capture engine and reason for fallback. In auto mode a missing bridge, unavailable API or failed duplication can select GDI. Force `dxgi` to investigate without fallback |
| `Sharing.DesktopAccess`, `Sharing.WorkerMetrics` | Last decision, native timestamp and diagnostics, pending capture, guard polls and worker-side timings |
| `Sharing.Options`, `Sharing.StreamInfo`, `Viewer.StreamInfo` | Requested settings and effective stream settings. Check `Available` first. `EffectiveFPS` is a limit, not measured output |
| `Sharing.Peers`, `Sharing.ControllerID` | Peer ID, permissions, consent, epoch, last activity, acknowledged base, bytes awaiting progress, transfer and ACK timings |
| `Sharing.Metrics`, `Sharing.TileMetrics` | Suspensions, resumptions, pending guard decisions, damage hints, encoded and skipped tiles, dense fallback count, rejected deltas and bytes saved on selected deltas |
| `Viewer.Metrics`, `Viewer.DecodePending`, `Viewer.DisplayedSequence` | Jobs, cursor messages, assembly, decode, composition, sink acceptance and displayed sequence |

Subtract two snapshots of `Viewer.Metrics.PresentedFrames` and divide by
elapsed seconds for useful FPS. Worker and cache counters have their own
lifetimes. `ResetMetrics` resets the facade and peer counters. See
[Validation](VALIDATION.md) for precise timing boundaries.

## Local measurements

Linux x86_64, FPC 3.2.2, static TurboJPEG, synthetic changing pixels, memory
transport, 30 FPS target, quality 80, adaptation off. The baseline uses the
earlier static build with only the fragment length fix required to run it.
The process contains the generator, server and all viewers. Two three-second
runs per case, alternating test order. Values below are ranges. CPU is a
percentage of one logical core. RSS is peak resident memory per run.

| Scenario | First viewer FPS before → after | CPU before → after | Peak MiB before → after |
|---|---|---|---|
| 1080p, one viewer | 28.2–29.3 → 26.3–27.0 | 76–86 → 86 | 28.3 → 29.1–29.2 |
| 1080p, four viewers | 14.0–19.8 → 28.7–29.3 | 98 → 162–171 | 47.6 → 68.3–68.6 |
| 4K source, 1080p output, one viewer and preview | 17.7–18.4 → 15.0–15.2 | 98 → 111–112 | 76.7 → 81.4 |

Throughput improved with four viewers but cost more CPU and memory. One
viewer slowed down in these short runs. In the first scenario the new build
sent complete images averaging roughly 230 KiB each versus 250 KiB for
the old deltas. The measurements do not include LCL painting, Windows GPU
capture or network latency. Repeat with the actual application before
choosing FPS and thread limits. See [build profiles](TURBOJPEG.md).

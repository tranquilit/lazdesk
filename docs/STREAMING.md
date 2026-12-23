# Streaming and diagnostics

Build the host and viewer together. The envelope is version **16** and the
WebSocket subprotocol is `lazdesk-16`. Version 15 is incompatible: it has no
update moving pixels already shown. Use `cthreads` first on Unix.

## Minimal setup

```pascal
O := DefaultOptions;
O.AllowControl := True;
O.Monitor := -1;             // only with consent to share the whole desktop
O.FPS := 60;
O.Quality := 80;
O.SeparateCursor := True;
O.Adaptive := True;         // optional, FPS is a ceiling
O.JpegThreads := 3;
O.MaxFramesInFlight := 8;
O.DeltaPolicy := ldpEstimated;
O.DeltaEstimatePercent := 80;
O.ScrollCopy := True;        // default: copy scrolled pixels in the viewer
O.MaxVideoAgeMs := 250;
// O.VideoKbps := 12000;       // optional per-peer 12 Mbit/s payload cap
Sharing := TLdSharing.Create(O);
Sharing.Start;
```

All optional settings above can be omitted. `IncludeCursor` stays enabled by
default. `SeparateCursor` and `Adaptive` default to false. Keep the existing
consent and clipboard calls. One peer can control the desktop at a time.
The host can change the FPS ceiling, adaptation, rate/age limits, region
concurrency and video policy at runtime by editing a copy of `Sharing.Options`
and passing it to `Sharing.Configure`. Changes to quality, geometry, codec
planning mode or thread count start a new video epoch. Cursor policy, native
backend, tile size and `AsyncCapture`/`AsyncEncoding` are initial-only.

## Native capture engine

Use `TLdSharing.Create` with no arguments for the default native backend.
For advanced use, read/modify/assign `Sharing.NativeCaptureOptions` before
Start; set `SetNativeCaptureRate` or `SetNativeCaptureSize` at runtime.
The producer may run at a different cadence from preview and client video.
`CaptureInfo` exposes metadata (including per-producer counters) without
retaining pixels. See [Capture engine](CAPTURE_ENGINE.md) for native source
pinning, ROI, acquisition versus publication cadence, process isolation,
security, and metric definitions.

## Owner loop or independent session loop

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

Windows, Linux and macOS native services use the desktop worker. Each owner Step
polls the guard once. A decision at least 100 ms old requests one asynchronous
refresh, with duplicate requests coalesced. Pending decisions cannot authorize
publication. A pending refresh has a five-second failure limit. Native checks
around each capture and input operation remain on the worker. While a guard
refresh is pending, ordered transport-only feedback and probes can continue;
the first message requiring a current decision is deferred in FIFO order.
A host-supplied synchronous guard, startup, admission, selection/resizing,
native input, transport sends, audit and teardown can still block.

`AsyncCapture` defaults to true. A native source exposing `ILdCaptureDrive`
runs on its own phase deadlines, with at most one latest completed sample.
It replaces obsolete unpublished samples, not already admitted wire frames.
It captures while at least one authorized video subscriber or a local preview
needs it, even when peer windows temporarily fill. The session takes the
newest sample only when a consumer is due; a skipped damage base falls back
to full comparison. Zero demand, pause without preview, suspension and epoch
changes invalidate references; native generation/layout changes do not force a producer restart. Native capture/guard work remains
on the same native thread. For a custom or synchronous backend without that
interface, the request-based cadence remains available. `AsyncCapture=False`
also restores request-driven native capture. The actual active mode is in
`StreamInfo.AsyncCapture`.

`AsyncEncoding=True` (default) similarly moves tile scanning, planning and
JPEG work off the session loop. At most one job is active, one newest raw job
waits and one newest result is retained. The encoder and cache have one owner.
A result is admitted only if its epoch, peer reference, subscription and queue
budget still match. No raw job is queued for an indefinitely blocked peer.
`AsyncEncoding=False` is a diagnostic synchronous fallback.

### Independent sessions with a GUI

The existing manual Step API remains supported. To remove network and protocol
work from an LCL timer, use `lazdesk.session.loop` and `lazdesk.presentation`.
A `TLdSessionLoop` takes ownership of an unstarted sharing or disconnected
viewer and calls Step on a background owner. Its default polling wait is
2 ms (OS scheduling granularity applies); `Wake` can be called from incoming
data callbacks. The facade must not be used directly from other threads.
All setup and operations are serialized with typed `Invoke` callbacks.

For example, assuming a form has fields `SharingLoop, ViewerLoop:
TLdSessionLoop`, `Mailbox: TLdPresentationMailbox`, `MailboxRef:
ILdFrameSink`, `GuiSink: ILdFrameSink`, and the usual connections/tokens:

```pascal
procedure TForm1.StartSharing(S: TLdSharing);
begin
  S.Start;
  S.AddPeer(ServerConnection, Token, VerifiedIdentity);
end;

procedure TForm1.StartViewing(V: TLdViewer);
begin
  V.Connect(ViewerConnection, Token);
end;

// GUI initialization (the connections must support transfer to this owner):
SharingLoop := TLdSessionLoop.Create(TLdSharing.Create(O));
SharingLoop.Invoke(@StartSharing);
Mailbox := TLdPresentationMailbox.Create;
MailboxRef := Mailbox;  // strong interface reference while GUI uses the mailbox
ViewerLoop := TLdSessionLoop.Create(TLdViewer.Create(MailboxRef));
ViewerLoop.Invoke(@StartViewing);

// GUI timer or display callback; no Step or network calls here:
Mailbox.PresentTo(GuiSink);  // GuiSink is the clearable LCL renderer

// Shutdown: stop external callbacks/timer first, then free the loops;
// finally release the GUI sink and mailbox reference.
```

`Invoke` waits for the command to finish (including a native or transport
operation); do not synchronize back to the waiting GUI or use raw facade
pointers outside callbacks. Read metric snapshots in short callbacks. The
session loop is not a replacement for thread-safe connection ownership:
validate the particular mORMot tunnel adapter, or transfer an appropriate
connection to `BufferConnection` to isolate blocking I/O. Never use a raw
LCL sink on a background session thread. Existing `TLdRemoteView` instances
continue to use their owner-thread Step integration; the mailbox uses a
separate renderer and is not an implicit migration of that widget.

The mailbox retains one latest immutable image, cursor and invalidation
generation. A slow GUI does not hold a lock while rendering and cannot
prevent composition ACKs. Epoch-clearing is delivered on the GUI's next
presentation call; a renderer racing an invalidation clears afterward and
does not confirm the stale frame. A blocked GUI cannot physically repaint a
revocation until it runs. The presentation confirmation means renderer
acceptance, not physical scanout.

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
connection. Rebuild the choices on a new host. These are local view filters in
the default differential mode. In independent-display mode, use the separate
`Viewer.SubscribeDisplays` API to additionally reduce future delivery. A
keyboard grant still operates on the native desktop. Use the host monitor selection
to limit what leaves the machine. F11 is forwarded as usual unless reserved
locally by the view.

With a separate cursor, the host sends a shape and then position-only
updates when possible. The cursor is sampled with capture and projected
through crop and resize. After the first composition ACK, movement alone can
update the overlay without a new JPEG. The LCL sink implements
`ILdCursorSink`. Other sinks can read `Viewer.RemoteCursor`. By default
`Viewer.HideCursorDuringControl` hides the remote overlay for the controller
and leaves it visible to observers. An embedded cursor cannot be removed
from pixels. If a shape exceeds the transport's maximum message size the
overlay is hidden for that peer.

## Video policy

### Frame window and latency

`TLdOptions.MaxFramesInFlight` defaults to 3 and accepts 1 through 16.
Each viewer has its own window. A value of 1 restores the old scheduling
rule for comparisons. For a 60 FPS target and 50–150 ms composition ACKs, try 6–10 and compare
measured queue age and throughput. A 150 ms ACK needs about nine concurrent
frames to sustain 60 FPS if the other stages and link can keep up. A larger
window can increase delay; it is not a target backlog. Manual sessions must
call both Step methods frequently.

```pascal
O := Sharing.Options;
O.MaxFramesInFlight := 3;
Sharing.Options := O;
Peers := Sharing.Peers;
for P in Peers do
  WriteLn(P.ID, ' pending ', P.FramesInFlight, ' retained ', P.BufferedVideoBytes,
    ' B, awaiting progress ', P.InFlightBytes, ' B');
```

The window is a ceiling. Each peer also has a queue limit in time: once a
first large image has been acknowledged, the host knows the rate at which this
viewer absorbs video, and admits the next image only when the bodies ahead of
it need less than 40 ms to leave. Three large images no longer wait one behind
the other on a slow link, small updates still use the whole window, and a long
round trip alone does not reduce it. `P.DeliveryKbps` is the measured rate (0:
not yet known), `P.QueueDelayMs` the estimated wait and `P.EffectiveWindow` the
number of bodies currently allowed.

Declare `O: TLdOptions`, `Peers: TLdPeers` and `P: TLdPeerInfo`. Lowering the
limit stops new admission until prior work drains. The viewer reports the
effective window in `Viewer.StreamInfo.MaxFramesInFlight`. During a shrink
this can temporarily exceed the new setting. `Viewer.PendingVideoFrames`
counts complete bodies waiting for or undergoing decode. Poll these values
on the owning thread.

- Each peer can start the next image when the previous image has been
  completely submitted to the transport and capacity is available. The host
  stops submitting new encoding jobs when all windows are blocked. Native
  continuous capture can retain its latest sample; independent preview,
  control, permission checks and session handling continue.
- The server retains at most 16 MiB of compressed video bodies per peer.
  The viewer bounds pending compressed input including partial assembly
  by the same budget. These limits exclude decoded surfaces and transport
  queues. Outstanding fragment payload across the peer is capped at three
  chunks of at most 512 KiB each.
- `LastScheduledSequence` is the latest admitted body. `LastAckSequence`
  is the composed reference. `LastPresentedSequence` is the separately
  confirmed input reference. `WaitingAck` means at
  least one body is outstanding. It can be true with zero `InFlightBytes`
  once the receiver has acknowledged all fragments.
- An ordered delta can reference an earlier unacknowledged body. An invalid
  decode failure produces a NACK and invalidates the compositor. A
  synchronous sink failure closes the connection rather than falsely
  confirming presentation. Dependent deltas are rejected in order. The sender drains
  the failed chain and resumes from a full JPEG. A queued full JPEG can
  restore the base immediately. Out-of-order frame ACKs close that peer.
- Epoch changes cancel queued and active work. Late feedback for retired
  sequences cannot revive an earlier image or input reference. Pause,
  suspension, revocation and changed desktop selection still clear pixels.

### Diagnosing transient black images on Windows

When separate cursor mode is requested, a change in DXGI pointer embedding
used to reset the whole session image. In older logs look for
`desktop.change` with `native cursor mode changed`. The current code updates
cursor state and checks tile pixels again while preserving the authorized
image and control. Track changes in `Sharing.Metrics.CursorModeChanges`.
If `SeparateCursor` is disabled, this transition does not explain the symptom.

Check `Viewer.Epoch`, `Viewer.StreamState` and the audit log first. A new
desktop epoch clears the display while a fresh authorized picture arrives.
A rising `Viewer.Metrics.NackedFrames` points to decode or sink failure.
If both are stable, compare the same source and viewport in a local preview
and the viewer, then repeat with the GDI backend. DXGI can also mask protected
content. Do not retain earlier pixels across an access loss or try to
replace black regions with previous desktop contents.

### Encoding and feedback

- A dedicated decoder drains the bounded ordered compressed FIFO without
  waiting for the owner to submit each next frame. The pooled compositor owns
  a private canonical surface and up to two reusable snapshot buffers. Delta
  validation reads metadata without taking a redundant pixel snapshot. If
  readers retain both slots, a private immutable copy is used, not a blocking
  wait. Intermediate results retain ordered ACK/NACK metadata, but only the
  newest pixel snapshot. If a render skips a delta base, it gets a full
  snapshot instead of incomplete dirty rectangles.
- `mkFrameAck` means successful **composition**, before the GUI sink.
  `mkFramePresented` confirms the latest actually accepted presentation.
  The host validates it against a bounded history (256) of its own admitted,
  acknowledged sequences in the current epoch; input uses only that
  confirmed sequence and existing exclusive consent. An ordered NACK clears
  this history and held input. The viewer queues mandatory fragment credits,
  ACK/NACK and presentation feedback in a bounded retry FIFO when its
  transport reports backpressure; input cannot overtake the feedback.
- `JpegThreads` includes the planner thread and region workers (1–8, zero
  selects one). The default complete frame is still a single JPEG. With
  `ParallelFullFrames=True`, a complete refresh is encoded as independently
  decodable, MCU-aligned horizontal JPEG strips in parallel (`mkFrameSet`).
  They must exactly cover the surface with no overlap. If the set exceeds
  its serialized bound or cannot encode, the planner falls back to one JPEG.
  This changes the complete-frame representation, not the renderer geometry.
- One or several displays follow the same tile strategy. The surface is split
  into disjoint display and gap areas (a single one for one display, an opaque
  or an overlapping layout). Dense adjacent changes are coalesced within each
  area, sparse tiles are combined within 128 patches and the byte limit. Only
  what a viewer lacks is encoded, when it needs it, then shared with others.
- With `ldpEstimated`, changes covering `DeltaEstimatePercent` of the surface go
  directly to a complete image. So does, for eight images, an area which has
  just proved as large as the complete image, as when a page scrolls.
  `ldpEstimated` uses the last real serialized complete image size,
  multiplied by `DeltaEstimatePercent` (default 80%). A delta below that
  threshold avoids producing a full image just for comparison. A forced
  baseline, missing estimate or larger candidate encodes the complete image,
  recalibrates the estimate and keeps the smaller of the two. If the full image is already available for
  another peer, use the exact comparison at no additional cost. Setting
  `ldpExact` always compares the two actual serialized bodies;
  `ldpFullOnly` (or `EnableDelta=False`) disables tile deltas.
  Estimated savings are not actual measured bandwidth savings; they have
  their own counters. The estimate resets with epoch/quality changes and can
  be wrong on rapidly changing content. Use the exact policy for validation.
- DXGI damage and move destinations constrain comparisons only when their
  base matches the last processed sample. Dropped samples safely fall back
  to pixel comparison.
- With `ScrollCopy` (the default), a vertical scroll is found by comparing
  pixels, whatever the capture backend. The viewer copies the rows it already
  shows and receives only what appeared or did not follow, such as a scroll
  bar or an embedded cursor. Copied rows are verified byte by byte. One
  distance is searched per image; horizontal scrolling, dragged windows and
  resampled content use ordinary regions. The copy starts from the image just
  before the scroll: a viewer showing an older one gets an ordinary update.

### Per-peer pacing and freshness

`VideoKbps` is an optional per-peer token-bucket limit on video-fragment
payload bytes (decimal kbit/s), not on total TLS/WebSocket/tunnel traffic.
Zero disables the cap. A burst is bounded to at most one configured chunk
or 100 ms of budget; chunks become smaller at low rates. Shared feedback
credits and retained bodies still have hard bounds. `MaxVideoAgeMs` targets
250 ms by default. Obsolete raw work can be replaced; an encoded result or
entirely unsent tail can be skipped if a newer sample exists and the peer
has received recent video. A slow codec or first/recovery image must still
make progress. Never discard arbitrary deltas with a wire dependency or
partly transmitted TCP data. A very low cap may need reduced resolution or
JPEG quality to fit the existing 15-second transfer/assembly timeouts.

`Adaptive=True` adds the common FPS regulation. The queue limit described above
applies to each peer with or without it. Neither is an automatic quality or
resolution controller. The underlying WebSocket is ordered reliable TCP:
head-of-line blocking, native capture limits, JPEG CPU and network capacity
still prevent a guaranteed 60 FPS.

### Independent-display JPEG mode (optional)

```pascal
O.IndependentDisplays := True;
O.Monitor := -1;
O.FPS := 60;
O.DisplayFPS[1] := 60;
O.DisplayFPS[2] := 15;
O.DisplayFPS[3] := 5;
// zero inherits the effective common FPS ceiling
// Viewer, after receiving its layout:
L := Viewer.Layout;
Viewer.SubscribeDisplays([L.Items[0].Id, L.Items[2].Id]);
// Viewer.SubscribeDisplays([]);  // stop updates
// Viewer.SubscribeAllDisplays;   // resume all
```

A valid non-overlapping transmitted layout enables independent absolute
display JPEG batches (`mkDisplayFrame`). The encoder processes the union of
due peer subscriptions in parallel and reuses the encodings across peers.
Each display has its own update cadence and the receiver updates that
rectangle without a delta dependency on other displays. A new compositor
starts black; areas not refreshed retain their last authorized pixels.
If a batch exceeds the body limit, a fitting oldest-due prefix is sent
and other displays remain due. A single oversized display still fails the
bounded transfer. Opaque/overlapping layouts fall back to the default
strategy; check `StreamInfo.IndependentDisplays`.

Subscriptions are by display ID for the current desktop epoch; they are
delivery preferences, **not access grants**. Already admitted frames cannot
be recalled. Use local view filtering to hide previously received screens;
the native sharing selection is the security boundary. Epoch changes reset
subscriptions to all displays; reapply preferences when layout changes.
Selecting no displays revokes control for that peer. The shared capture
and geometry remain common, as do JPEG quality and maximum selection size.
Absolute JPEG updates may cost more bandwidth on a mostly static desktop
than the default estimated-delta mode. Both modes use one ordered transport;
this is not independent TCP channels or separate physical capture devices.

## RTT and throughput

Import `lazdesk.metrics`. Read the snapshots on the thread that calls
`Step`, after it returns. A UI can refresh once per second. A read neither
resets a counter nor sends a probe. If the UI runs on another thread, pass
it a copy made by the session owner.

```pascal
var
  N: TLdNetworkMetrics;
  Peers: TLdPeers;
  P: TLdPeerInfo;
begin
  N := Viewer.NetworkMetrics;
  if N.RoundTripTime.Count > 0 then
    WriteLn('RTT ', N.RoundTripTime.LastMs, ' ms, mean ',
      MeanMs(N.RoundTripTime):0:1, ' ms, P95 upper bound ',
      PercentileUpperMs(N.RoundTripTime,95), ' ms, age ', N.LastRttAgeMs, ' ms');
  if N.RateIntervalMs > 0 then
    WriteLn('RX ', N.ReceiveMbps:0:3, ' TX ', N.SendMbps:0:3,
      ' video RX ', N.VideoReceiveMbps:0:3, ' Mbit/s, ', N.VideoFPS:0:1, ' fps');

  // On the host, read aggregate traffic and then individual connections.
  N := Sharing.NetworkMetrics;
  if N.RateIntervalMs > 0 then
    WriteLn('Total TX ', N.SendMbps:0:3, ' video TX ', N.VideoSendMbps:0:3, ' Mbit/s');
  Peers := Sharing.Peers;
  for P in Peers do
    if P.NetworkMetrics.RoundTripTime.Count > 0 then
      WriteLn('Peer ', P.ID, ' RTT ', P.NetworkMetrics.RoundTripTime.LastMs,
        ' ms, bytes awaiting progress ', P.InFlightBytes);
end;
```

| Measurement | Scope |
|---|---|
| `RoundTripTime` | Each end sends its own correlated ping after authentication and every 2 s when no probe is pending. Local monotonic time includes both Step loops, queues and any tunnel. No clock synchronization is needed. A count of zero means no result yet. A measured 0 ms is possible. |
| `PingsSent`, `PingsPending`, `PingTimeouts`, `LastRttAgeMs` | A probe expires at 5 s. A late or duplicate reply cannot update the histogram. Timeouts measure missing replies including scheduling delays. They cannot establish packet loss. Keep stepping during pause and suspension. |
| `ReceivedBytes`, `SentBytes` | Whole LazDesk messages received or accepted by the transport, including envelopes, fragments, controls, probes and acknowledgements. WebSocket, mORMot tunnel, TLS, IP and retransmission costs are outside these counters. An accepted send can still be queued. |
| `VideoReceivedBytes`, `VideoSentBytes` | Subset of the above. Serialized JPEG frame, delta, parallel full-set and display bodies including their metadata. Each valid fragment contributes its payload once, excluding the 8-byte envelope and 17-byte fragment header. Partial transfers consume bytes even if cancelled. Separate cursor messages count only in total traffic. |
| `VideoFrames`, `VideoFPS` | Complete bodies sent on the host or assembled on the viewer before decoding. The host counts one transfer per destination. Use `Viewer.Metrics.PresentedFrames` for actual sink acceptance. |

`Step` closes a window after at least 1 s using actual elapsed milliseconds.
`RateIntervalMs = 0` means the rates are unavailable. Idle windows report zero.
Rates are available in bytes/s as `ReceiveBytesPerSecond`, `SendBytesPerSecond`,
`VideoReceiveBytesPerSecond` and `VideoSendBytesPerSecond`. The corresponding
`Mbps` methods use 1,000,000 bits/s. The video rate is already included in
the session rate. Endpoints and peers can have different window boundaries.

A new viewer connection, sharing start or peer admission starts its own series.
`ResetMetrics` also clears network samples and cancels pending probes locally.
After disconnect, totals remain available and current rates clear. Sharing
retains departed peers in its totals. Its RTT histogram pools all replies,
so its last RTT belongs to the most recent responder. Use the peer ID for
per-connection diagnostics.

For latency diagnosis compare a peer's RTT with `P.Metrics.AckTime`,
`P.InFlightBytes`, and the viewer's assembly, decode and presentation times.
A frame ACK includes delivery and composition, not GUI presentation. The probe and the frame can
encounter different queue delays. Subtracting these measurements does not
isolate decoding time. Check `StepInterval` on both endpoints as well.
See [memory_session](../examples/memory_session.lpr) for a runnable example.

## What to inspect

| Owner-thread snapshot | Interpretation |
|---|---|
| `Sharing.CaptureBackend`, `Sharing.DesktopAccess.BackendFallback` | Actual capture engine and reason for fallback. In auto mode a missing bridge, unavailable API or failed duplication can select GDI. Force `dxgi` to investigate without fallback |
| `Sharing.DesktopAccess`, `Sharing.WorkerMetrics` | Last decision, native timestamp and diagnostics, pending capture, guard polls, `CaptureInterval`, `SupersededCaptures` and worker-side timings |
| `Sharing.Options`, `Sharing.StreamInfo`, `Viewer.StreamInfo` | Requested settings and effective stream settings. Check `Available` first. `EffectiveFPS` is a limit, not measured output |
| `Sharing.Peers`, `Sharing.ControllerID` | Peer ID, permissions, consent, epoch, last activity, acknowledged and presented sequences, `EffectiveWindow`, `QueueDelayMs`, `DeliveryKbps`, subscription mask, retained bytes, `RateLimited`, `StaleDrops`, transfer and ACK timings |
| `Sharing.Metrics` | Capture/request/poll intervals; `EncoderQueueTime`, `EncoderWorkTime`, `EncodingJobs`, `SupersededEncodingJobs`, `CancelledEncodingJobs`, `DeltaPlanTime`, `EncodeTime`, `FullSizeEstimate`, `AvoidedFullEncodes`, actual `DeltaBytesSaved` vs `EstimatedDeltaBytesSaved`, `StaleVideoDrops`, `ParallelFullFrames`, `DisplayFrames` |
| `Sharing.TileMetrics` | `PartitionGroups` (includes uncovered regions; 1 = single area), `GridTiles`, `GroupedRegionsEncoded`, `GroupedRegionsReused`, `DeltaCandidates`, `DenseFallbacks` (area too large), `FullFallbacks` (too many bytes), `ScrolledImages`, encoded/skipped tiles and retained bytes |
| `Viewer.Metrics`, `Viewer.DecodePending`, `Viewer.DisplayedSequence` | `AppliedFrames` (composition), `CoalescedFrames` (worker presentation skips), `SubmittedFrames` (sink handoff), `PresentedFrames` (renderer acceptance), `PresentationLagTime` (composition ACK to confirmation on viewer), `FeedbackRetries`, assembly/decode times and sequence |

Subtract two snapshots of `Viewer.Metrics.PresentedFrames` and divide by
elapsed seconds for useful renderer FPS. Compare with `AppliedFrames` and
`NetworkMetrics.VideoFPS` to identify composition or GUI bottlenecks. Native
continuous capture uses worker-side capture cadence rather than request
counts; the latter describe the manual driver. Worker and cache counters have their own
lifetimes. `ResetMetrics` resets the facade and peer counters. See
[Validation](VALIDATION.md) for precise timing boundaries.

## Earlier local measurements (single frame in flight)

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

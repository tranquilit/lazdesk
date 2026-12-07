# Component reference

58 units in this release. Each page contains a concise contract, examples, compatibility/risk notes and exact declarations extracted from the source. Direct implementation status/exception evidence is supplemental, not an exhaustive call graph. [Source manifest](../assets/source-manifest.json).

## SDK and scheduling

- [Sharing facade](sharing.md)
- [SDK configuration](settings.md)
- [Viewer facade](viewer.md)
- [Capture scheduler](scheduler.md)
- [Capture feed](capture.feed.md)
- [Capture selection](capture.selection.md)
- [Independent display capture set](capture.displays.md)
- [Buffered transport](transport.buffered.md)

## Core and capture

- [Core — types, status and geometry](core.md) — `lazdesk.core`
- [Capture — source contracts and factories](capture.md) — `lazdesk.capture`
- [Threaded standalone capture](capture.worker.md) — `lazdesk.capture.worker`
- [Desktop context, guard and revision](desktop.md) — `lazdesk.desktop`
- [Desktop services worker](desktop.worker.md) — `lazdesk.desktop.worker`
- [Native capture, input, cursor and clipboard](platform.native.md) — `lazdesk.platform.native`

## Media and pipelines

- [Image processing and damage detection](processing.md) — `lazdesk.processing`
- [Codec contracts, RAW and RLE](codec.md) — `lazdesk.codec`
- [JPEG — Pascal and TurboJPEG](codec.jpeg.md) — `lazdesk.codec.jpeg`
- [H.264 — optional native bridge](codec.h264.md) — `lazdesk.codec.h264`
- [Differential updates](delta.md) — `lazdesk.delta`
- [Versioned tile cache](tiles.md) — `lazdesk.tiles`
- [Compositor — decoded reconstruction](compositor.md) — `lazdesk.compositor`
- [Reusable immutable surfaces](surface.pool.md) — `lazdesk.surface.pool`
- [Pipelines and branch sinks](pipeline.md) — `lazdesk.pipeline`
- [Pipeline worker](worker.md) — `lazdesk.worker`
- [Adaptive rate policy](flow.md) — `lazdesk.flow`
- [Asynchronous media jobs](video.worker.md) — `lazdesk.video.worker`
- [Bounded logical video fragmentation](video.fragments.md) — `lazdesk.video.fragments`
- [Timing counters](metrics.md) — `lazdesk.metrics`

## Presentation and input

- [Deferred presentation queue](presentation.md) — `lazdesk.presentation`
- [LCL renderer and shared viewports](renderer.lcl.md) — `lazdesk.renderer.lcl`
- [Windows persistent DIB](renderer.windows.md) — `lazdesk.renderer.windows`
- [PPM image output](renderer.ppm.md) — `lazdesk.renderer.ppm`
- [Cursor snapshots and compositing](cursor.md) — `lazdesk.cursor`
- [Input events, Unicode and AltGr](input.md) — `lazdesk.input`
- [Shared physical input arbiter](input.shared.md) — `lazdesk.input.shared`
- [Clipboard (text only)](clipboard.md) — `lazdesk.clipboard`
- [Clipboard synchronization](clipboard.sync.md) — `lazdesk.clipboard.sync`

## Network and security

- [Transport and bounded mailboxes](transport.md) — `lazdesk.transport`
- [In-process memory transport](transport.memory.md) — `lazdesk.transport.memory`
- [WebSocket client and listener](transport.websocket.md) — `lazdesk.transport.websocket`
- [Host-owned OpenDirect transport](transport.direct.md) — `lazdesk.transport.direct`
- [Demonstration rendezvous relay](tunnel.relay.md) — `lazdesk.tunnel.relay`
- [WebSocket tunnel rendezvous](tunnel.websocket.md) — `lazdesk.tunnel.websocket`
- [Authentication, authorization and protection contracts](security.md) — `lazdesk.security`
- [AES-GCM storage protection and random tokens](security.mormot.md) — `lazdesk.security.mormot`
- [Protocol envelope v9](protocol.md) — `lazdesk.protocol`
- [Portable little-endian serialization](serialization.md) — `lazdesk.serialization`
- [Remote sessions — server and client](session.md) — `lazdesk.session`

## Recording

- [LDREC writer, reader and playback](recording.md) — `lazdesk.recording`
- [Record an authorized capture](recording.capture.md) — `lazdesk.recording.capture`
- [Remote session recording](recording.session.md) — `lazdesk.recording.session`
- [Event timeline and track classification](recording.timeline.md) — `lazdesk.recording.timeline`

## Convenience

- [Runtime registration aggregator](runtime.md) — `lazdesk.runtime`
- [Full library aggregator](full.md) — `lazdesk.full`

New units: [capture feed](capture.feed.md), [capture selection](capture.selection.md), [sharing facade](sharing.md).

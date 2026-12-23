# Minimal engine

The public path is two owner-thread objects: `TLdSharing` and `TLdViewer`.
`TLdOptions` is a single configuration record. The previous feed, scheduler,
public pipeline, per-peer server/client facade and SDK compatibility units are
not carried forward. Existing native code, codecs, compositor, serializer and
transport primitives are reused where applicable.

```text
native source --> selected/resized immutable frame --> common JPEG/tile cache
                 |                                  |
                 +--> local preview                 +--> per-peer logical transport
                                                               |
                                               decode/composite --> frame sink
                                                               |
                                           normalized input <-- viewer consent

assisted host: permission decisions + attempted input + results --> JSONL audit
```

One physical acquisition services due consumers. A shared selection and common
quality avoid per-peer encoding configurations. Preview size and cadence can be
independent. Native capture can run autonomously with a one-sample mailbox;
request-driven capture remains supported. A dedicated planner owns the JPEG
encoder and tile cache, with at most one active job and a replaceable latest
pending job/result. The owner admits only results with compatible epoch,
peer reference, subscription and budget. See [Streaming](STREAMING.md) for
configuration and the optional background `TLdSessionLoop`.

The per-peer video queue uses ordered composition ACKs. Independent presentation
confirmation binds input to a sequence from the current epoch that the host
actually admitted and the receiver composed. The decoder drains its FIFO
without the GUI; it coalesces presentation snapshots, with full refresh when
a sink has missed a dirty-region base. The pooled compositor retains private
canonical storage and reusable immutable snapshots. A presentation mailbox
decouples the GUI from the session owner.

The default differential policy compares against an estimate of the last
actual complete JPEG (recalibrated at baselines), with exact comparison and
full-only policies available. Display-aligned versioned tile history and the
fixed tile grid are retained. Optional parallel full refresh uses a set of
independent horizontal JPEG strips. Optional independent-display mode uses
absolute per-display JPEGs, per-display cadence and per-peer subscriptions
within one logical ordered connection. The CPU path still captures one
authorized desktop and crops it; there is no GPU encoder. Subscriptions are
delivery preferences, not authorization.

The wire envelope is version **16**, WebSocket subprotocol `lazdesk-16`,
route `/lazdesk`. Rebuild both endpoints. In addition to protocol 14 messages,
`mkFramePresented` confirms renderer acceptance, `mkFrameSet` represents a
complete partition of JPEG regions, `mkDisplayFrame` carries absolute
display rectangles, and `mkDisplaySubscription` selects delivery IDs for an
epoch. For the two absolute body types, the delta-shaped serialization has a
zero base; ordinary deltas still strictly require a nonzero base. Complete
sets must cover the entire surface exactly and display patches must match
distinct authorized display bounds. `mkMoveDelta` is a delta body, possibly
without patches, followed by 1–128 ordered moves (count, then target x, y, w, h
and source x, y, all u32). The viewer copies those rectangles inside its base
image before applying the patches; both rectangles must fit the surface and
their total area cannot exceed it. The stream state has a 22-byte body:
status, flags, FPS, effective FPS, quality, threads, tile size (u32), window,
delta policy, estimate percentage, video kbps (u32), max age (u32), reserved
byte. Window limits are 1–16 logical bodies, 16 MiB retained compressed bytes
per peer, and at most three fragment-sized credits. Feedback retry and
presentation histories are bounded. Older versions are rejected.

Protocol 13 introduced the probes that replace periodic empty heartbeats with authenticated
`mkPing` and `mkPong` messages. Each body contains one nonzero 64-bit ID in
the same encoding as `PackAck`. The responder echoes it unchanged. Empty
`mkHeartbeat` remains valid. An unavailable send slot skips the optional
probe or response. The relay transports logical OpenDirect channels, not video semantics.
Direct WebSocket channels require TLS by default. An explicit local test-only
channel policy admits cleartext without changing the consent model; the audit
records this exception.

### Sharing lifecycle

`TLdSharing.Status` is the single lifecycle state, not the last `TLdStatus`
returned by `Step`. Its zero-initialized state is `lssCreated`. Only `Start`
can transition from Created through `lssStarting` to `lssRunning`. Running
and `lssPaused` accept `Step` and live configuration; the paused state permits
local preview and protocol housekeeping, but no remote video or input/clipboard
operations. Pause and Resume invalidate the video epoch and revoke control.
Both are idempotent in their target state and rejected in other inactive states.
An automatically detected interruption enters `lssSuspended`. Keep stepping
until the desktop is verified again or a terminal failure is returned.
[Streaming](STREAMING.md) covers the worker, recovery and wire changes.
`ClientCount` is independent of the lifecycle.

Every shutdown passes through `lssStopping`, then `lssStopped` for local Stop,
`lssRevoked` for authorization loss processed by Step, or `lssFailed` for a
startup/fatal capture or processing failure, or a detected shutdown failure.
The terminal status is not overwritten by later Stop calls. Stop before Start
is terminal too. A failed Start attempts cleanup and re-raises the original
exception. A failed adapter shutdown is not a guarantee of native resource
release. The original operation result from Step remains separate from the
terminal status; a shutdown error can therefore produce Failed even after a
capture result of Denied.

The owner thread alone mutates state. Status is an atomic snapshot using the
FPC RTL Interlocked functions, following the existing buffered transport pattern
without a new mORMot2 dependency in LazDeskCore. Only Status and a retained
`ILdDesktopRevocation` latch may be used from other threads while the facade's
lifetime is guaranteed. Status does not make the other public methods, including
Start, Stop, LastError or ClientCount, thread-safe. It does not synchronously
check OS permissions. A latched revocation prevents new worker publication independently of owner
Step. The next owner Step still coordinates remote teardown; a blocked native
call can delay native resource release. Callbacks must not mutate or
free the facade. `fBusy` is a separate owner-thread reentrancy guard.

`Stop` marks the context revoked and closes all known transport queues before
joining/cleanup. It cannot recall data accepted by a native or external adapter.
A host notification sets the shared revocation latch; native workers observe it
without owner Step, and the next owner Step clears remote sessions.
Native guard checks are retained. The X11 guard is an internal Free Pascal unit
that dynamically binds system logind, not a LazDesk bridge. Wayland keeps
its existing C bridge. The security model is not a sandbox: the helper
can interact with the full desktop when keyboard/mouse are granted.

File video is an optional stream source/destination (`extensions/video`), not
an `ILdTransport` simulating authentication and ACK. The mandatory audit is an
independent local log. Playback must never inject recorded input. The supplied
video file example records synthetic frames and reads them using reused codecs;
seamless live-video recording through the new facade is deliberately not included.

## Style

Use Free Pascal / ObjFPC, two-space indentation and English `///` declaration
contracts inspired by mORMot2. Explain invariants rather than restating code.
Avoid adding interfaces or configuration knobs for an optimization unless an
external consumer genuinely requires them. Native units retain their platform
style. The old Pascal maintenance utilities are not part of the new API contract.

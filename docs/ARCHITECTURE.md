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
quality avoid per-peer encoding configurations. Preview size and cadence can
be independent. One current tile cache records the newest encoding/version of
each changed region; a peer ACK determines its own baseline. Full images start
or repair sessions, and a 10 s keyframe target bounds recovery. A cache miss or
oversize delta falls back to a full image. The tile size stays fixed. A dense change or
too many patches starts a fresh baseline. The serialized delta must be smaller
than the shared complete JPEG. Only one logical frame is in flight per
peer; a three-fragment credit window prevents flooding. Each peer has a timeout.
There is no GPU/multisurface planner; the CPU path captures the authorized source
and crops it. It may still scan an entire frame to find changed tiles.

The authorized layout is projected into the transmitted pixel surface after
selection and resize. Display IDs, labels and native dimensions describe only
pixels actually shared. A layout/identity change advances the epoch. Multiple
LCL windows resolve their viewport by ID against the current layout and share
one decoded surface; they do not subscribe to separate streams. Protocol v12
keeps input reset separate from consent withdrawal. The host logs reset requests
and their outcome, and revokes control on reset failure.

The wire envelope is version **12**, WebSocket subprotocol `lazdesk-12`,
route `/lazdesk`; both endpoints must use the new source. Authentication,
permission state, desktop epoch/layout, stream state/settings, cursor, independent JPEG or delta, progress/ACK,
input/control, heartbeat and closure are the used messages. Clipboard, text and
shortcut operations are optional extensions. The video body has a 16 MiB ceiling;
messages, dimensions, tile counts, queues and timeouts are bounded. Older unused
message IDs may remain reserved in the serializer. No backward compatibility is
promised. The relay transports logical OpenDirect channels, not video semantics.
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
check OS permissions. A latched revocation is processed by the next owner Step;
a blocked native call can delay this transition. Callbacks must not mutate or
free the facade. `fBusy` is a separate owner-thread reentrancy guard.

`Stop` marks the context revoked and closes all known transport queues before
joining/cleanup. It cannot recall data accepted by a native or external adapter.
A host notification sets the revocation latch; the next owner Step acts on it.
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

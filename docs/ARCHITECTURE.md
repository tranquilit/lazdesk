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
oversize delta falls back to a full image. The requested tile size can increase
to remain under the patch count limit. Only one logical frame is in flight per
peer; a three-fragment credit window prevents flooding. Each peer has a timeout.
There is no GPU/multisurface planner; the CPU path captures the authorized source
and crops it. It may still scan an entire frame to find changed tiles.

The authorized layout is projected into the transmitted pixel surface after
selection and resize. Display IDs, labels and native dimensions describe only
pixels actually shared. A layout/identity change advances the epoch. Multiple
LCL windows resolve their viewport by ID against the current layout and share
one decoded surface; they do not subscribe to separate streams. Protocol v11
also separates input reset from consent withdrawal. The host logs reset requests
and their outcome, and revokes control on reset failure.

The wire envelope is version **11**, WebSocket subprotocol `lazdesk-11`,
route `/lazdesk`; both endpoints must use the new source. Authentication,
permission state, desktop epoch/layout, independent JPEG or delta, progress/ACK,
input/control, heartbeat and closure are the used messages. Clipboard, text and
shortcut operations are optional extensions. The video body has a 16 MiB ceiling;
messages, dimensions, tile counts, queues and timeouts are bounded. Older unused
message IDs may remain reserved in the serializer. No backward compatibility is
promised. The relay transports logical OpenDirect channels, not video semantics.
Direct WebSocket channels require TLS by default. An explicit local test-only
channel policy admits cleartext without changing the consent model; the audit
records this exception.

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

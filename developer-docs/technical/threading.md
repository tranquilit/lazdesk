# Ownership, threading and status handling

| Object / resource | Owner / concurrency |
|---|---|
| Native desktop/capture/input/clipboard/cursor | Create, call and destroy on owning thread; context authorization stays tied to capture |
| RemoteServer, ServerSession, RemoteClient | Single application owner thread; keep servicing queues during idle video |
| ILdMailbox / transport callbacks | Bounded synchronized FIFO; callbacks must not call LCL or session methods directly |
| Pipeline | Synchronous by default; `TLdPipelineWorker` owns factory-created pipeline on worker |
| Threaded standalone capture | Owns one capture on worker; no guard/input/cursor proxy |
| Desktop services worker | Factory creates capture/guard/input/cursor/clipboard on one worker; owner RPC can block |
| Async session recorder | Exclusive worker writer/encoder, bounded FIFO; immutable snapshots; Finish drains and joins |
| Encode/decode workers | Single outstanding immutable job; no concurrent calls to same codec/detector |
| TLdPresentationQueue | Owner thread; drain on LCL thread; not general cross-thread mailbox |
| TLdView, native DIB rendering | Main GUI thread; view owned by form |
| Recording writer, reader, playback, timeline | Synchronous owner-thread objects; shared reader position cannot be used concurrently |
| Factories | Registration during startup only |

Interfaces are reference counted (do not manually Free interfaced objects held by interfaces). Plain classes (`TLdRemoteServer`, `TLdRemoteClient`, `TLdPipeline`, workers, playback, timeline, etc.) need `Free`. Follow `try/finally`; stop timers, close sessions, join workers, finish writer, release native interfaces on owner thread, then free transport host.

## Values and failure

Frame pixel strings and dynamic arrays are shared snapshots. `UniqueString` before pointer writes; `Copy` arrays before mutation. Keep base frame immutable. Patch/compositor checks are transactional for malformed geometry; downstream exceptions can still fail an operation. Avoid refcounted objects retaining raw pointers to forms after destruction.

`Require` is appropriate when only `lsOk` makes sense. In a polling loop handle `lsAgain` and documented `lsFull` explicitly. A return of `lsOk` from transport or input enqueue is not proof of delivery. Use receipts/ACKs where provided. Never replay a text receipt failure automatically; it may already have injected a prefix. Catch constructor/file/backend exceptions at application boundaries and log only safe diagnostics.

## Shared-capture development update

Feeds, selections, dynamic stream configuration and peer notifications follow the session owner-thread contract. A feed is latest-wins but not a cross-thread mailbox. Only native worker services operate on their private worker. Mutate pipelines between steps.


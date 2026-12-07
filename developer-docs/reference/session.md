# Remote sessions — server and client

`lazdesk.session`

Owner-thread state machines. Transport callbacks only enqueue messages; `Step` and `Poll` must run regularly even when no new image is expected. Both endpoints must use protocol 9 and the same codec. No automatic reconnect.

## Server

`TLdRemoteServer.Create(Capture,Encoder,Auth,Policy,FPS,Input=nil,Clipboard=nil,AllowUnprotected=False)` requires non-nil source, codec and security contracts and FPS 1–60. Set guard and options before accepting peers. Native guard is discovered from capture. The server holds interfaces; free it before closing source. Constructor/reconfiguration may raise `ELazDesk`.

| API | Effect / limits |
|---|---|
| SetListener(Listener) | Optional listener; once, before stopped |
| AddPeer(Transport) | Host-supplied transport; nil ignored, rejected peer closed (policy/guard/peer limit) |
| SetDesktopGuard(Guard,AllowUnverified=False) | Explicit host guard policy before peers |
| SetCursorProvider(Provider) | Separate cursor snapshots |
| EnableDamage(Enabled) | Full/delta mode, H264 always full; cannot reconfigure busy worker |
| EnableAsyncEncoding(TileSize=256) | Single worker; before peers |
| EnableTileCache | Requires async and non-H264, before peers |
| EnableAdaptive(MinFPS,MinQuality=0) | Global targets, 0 disables quality adaptation; needs quality interface otherwise |
| EnableSharedControl | Before peers; requires input; exclusive default |
| Step | Service listener, peers, guard, capture, encode, publish; handle `lsAgain`/`lsFull`, terminal failures |
| Stats / ClientCount / Stopped | Counters, timing, active/pending peers, target FPS/quality, terminal stop flag |
| SetRecorder(Recorder) | Optional caller-finalized observer; attach/detach on owner thread, including active peers |
| OnDiagnostic | Optional plain procedure; callback exceptions swallowed |
| RevokeAll / StopSharing | Close all sessions / permanently stop sharing, listener, worker; no automatic reopen |

`TLdServerSession` is the lower-level one-peer state machine; normal hosts use RemoteServer. Create takes transport, protocol, authenticator, policy, codec and optional input/clipboard/unprotected flag. Poll(ControlAvailable,ClipboardAvailable=True) services messages and timeouts. ReadyForFrame and LastAckSequence expose acknowledged video base; Publish(Encoded) and PublishCursor(Data) enqueue updates or report not ready/error; Controls reports enabled control; ResetGeometry / BeginDesktopEpoch invalidate input/video references; SetDesktopGuard binds guard; Revoke/Close terminate. Properties State, Permissions, LastError. Do not bypass server geometry or guard by calling Publish directly.

## Client

`TLdRemoteClient.Create(Transport,Protocol,Sink,Token,Codec,Requested,AllowUnprotected=False,StartControl=True)` initiates Hello. Decoder selected through factory; errors may raise. State = waiting, active or closed. Request keyboard/mouse even when starting view-only if later control is required; granted permissions cannot be enlarged during connection.

| API | Result |
|---|---|
| Poll | `lsOk` waiting/active, `lsClosed`, `lsInvalid` invalid message/receive failure, `lsFailed` caught exception |
| EnableAsyncDecoding | Before polling (ssWaiting); decoder moves to worker |
| EnableDeferredPresentation | Before polling (ssWaiting); ACK decoded snapshot; owner calls PresentPending separately |
| PresentPending / PresentationStats | Drain latest update/cursor, query counters |
| Stats | Decode, delivery/drain timings, decoded/rejected frames, queue snapshot |
| SetRecorder(Recorder) | Optional observer; attach/detach on owner thread, caller finalizes after detach |
| RequestControl(Enable) | `lsOk` accepted/no change, `lsAgain` pending, `lsDenied` no permission/not active; transport failure possible |
| ControlEnabled / ControlPending | Effective granted state / outstanding request; does not guarantee fresh input base |
| SendInput(Event) | Permission/presentation/epoch gate; `lsDenied`, invalid data `lsInvalid`, `lsAgain` move under congestion; success = accepted |
| SendText(UTF8) | 1–64 Unicode scalars, at most 64 outstanding receipts; `lsInvalid`, `lsDenied`, `lsFull` or send result |
| TakeTextReceipt(out Receipt) | True for next available receipt; consume all; no automatic replay |
| SendShortcut(Keys) | 1–8 distinct logical VKs, current control and fresh frame; `lsInvalid`, `lsDenied`, `lsFull` or send result |
| TakeShortcutReceipt(out Receipt) | Consume one grouped-request receipt; up to 16 outstanding; no automatic replay |
| CursorSnapshot(out Cursor) | True if active and visibility known |
| DisplayLayout(out Layout) | True after matching frame (presented if deferred), copies layout items |
| DesktopPaused / DesktopEpoch | Resync state / sequence floor |
| RequestClipboardRead/Write | One transaction at a time; `lsDenied` no permission or paused, `lsAgain` pending/unconsumed, invalid text `lsInvalid` |
| ClipboardReply(out Status,out Text) | True consumes reply; False initializes lsAgain and empty text |
| ResetInput / Close | Release remote held input / close session; call on focus loss and shutdown |
| State / Permissions / LastError | Inspect authentication state, rights and first failure reason |

```pascal
Server.EnableAsyncEncoding(256);
Server.EnableTileCache;
Server.AddPeer(A);
Client := TLdRemoteClient.Create(B, CreateProtocol, Sink, Token,
  lcJpeg, [lpView, lpKeyboard, lpMouse], False, False);
try
  Client.EnableAsyncDecoding;
  // repeat Server.Step and Client.Poll from owner loop
finally
  Client.Close;
  Client.Free;
end;
```

**Risks:** authentication/heartbeat/frame timeout 10 s, server input freshness 3 s. Revoked guard is terminal. Changes within same authorized geometry use epochs and new full frame before control. Exclusive mode may deny or strip rights on competing initial control; request view-only with future rights. A shared physical keyboard/pointer is not a multi-user desktop. Optional [recording](recording.session.md) and [clipboard sync](clipboard.sync.md) are disabled by default; reference applications use bounded asynchronous recording. See [complete example](../guides/full-session.md).



## Shared-capture development update

`TryAddPeer` returns a status and stable ID. `RemovePeer`, `GetPeerInfo`, `Peers`, `SetPeerLimit` and owner-thread peer notifications support multi-client management. The default is eight, hard cap 32; callbacks may inspect but not mutate/free the server. `Configure` applies FPS, supported quality, damage and tile-cache flags (retry `lsAgain` if busy); explicit configuration replaces adaptive rate policy. `PauseVideo`/`ResumeVideo` preserve sessions, not guard revocations. `InvalidateVideo` or `ILdShareRevision` starts a v9 desktop epoch. Unsent fragments of an incomplete update are abandoned; a fully accepted update still drains its acknowledgement. See [shared capture](../guides/shared-capture.md).

## Server constructor parameters and units

| Parameter | Meaning |
|---|---|
| `Capture` | `ILdCapture`: one authorized source; use a selected feed adapter for sharing preview pixels. |
| `Encoder` | `ILdEncoder`: codec and quality. Must not be used concurrently by the application, especially with async encoding. |
| `Auth`, `Policy` | `ILdAuthenticator`/`ILdAuthorization`: application-level token validation and granted rights. Transport certificates do not replace these. |
| `FPS` | Integer 1–60, target network frames per second, not timer interval. |
| `Input`, `Clipboard` | Optional native or mock adapters; missing adapter removes corresponding capability. Explicit authorization is required. |
| `AllowUnprotected` | False by default. Allow an explicitly cleartext transport only for isolated tests. Does not bypass desktop guard. |

## Peer management and live video configuration

| API | Status / usage |
|---|---|
| `TryAddPeer(Transport, out PeerID)` | `lsOk`: waiting session and nonzero ID. `lsInvalid`: nil/duplicate; `lsFull`: admission limit; `lsClosed`: closed transport/server; `lsDenied`: guard/security. Rejected transport normally closed; duplicate left intact. |
| `RemovePeer(PeerID)` | `lsOk` removes only this ID; unknown ID `lsInvalid`. Frees the server session, closes transport, releases held inputs. Tunnel owner still belongs to caller. |
| `GetPeerInfo(PeerID, out Info)` | False when ID absent; output reset. `Peers` returns a snapshot, not mutable sessions. |
| `SetPeerLimit(Value)` | 1–32 (default 8), may not lower below current count; invalid value raises. A listener may impose a lower limit. |
| `StreamOptions` | Snapshot of current configured target FPS, actual quality, damage/cache flags. Read-modify-write to preserve other flags. |
| `Configure(Options)` | FPS 1–60; Quality 0 (unchanged) or 1–100 with quality interface; unsupported codec/cache combination `lsUnsupported`; worker busy `lsAgain`. Success replaces adaptive policy and starts an epoch. |
| `InvalidateVideo(Reason)` | Explicit epoch; next layout/full-frame refresh. No authentication or codec renegotiation. |
| `PauseVideo` / `ResumeVideo` | Idempotent video/control pause/resume; continue Step and Poll; guard still checked. |

`TLdPeerInfo.ID` is scoped to one server instance, distinct from relay routing ID. `ConnectedAt` and `AuthenticatedAt` use monotonic tick milliseconds (zero before authentication), `LastAckSequence` is a video sequence, not time. `State` (`ssWaiting`, `ssActive`, `ssClosed`), `Permissions`, `LastError` are snapshots; permissions are capabilities, not current input readiness. Event callbacks (`OnPeerAdded`, `OnPeerAuthenticated`, `OnPeerPermissionsChanged`, `OnPeerDisconnected`) are `of object`, invoked on the owner thread during mutations/Step. Do not call mutation methods or Free the server inside them. Callback exceptions are swallowed. For diagnostics log after the operation and avoid raw credentials.

## Client constructor and counters

`Requested` is the maximum set of desired rights at Hello, while `StartControl=True` requests immediate control if allowed. To start view-only while retaining possible future keyboard/mouse capability, request those rights with `StartControl=False`. `Protocol := CreateProtocol` uses v8; `Codec` must match server. `Sink` receives immutable frames and can support update/cursor interfaces. `Token` is the application credential, not either relay secret. `AllowUnprotected=False` should remain the default.

Monitor `Server.ClientCount` (waiting + active), `Stats.ActivePeers`, `Captures`, `FullFrames`, `DeltaFrames`, `OutstandingFrames`, and `VideoBytes`; on client monitor `State`, `Stats.VideoBytes`, `DecodedFrames`, `RejectedFrames`, `LastError` and `PresentationStats`. Full frame counters do not imply all fragments have arrived; `Send=lsOk` is acceptance. `Poll=lsOk` alone does not mean a new frame; `PresentPending` is mandatory with deferred mode. Its `lsAgain` is normal when no pending presentation; a fatal sink error closes the session. See [integration](../guides/integration.md) and [troubleshooting](../technical/troubleshooting.md).

## Role-specific units and configuration

`lazdesk.session` is now a source-compatibility facade over [common types](session.types.md), [server and peer](session.server.md), and [client](session.client.md). A full rebuild is required. Code that only needs one role can import the corresponding unit plus `lazdesk.session.types`. `ValidateStreamOptions` checks static options without applying them; `PeerLimit` exposes the current capacity. `Configure` drains the encode worker only for changes that affect encoding; cadence-only changes do not invalidate video. Explicit settings replace the adaptive-rate policy. Optional `ILdSessionEncodedRecorder` receives independent network full frames when available.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.session.pas) · interface ends before line 57.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
// Compatibility facade. Existing applications can keep this uses clause.
// New applications that only need one role can import the corresponding
// session unit and lazdesk.session.types directly.
uses
  lazdesk.session.types,
  lazdesk.session.server,
  lazdesk.session.client;

const
  /// Compatibility alias for the protocol session state declared in lazdesk.session.types.
  ssWaiting = lazdesk.session.types.ssWaiting;
  /// Compatibility alias for the protocol session state declared in lazdesk.session.types.
  ssActive = lazdesk.session.types.ssActive;
  /// Compatibility alias for the protocol session state declared in lazdesk.session.types.
  ssClosed = lazdesk.session.types.ssClosed;

type
  /// Compatibility alias for the public type declared in lazdesk.session.types.
  TLdSessionState = lazdesk.session.types.TLdSessionState;

  /// Compatibility alias for the public type declared in lazdesk.session.types.
  TLdSessionDiagnostic = lazdesk.session.types.TLdSessionDiagnostic;

  /// Compatibility alias for the public type declared in lazdesk.session.types.
  TLdPeerInfo = lazdesk.session.types.TLdPeerInfo;

  /// Compatibility alias for the public type declared in lazdesk.session.types.
  TLdPeerInfos = lazdesk.session.types.TLdPeerInfos;

  /// Compatibility alias for the public type declared in lazdesk.session.types.
  TLdPeerEvent = lazdesk.session.types.TLdPeerEvent;

  /// Compatibility alias for the public type declared in lazdesk.session.types.
  TLdStreamOptions = lazdesk.session.types.TLdStreamOptions;

  /// Compatibility alias for the public type declared in lazdesk.session.types.
  TLdServerStats = lazdesk.session.types.TLdServerStats;

  /// Compatibility alias for the public type declared in lazdesk.session.types.
  TLdClientStats = lazdesk.session.types.TLdClientStats;

  /// Compatibility alias for the implementation type in lazdesk.session.server.
  TLdServerSession = lazdesk.session.server.TLdServerSession;

  /// Compatibility alias for the implementation type in lazdesk.session.server.
  TLdRemoteServer = lazdesk.session.server.TLdRemoteServer;

  /// Compatibility alias for the implementation type in lazdesk.session.client.
  TLdRemoteClient = lazdesk.session.client.TLdRemoteClient;
```

<!-- END GENERATED API -->

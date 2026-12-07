# Transport and bounded mailboxes

`lazdesk.transport`

`ILdTransport` carries reliable ordered **messages**, not a byte stream. `Send(Data)` returns acceptance (`lsOk`), full/closed/invalid or failure; may block. `Receive(out Data)` is nonblocking (`lsAgain` empty). `Connected`, `MaxMessage`, `Security`, `Close` describe lifetime/limits; `ILdListener.Accept(out Peer)` is nonblocking. Optional `ILdTransportDiagnostics.DisconnectReason` gives a local failure reason; `TransportFailure(T,Fallback)` combines it with context.

| Security value | Meaning |
|---|---|
| csLocalMemory | In-process pair |
| csUnprotected | Explicit cleartext |
| csTLS | Verified TLS |
| csHostVerified | Trusted host-verified encrypted channel |

`SecureChannel` accepts all except cleartext/nil. `ChannelAllowed` also accepts explicit `AllowUnprotected=True` with csUnprotected.

`CreateMailbox(MaxItems=16,MaxBytes=16*1024*1024)` returns thread-safe bounded FIFO; limits 1–1024 items and 1–128 MiB; invalid bounds raise `ELazDesk`. Push accepts nonempty <=8 MiB message, copies its data; returns `lsFull` for capacity. Pop returns `lsAgain` empty; Close/CloseWithReason discard pending messages; closed Push/Pop return `lsClosed`.

```pascal
Q := CreateMailbox(16, 1024*1024);
Require(Q.Push('hello'), 'queue');
Require(Q.Pop(Data), 'pop');
Q.Close;
```

**Risk:** no silent dropping of arbitrary protocol messages. Keep order, retry only where the caller contract permits, and use backpressure. Security enum is a trust assertion by the adapter, not cryptographic verification by Core.

## Integration rules

One `ILdTransport` is consumed by one session state machine. Do not read it independently for logging: Receive removes the next message and can steal Hello/video/ACK traffic. Use diagnostics or session counters instead. `Send=lsOk` acknowledges adapter acceptance, not remote decoding or display. `MaxMessage` is a byte limit, not a frame count; session fragmentation handles large encoded updates. Closing the underlying transport is terminal and causes a later server Step/client Poll to remove or close the session. A transport's `csHostVerified` value describes a host-trusted encrypted channel, including OpenDirect with the required shared secret and optional certificate signatures; it is not an independent proof of a specific peer identity. See [OpenDirect adapter](transport.direct.md).

## Connection ownership and shared mailbox limits

`ILdConnection` ties a transport to its lifetime. `OwnTransport` wraps a transport; `OwnOpenDirect` in the network adapter owns the tunnel object as well. A session must not reuse a connection that has been closed or assigned to another owner. `CreateQueueBudget` returns a thread-safe shared payload budget used by optional mailbox constructors. `Stats` reports the limit, currently reserved bytes and peak bytes. It does not account for surface memory, encoding caches, in-flight sends or native/socket allocations.

## Single-use connection attempts

`ILdConnectionAttempt.TakeConnection(out Value)` returns `lsAgain` while pending, `lsOk` with a live owning connection exactly once, or a terminal failure. `Cancel` closes only resources still owned by the attempt; cancellation after transfer cannot close the claimed connection. `LastError` is optional diagnostic text. Poll the attempt on its owner thread. `QueueConnection` and `BeginConnect` retain an attempt on success. Use a distinct attempt per connection; do not mix direct legacy access with a queued attempt. See [SDK guide](../guides/sdk.md).

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.transport.pas) · interface ends before line 126.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  SysUtils,
  lazdesk.core;

type
  /// Classification of the underlying message channel's protection/trust.
  TLdChannelSecurity = (csLocalMemory, csUnprotected, csTLS, csHostVerified);

  /// Reliable, ordered messages. Receive is nonblocking; Send may block on
  // an adapter's documented I/O timeout. lsOk = accepted, not delivered.
  ILdTransport = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A1C}']
    /// Submit a complete ordered message; lsOk means accepted, not necessarily delivered.
    function Send(const Data: RawByteString): TLdStatus;
    /// Retrieve one message without waiting for network data; lsAgain indicates no available
    // message.
    function Receive(out Data: RawByteString): TLdStatus;
    /// Report whether the logical channel or connection remains usable.
    function Connected: Boolean;
    /// Return the channel's actual transport security classification.
    function Security: TLdChannelSecurity;
    /// Return the maximum accepted message size in bytes.
    function MaxMessage: Integer;
    /// Close this logical message transport.
    procedure Close;
  end;

  /// Owner-thread connection lifetime, including adapter-specific resources.
  ILdConnection = interface
    ['{5A736981-4A1A-49D7-92F9-BE3D0C21F33C}']
    /// Return the message transport associated with this connection.
    function Transport: ILdTransport;
    /// Report whether the logical channel or connection remains usable.
    function Connected: Boolean;
    /// Close the connection and release its adapter-specific resources.
    procedure Close;
  end;

  /// One-shot owner-thread rendezvous. lsAgain = pending; lsOk transfers the
  // connection exactly once. Cancel never closes a connection already taken.
  ILdConnectionAttempt = interface
    ['{6CA4A8E8-8B27-43A1-9CE2-A99D0B538A01}']
    /// Transfer a completed connection once; lsAgain indicates a pending attempt.
    function TakeConnection(out Value: ILdConnection): TLdStatus;
    /// Return the last connection-attempt failure diagnostic.
    function LastError: string;
    /// Cancel a pending attempt without closing a connection already transferred to the caller.
    procedure Cancel;
  end;

  /// Optional, local diagnostics. Never include application payloads.
  ILdTransportDiagnostics = interface
    ['{A2F41913-859A-42E8-AED4-0F45A4FD1051}']
    /// Return the locally recorded reason for disconnection.
    function DisconnectReason: string;
  end;

  /// Portable acceptor of established incoming message transports.
  ILdListener = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A1D}']
    /// Retrieve an available incoming transport, or return a status without assuming a peer is
    // ready.
    function Accept(out Peer: ILdTransport): TLdStatus;
    /// Close the listener and release its pending connection resources.
    procedure Close;
  end;

  /// Share one budget across mailboxes in a host. Counts retained queued
  // payload bytes, not allocator overhead, encoder storage or in-flight I/O.
  TLdQueueBudgetStats = record
    Limit, Used, Peak: QWord;
  end;

  /// Shared synchronized accounting of retained bytes across participating components.
  ILdQueueBudget = interface
    ['{5A736981-4A1A-49D7-92F9-BE3D0C21F33D}']
    /// Attempt to reserve the specified byte count within the configured limit.
    function Reserve(Bytes: QWord): Boolean;
    /// Release a previously reserved byte count; callers must preserve accounting balance.
    procedure Release(Bytes: QWord);
    /// Return the current limit, usage and high-water mark.
    function Stats: TLdQueueBudgetStats;
  end;

  /// Shared bounded FIFO, safe for a producer callback and owner consumer.
  // Closing discards pending data: this is a fail-closed transport queue.
  ILdMailbox = interface
    ['{A2F41913-859A-42E8-AED4-0F45A4FD1052}']
    /// Enqueue a complete message, rejecting invalid or over-budget data.
    function Push(const Data: RawByteString): TLdStatus;
    /// Remove the next queued message and release its queue reservation.
    function Pop(out Data: RawByteString): TLdStatus;
    /// Report whether the mailbox is open for queued messages.
    function Open: Boolean;
    /// Close the mailbox and discard pending data.
    procedure Close;
    /// Close the mailbox while retaining a diagnostic reason.
    procedure CloseWithReason(const Reason: string);
    /// Return the locally recorded reason for disconnection.
    function DisconnectReason: string;
  end;

/// Wrap an established transport in an owning connection; other borrowed native resources remain
// external.
function OwnTransport(const Transport: ILdTransport): ILdConnection;
/// Create synchronized accounting with a positive byte limit.
function CreateQueueBudget(MaxBytes: QWord): ILdQueueBudget;
/// Create a bounded synchronized FIFO with optional shared-byte accounting.
function CreateMailbox(MaxItems: Integer = 16; MaxBytes: Integer = 16 * 1024 * 1024;
  const Budget: ILdQueueBudget = nil): ILdMailbox;
/// Return a transport diagnostic when available, otherwise the supplied fallback.
function TransportFailure(const T: ILdTransport; const Fallback: string): string;
/// Test whether the channel reports an accepted protected or local-memory classification.
function SecureChannel(const T: ILdTransport): Boolean;
/// Evaluate whether the transport meets the configured channel protection policy.
function ChannelAllowed(const T: ILdTransport; AllowUnprotected: Boolean): Boolean;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdQueueBudget.Release` | 242 | — | ELazDesk: Queue budget accounting underflow |
| `TLdMailbox.Push` | 287 | lsClosed, lsFull, lsInvalid, lsOk | — |
| `TLdMailbox.Pop` | 320 | lsAgain, lsClosed, lsOk | — |

<!-- END GENERATED API -->

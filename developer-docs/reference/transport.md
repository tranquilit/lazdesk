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

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.transport.pas) · interface ends before line 55.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  SysUtils,
  lazdesk.core;

type
  TLdChannelSecurity = (csLocalMemory, csUnprotected, csTLS, csHostVerified);
  // Reliable, ordered messages. Receive is nonblocking; Send may block on
  // an adapter's documented I/O timeout. lsOk = accepted, not delivered.
  ILdTransport = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A1C}']
    function Send(const Data: RawByteString): TLdStatus;
    function Receive(out Data: RawByteString): TLdStatus;
    function Connected: Boolean;
    function Security: TLdChannelSecurity;
    function MaxMessage: Integer;
    procedure Close;
  end;

  // Optional, local diagnostics. Never include application payloads.
  ILdTransportDiagnostics = interface
    ['{A2F41913-859A-42E8-AED4-0F45A4FD1051}']
    function DisconnectReason: string;
  end;

  ILdListener = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A1D}']
    function Accept(out Peer: ILdTransport): TLdStatus;
    procedure Close;
  end;
  // Shared bounded FIFO, safe for a producer callback and owner consumer.
  // Closing discards pending data: this is a fail-closed transport queue.
  ILdMailbox = interface
    ['{A2F41913-859A-42E8-AED4-0F45A4FD1052}']
    function Push(const Data: RawByteString): TLdStatus;
    function Pop(out Data: RawByteString): TLdStatus;
    function Open: Boolean;
    procedure Close;
    procedure CloseWithReason(const Reason: string);
    function DisconnectReason: string;
  end;

function CreateMailbox(MaxItems: Integer = 16; MaxBytes: Integer = 16 * 1024 * 1024): ILdMailbox;
function TransportFailure(const T: ILdTransport; const Fallback: string): string;
function SecureChannel(const T: ILdTransport): Boolean;
function ChannelAllowed(const T: ILdTransport; AllowUnprotected: Boolean): Boolean;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdMailbox.Push` | 93 | lsClosed, lsFull, lsInvalid, lsOk | — |
| `TLdMailbox.Pop` | 117 | lsAgain, lsClosed, lsOk | — |

<!-- END GENERATED API -->

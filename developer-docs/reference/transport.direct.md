# Host-owned OpenDirect transport

`lazdesk.transport.direct` converts a mORMot2 OpenDirect tunnel into the same message transport used by the LazDesk session engine. No port forwarder or local TCP socket is created. Link `LazDeskNetwork` and the matching mORMot2 snapshot.

## OpenDirectTransport

| Parameter | Type / default | Contract |
|---|---|---|
| `Tunnel` | `TTunnelLocal` | Non-nil, fresh reciprocal role; application owns it through a strong `ITunnelTransmit` reference. Already registered with the relay for this session. |
| `Session` | `TTunnelSession` | Nonzero public routing ID; both ends must use the same ID. It is not a secret or a LazDesk peer ID. |
| `Relay` | `ITunnelTransmit` | Non-nil outbound relay service or adapter, valid for the full lifetime of the tunnel. |
| `Secret` | `RawUtf8` | Same confidential high-entropy secret at both ends, at least 32 bytes. Prefer an independent per-invitation 256-bit value. The wrapper requires 64 hex characters; this lower-level function checks length, not entropy/format. |
| `TimeoutMS` | `Integer = 10000` | Positive milliseconds for the handshake; this does not bound all surrounding SOA calls. |
| `SignCert` | `ICryptCert = nil` | Local signing certificate with usable private key and digital-signature usage, or nil to omit local signature. |
| `VerifyCert` | `ICryptCert = nil` | Independently trusted public certificate corresponding to the remote signing key, or nil for shared-secret-only authentication of that peer. |

Returns a connected `ILdTransport` after a successful mORMot handshake. Raises for invalid arguments or handshake/binding failure; mORMot exceptions can propagate. The failure path detaches the endpoint and closes the tunnel. The function forwards `[toEcdhe]` and both certificate objects to `TTunnelLocal.OpenDirect`; it does not negotiate a fallback or load certificates implicitly. The caller must implement mutual role selection, relay registration and trust provisioning. An older invocation ending at `TimeoutMS` or `Secret` continues to work after recompilation.

```pascal
// Existing registered role-specific TTunnelLocal, callback and relay service.
T := OpenDirectTransport(Tunnel, SessionID, Relay, Secret, 10000,
  LocalSigningIdentity, ExpectedPeerPublicCert);
try
  // Use T as a session transport. Keep the host callback/relay alive.
finally
  // Destroy any TLdRemoteClient/server peer referencing T first.
  T.Close;
  T := nil;
end;
```

See the complete [certificate guide](../guides/tunnel-certificates.md) and [host embedding helper](../assets/examples/direct_embedding.pas) for reciprocal roles, the certificate trust boundary and lifecycle.

## TLdDirectEndpoint: custom adapter path

| Method | Contract |
|---|---|
| `Create` | Reference-counted receiver; inbox capacity 512 messages / 32 MiB. |
| `Bind(Tunnel, PeerVerified)` | Requires non-nil authenticated, encrypted direct tunnel, both ports zero, no forwarding thread. `PeerVerified=True` is a host assertion, not a verification operation. Only use after a genuine authenticated handshake. |
| `Send(Data)` | Nonempty message up to `LDMaxPayload` bytes; `lsOk` means accepted by the channel, not presented/ACKed. Can block on I/O; failures close inbox. |
| `Receive(out Data)` | Nonblocking; `lsAgain` when no queued message; `lsClosed` on disconnection. Only one owner consumer. |
| `TunnelSend(Frame)` | mORMot callback-side receive enqueue, no session or UI calls. Queue overflow closes the inbox, not silent data loss. |
| `TunnelInfo` | Returns Null; no application credentials in metadata. |
| `Connected` / `Security` / `MaxMessage` | Health, `csHostVerified` when connected, maximum LazDesk message size. The security enum does not distinguish pinned certificate vs strong secret. |
| `DisconnectReason` | Inbox diagnostic; may be empty for an external close. |
| `Detach` | Close inbox, clear borrowed tunnel pointer without closing mORMot. |
| `Close` | Detach and notify/close underlying mORMot tunnel. Idempotent after detach. |

The host must close/detach the endpoint before destroying its `TTunnelLocal`. Do not manually Free a `TTunnelLocal` held as an interface. The direct transport receiver is also reference counted; `OpenDirectTransport` handles its setup. There is no separate forwarding thread to join.

## Shared inbound queue budget

`OpenDirectTransport` accepts an optional final `ILdQueueBudget` parameter. Share the same budget across tunnels to constrain admitted mailbox payloads in aggregate. The existing per-endpoint limits still apply. `SignCert` and `VerifyCert` keep their existing meaning and must not be bypassed to make a connection succeed.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.transport.direct.pas) · interface ends before line 66.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core,
  lazdesk.transport,
  mormot.core.base,
  mormot.crypt.factory,
  mormot.net.tunnel;

type
  /// Host owns TTunnelLocal and relay. Construct receiver, pass it as
  // ITunnelTransmit to OpenDirect, Bind after successful handshake.
  // Owner must Close/Detach before destroying TTunnelLocal. No local socket.
  TLdDirectEndpoint = class(TInterfacedObject, ILdTransport, ITunnelTransmit, ILdTransportDiagnostics)
  // Private implementation members omitted.
  public
    /// Initialize the OpenDirect plaintext endpoint and its bounded reception mailbox.
    constructor Create(const Budget: ILdQueueBudget = nil);
    /// Detach the endpoint and release its receive queue.
    destructor Destroy; override;
    /// Attach an already authenticated, encrypted direct tunnel; reject non-direct or unverified
    // tunnels.
    procedure Bind(Tunnel: TTunnelLocal; PeerVerified: Boolean);
    /// Detach the tunnel pointer and close the receive mailbox.
    procedure Detach;
    /// Transmit a plaintext LazDesk message through the bound encrypted tunnel.
    function Send(const Data: RawByteString): TLdStatus;
    /// Retrieve an available plaintext message from the bounded receive queue.
    function Receive(out Data: RawByteString): TLdStatus;
    /// Report whether the endpoint and bound tunnel are still usable.
    function Connected: Boolean;
    /// Return the locally recorded tunnel or queue failure reason.
    function DisconnectReason: string;
    /// Report the channel security classification of the bound tunnel.
    function Security: TLdChannelSecurity;
    /// Return the supported maximum LazDesk message size.
    function MaxMessage: Integer;
    /// Close the logical OpenDirect channel; the underlying relay WebSocket is not owned here.
    procedure Close;
    /// Receive plaintext from the mORMot2 tunnel callback and enqueue it for the owner.
    procedure TunnelSend(const Frame: RawByteString);
    /// Return the endpoint information requested by the tunnel interface.
    function TunnelInfo: Variant;
  end;

/// Open an authenticated, encrypted direct tunnel, with no local TCP port.
// The host must keep Tunnel (via ITunnelTransmit) and Relay alive until the
// returned transport has been closed. Both endpoints use reciprocal roles.
// SignCert holds the local signing key; VerifyCert is the trusted peer certificate.
// nil preserves shared-secret authentication. No certificate discovery or PKI
// validation is performed here: the caller must establish trust before opening.
// A signature failure is terminal; never retry without the requested certificates.
function OpenDirectTransport(Tunnel: TTunnelLocal; Session: TTunnelSession;
  const Relay: ITunnelTransmit; const Secret: RawUtf8;
  TimeoutMS: Integer = 10000; const SignCert: ICryptCert = nil;
  const VerifyCert: ICryptCert = nil; const Budget: ILdQueueBudget = nil): ILdTransport;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdDirectEndpoint.Bind` | 83 | — | ELazDesk: Expected authenticated encrypted OpenDirect tunnel |
| `TLdDirectEndpoint.Send` | 121 | lsClosed, lsInvalid, lsOk | — |
| `TLdDirectEndpoint.Receive` | 137 | lsClosed | — |
| `OpenDirectTransport` | 169 | — | ELazDesk: Invalid OpenDirect configuration; ELazDesk: OpenDirect handshake failed |

<!-- END GENERATED API -->

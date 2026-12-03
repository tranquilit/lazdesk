# Host-owned OpenDirect transport

`lazdesk.transport.direct`

`OpenDirectTransport(Tunnel,Session,Relay,Secret,TimeoutMS=10000)` opens an authenticated encrypted mORMot2 direct connection with no local forwarder. Requires non-nil host tunnel/relay, nonzero routing session, shared secret (>=32 bytes), positive timeout and reciprocal endpoint roles. Raises on validation or handshake failure; returns `ILdTransport` with host-verified security. Host must keep tunnel and relay alive until Close/Detach.

`TLdDirectEndpoint` is a reference-counted transport and `ITunnelTransmit` receiver. `Bind(Tunnel,PeerVerified)` requires verified, encrypted direct tunnel (no ports/forwarding thread). `TunnelSend` is callback-side receive enqueue; `TunnelInfo` exposes adapter metadata. `Detach` clears the non-owned pointer; `Close` shuts down endpoint. `Send`, `Receive`, `Connected`, `Security`, `MaxMessage`, `DisconnectReason` follow transport contract.

```pascal
T := OpenDirectTransport(Tunnel, SessionID, Relay, Secret, 10000);
try
  // use T for the session on the owner thread
finally
  T.Close;
  T := nil;
end;
```

**Risk:** host must close session/transport before destroying `TTunnelLocal`; no local TCP bridge. A relay routing ID alone is not authentication. See `examples/direct_embedding.pas` and [tunnel guide](../guides/transports.md).

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.transport.direct.pas) · interface ends before line 46.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core,
  lazdesk.transport,
  mormot.core.base,
  mormot.net.tunnel;

type
  // Host owns TTunnelLocal and relay. Construct receiver, pass it as
  // ITunnelTransmit to OpenDirect, Bind after successful handshake.
  // Owner must Close/Detach before destroying TTunnelLocal. No local socket.
  TLdDirectEndpoint = class(TInterfacedObject, ILdTransport, ITunnelTransmit, ILdTransportDiagnostics)
  // Private implementation members omitted.
  public
    constructor Create;
    destructor Destroy; override;
    procedure Bind(Tunnel: TTunnelLocal; PeerVerified: Boolean);
    procedure Detach;
    function Send(const Data: RawByteString): TLdStatus;
    function Receive(out Data: RawByteString): TLdStatus;
    function Connected: Boolean;
    function DisconnectReason: string;
    function Security: TLdChannelSecurity;
    function MaxMessage: Integer;
    procedure Close;
    procedure TunnelSend(const Frame: RawByteString);
    function TunnelInfo: Variant;
  end;

// Open an authenticated, encrypted direct tunnel, with no local TCP port.
// The host must keep Tunnel (via ITunnelTransmit) and Relay alive until the
// returned transport has been closed. Both endpoints use reciprocal roles.
function OpenDirectTransport(Tunnel: TTunnelLocal; Session: TTunnelSession;
  const Relay: ITunnelTransmit; const Secret: RawUtf8;
  TimeoutMS: Integer = 10000): ILdTransport;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdDirectEndpoint.Bind` | 63 | — | ELazDesk: Expected authenticated encrypted OpenDirect tunnel |
| `TLdDirectEndpoint.Send` | 101 | lsClosed, lsInvalid, lsOk | — |
| `TLdDirectEndpoint.Receive` | 117 | lsClosed | — |
| `OpenDirectTransport` | 149 | — | ELazDesk: Invalid OpenDirect configuration; ELazDesk: OpenDirect handshake failed |

<!-- END GENERATED API -->

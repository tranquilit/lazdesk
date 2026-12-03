# WebSocket tunnel rendezvous

`lazdesk.tunnel.websocket`

`TLdWebSocketTunnel.Create(Host,Port,RelaySecret,Agent)` starts one outgoing SOA WebSocket connection. Agent=True for sharing side. One-shot instance; startup and handshake may raise. `RequireHexSecret(Value,Name)` validates exactly 64 hex characters; `RelayWebSocketKey` derives the WebSocket key from the relay secret. Generate independent random relay/tunnel secrets.

| Method | Contract |
|---|---|
| PrepareAgent | Register and return public routing session ID |
| WaitForPeer(TimeoutMS) | Bounded wait; True when console starts reciprocal handshake |
| OpenAgent(Secret) | Finish prepared agent handshake |
| OpenConsole(Session,Secret) | Initiate console handshake for existing ID |
| Alive / IsDirect | Connection health / no local forwarder (both ports zero, no forwarding thread) |
| Transport / Session | Opened transport / routing ID |
| Close / Free | Release transport, tunnel, service and connection; close application session first |

```pascal
Tunnel := TLdWebSocketTunnel.Create(Host, '8444', RelaySecret, True);
try
  ID := Tunnel.PrepareAgent;
  // communicate ID through an authorized channel
  if Tunnel.WaitForPeer(LD_TUNNEL_WAIT_MS) then
    Tunnel.OpenAgent(TunnelSecret);
finally
  Tunnel.Free;
end;
```

Use actual session while the tunnel object is alive. Defaults: rendezvous 120 s, handshake 10 s. No reauthorization/reconnect by reusing the object. See [transports](../guides/transports.md).

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.tunnel.websocket.pas) · interface ends before line 65.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  SysUtils,
  mormot.core.base,
  mormot.net.tunnel,
  mormot.rest.http.client,
  lazdesk.transport;

const
  LD_TUNNEL_ROOT = 'lazdesktunnel';
  LD_TUNNEL_PORT = '8444';
  LD_TUNNEL_WAIT_MS = 120000;
  LD_TUNNEL_HANDSHAKE_MS = 10000;

type
  /// one outgoing WebSocket, one SOA callback, one OpenDirect tunnel
  // - use from a single owner thread; only mORMot callbacks run elsewhere
  // - no listener or local TCP forwarder is created
  // - keep this object alive until the LazDesk session has been destroyed
  // - one-shot: a new local authorization requires a new instance
  TLdWebSocketTunnel = class
  // Private implementation members omitted.
  public
    constructor Create(const Host, Port, RelaySecret: RawUtf8; Agent: Boolean);
    destructor Destroy; override;
    /// agent: register a pending session and share its public routing ID
    function PrepareAgent: TTunnelSession;
    /// agent: wait for the console to start its handshake (bounded wait)
    function WaitForPeer(TimeoutMS: Integer): Boolean;
    /// agent: finish the reciprocal handshake after WaitForPeer succeeded
    procedure OpenAgent(const Secret: RawUtf8);
    /// console: accept a previously prepared session and initiate handshake
    procedure OpenConsole(Session: TTunnelSession; const Secret: RawUtf8);
    function Alive: Boolean;
    /// ports must both be zero and there must be no forwarding thread
    function IsDirect: Boolean;
    procedure Close;
    property Session: TTunnelSession read FSession;
    property Transport: ILdTransport read FTransport;
  end;

/// example credentials are independent 256-bit random values, hex encoded
// - checking format does not establish entropy: generate with a CSPRNG
procedure RequireHexSecret(const Value: RawUtf8; const Name: string);
function RelayWebSocketKey(const Secret: RawUtf8): RawUtf8;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `RequireHexSecret` | 75 | — | ELazDesk |
| `TLdWebSocketTunnel.Create` | 93 | — | ELazDesk: Invalid relay host or port; ELazDesk: Relay ITunnelAgent unavailable; ELazDesk: Relay ITunnelConsole unavailable; ELazDesk: Relay WebSocket upgrade failed: ; ELazDesk: Relay authentication failed |
| `TLdWebSocketTunnel.PrepareAgent` | 165 | — | ELazDesk: Agent tunnel is not available for preparation; ELazDesk: Relay refused to prepare session |
| `TLdWebSocketTunnel.WaitForPeer` | 175 | — | ELazDesk: Invalid agent wait |
| `TLdWebSocketTunnel.OpenAgent` | 201 | — | ELazDesk: No pending console handshake |
| `TLdWebSocketTunnel.OpenConsole` | 208 | — | ELazDesk: Invalid console tunnel session; ELazDesk: Relay refused session ID (unknown or expired) |

<!-- END GENERATED API -->

# Demonstration rendezvous relay

`lazdesk.tunnel.relay`

`TLdTunnelRelay.Create(BindAddress,RelaySecret)` constructs the mORMot2 SOA WebSocket relay. BindAddress contains address/port; RelaySecret is a 64-hex-character shared secret. Invalid configuration or socket startup raises. Free stops its HTTP/REST relay resources.

```pascal
Relay := TLdTunnelRelay.Create('127.0.0.1:8444', RelaySecret);
try
  // keep application running
finally
  Relay.Free;
end;
```

**Security:** trusted group demo, not a production device identity or multi-tenant authorization system. Relay does not require the separate tunnel secret or LazDesk token. Add per-session ACLs, quotas, audit and deployment security in the host. See [relay options](../guides/configuration.md).

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.tunnel.relay.pas) · interface ends before line 32.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  mormot.core.base,
  mormot.net.tunnel,
  mormot.rest.memserver,
  mormot.rest.http.server;

type
  /// demonstration relay: one trusted group of agents and consoles
  // - no access to the OpenDirect end-to-end secret or LazDesk tokens
  // - production device identity, quotas and per-session ACLs belong to host
  TLdTunnelRelay = class
  // Private implementation members omitted.
  public
    /// Initialize the standalone OpenDirect relay service.
    constructor Create(const BindAddress, RelaySecret: RawUtf8);
    /// Release the relay's server and service resources.
    destructor Destroy; override;
  end;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdTunnelRelay.Create` | 45 | — | ELazDesk: Specify a relay bind address |

<!-- END GENERATED API -->

# WebSocket client and listener

`lazdesk.transport.websocket`

`ConnectWebSocket(Host,Port,CAFile,UseTLS=True)` opens a verified client transport. Host is the host name/IP (not a URL); Port is a decimal string. CAFile supplies trust material; empty uses backend default. `ListenWebSocket(Bind,Port,CertFile,KeyFile,KeyPassword='',MaxClients=4,UseTLS=True)` opens an `ILdListener`; MaxClients 1–16 and port 1–65535. TLS requires certificate and private key. Both factories may raise `ELazDesk` and mORMot/backend exceptions. Receive uses bounded callback mailboxes; call Close before releasing.

```pascal
L := ListenWebSocket('127.0.0.1', '8443', 'cert.pem', 'key.pem');
T := ConnectWebSocket('localhost', '8443', 'ca.pem');
```

**Security:** name must match certificate; do not disable verification to fix trust errors. Cleartext requires UseTLS=False and explicit session AllowUnprotected at both ends; allowed on any configured address. URI `/ldnext`, subprotocol `lazdesk-8`. See [transports](../guides/transports.md) and [configuration](../guides/configuration.md).

The listener admission limit is bounded by `LDMaxPeers` (32); the default remains four. The server may configure a lower independent limit.

## Shared receive budget

The optional trailing `Budget: ILdQueueBudget` parameter on `ConnectWebSocket` and `ListenWebSocket` admits receive payload bytes from each LazDesk mailbox against the same budget. It is safe to share with other LazDesk retaining components. A receive queue overflow closes that mailbox/connection instead of discarding ordered control messages. The mORMot server send queue and transport/TLS/OS allocations are not included. Omitting the argument preserves the previous behavior.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.transport.websocket.pas) · interface ends before line 21.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.transport;

/// TLS is default and verified. Cleartext requires explicit UseTLS=False.
// Binding and connecting use the same address policy in both modes.
function ConnectWebSocket(const Host, Port, CAFile: string; UseTLS: Boolean = True;
  const Budget: ILdQueueBudget = nil): ILdTransport;
/// Create a LazDesk WebSocket listener using the configured bind and security settings.
function ListenWebSocket(const Bind, Port, CertFile, KeyFile: string;
  const KeyPassword: RawByteString = ''; MaxClients: Integer = 4; UseTLS: Boolean =
  True; const Budget: ILdQueueBudget = nil): ILdListener;
```

<!-- END GENERATED API -->

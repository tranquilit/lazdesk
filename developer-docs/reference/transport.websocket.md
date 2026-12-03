# WebSocket client and listener

`lazdesk.transport.websocket`

`ConnectWebSocket(Host,Port,CAFile,UseTLS=True)` opens a verified client transport. Host is the host name/IP (not a URL); Port is a decimal string. CAFile supplies trust material; empty uses backend default. `ListenWebSocket(Bind,Port,CertFile,KeyFile,KeyPassword='',MaxClients=4,UseTLS=True)` opens an `ILdListener`; MaxClients 1–16 and port 1–65535. TLS requires certificate and private key. Both factories may raise `ELazDesk` and mORMot/backend exceptions. Receive uses bounded callback mailboxes; call Close before releasing.

```pascal
L := ListenWebSocket('127.0.0.1', '8443', 'cert.pem', 'key.pem');
T := ConnectWebSocket('localhost', '8443', 'ca.pem');
```

**Security:** name must match certificate; do not disable verification to fix trust errors. Cleartext requires UseTLS=False and explicit session AllowUnprotected at both ends; allowed on any configured address. URI `/ldnext`, subprotocol `lazdesk-next-7`. See [transports](../guides/transports.md) and [configuration](../guides/configuration.md).

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.transport.websocket.pas) · interface ends before line 19.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.transport;

// TLS is default and verified. Cleartext requires explicit UseTLS=False.
// Binding and connecting use the same address policy in both modes.
function ConnectWebSocket(const Host, Port, CAFile: string; UseTLS: Boolean = True): ILdTransport;
function ListenWebSocket(const Bind, Port, CertFile, KeyFile: string;
  const KeyPassword: RawByteString = ''; MaxClients: Integer = 4; UseTLS: Boolean =
  True): ILdListener;
```

<!-- END GENERATED API -->

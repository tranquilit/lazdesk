# Transports: memory, WebSocket, TLS, OpenDirect

Use the same session API with any `ILdTransport` implementing ordered reliable binary messages. Transport acceptance does not imply decoding or injection success.

## Memory

`CreateMemoryPair(A, B, 32)` produces two connected endpoints; `Server.AddPeer(A)` and client uses B. No mORMot2 or network. Closing either endpoint closes both queues. See `tutorial_session.lpi`.

## WebSocket loopback — diagnostic only

Build reference apps. In `applications/server`:

```sh
./LazDeskServer --backend=synthetic-dual --codec=jpeg --jpeg-backend=pascal --no-tls
```

Type `SHARE`, copy token to viewer, select JPEG, host 127.0.0.1, port 8443, `Sans TLS`. The route is `/ldnext`, subprotocol `lazdesk-9`. For the minimal network examples, in separate terminals under `examples/`:

```sh
./synthetic_share ws 127.0.0.1 18443
# set LAZDESK_DEMO_TOKEN securely to the displayed token in client environment
./remote_snapshot ws 127.0.0.1 18443 jpeg
```

These examples stop after 120 seconds of share or first received snapshot respectively. Cleartext requires explicit `AllowUnprotected=True` in session constructors on both sides. Do not send a real desktop, credentials or clipboard over an untrusted cleartext channel.

## Verified TLS

Obtain a server certificate and private key with the correct DNS/IP SAN; the client must trust the issuing CA. Do not disable hostname or certificate validation. For local certificate generation on a trusted test machine, adapt the names to your environment:

```sh
openssl req -x509 -newkey rsa:2048 -nodes -days 7 \
  -keyout server.key -out server.crt -subj '/CN=localhost' \
  -addext 'subjectAltName=DNS:localhost'
./LazDeskServer --backend=synthetic --codec=jpeg --jpeg-backend=pascal \
  --bind=127.0.0.1 --cert=server.crt --key=server.key
```

Keep private key permissions restricted; the self-signed certificate is the test trust anchor (not a general production CA). In viewer select `localhost`, CA `server.crt` (copy only cert to viewer), port 8443, JPEG, TLS enabled, token. Type `SHARE` locally first.

```pascal
Listener := ListenWebSocket(Bind, Port, CertFile, KeyFile, KeyPassword, 4, True);
Server.SetListener(Listener);
T := ConnectWebSocket(Host, Port, CAFile, True);
```

On Windows mORMot may use system Schannel for default trust, OpenSSL for an explicit CA file; check the supplied snapshot and required libraries. No fallback to cleartext after TLS error. For minimal examples use `synthetic_share wss 127.0.0.1 18443 server.crt server.key` and `remote_snapshot wss localhost 18443 server.crt jpeg`.

## OpenDirect: no local listener at endpoints

The agent and viewer make outbound WebSocket connections to a SOA relay. `TTunnelLocal.OpenDirect` carries LazDesk messages end-to-end; no forwarding TCP port. Generate two independent 256-bit random hex secrets (e.g. `LazDeskRelay --generate-secret` twice). Relay knows `LAZDESK_RELAY_SECRET`; agent and viewer know both that and `LAZDESK_TUNNEL_SECRET`. Set them in process environments without logging them; the token is separate.

```sh
# terminal A, relay secret only
./LazDeskRelay --bind=127.0.0.1 --port=8444
# terminal B, both secrets
./LazDeskServer --relay=127.0.0.1 --relay-port=8444 --backend=synthetic --codec=raw
```

Type `SHARE`; copy the public relay session ID and private token. In viewer enable Tunnel, port 8444, enter ID, RAW and token. Relay wait is 120 s; handshake limit is 10 s per call plus RPC delays. Use `WaitForPeer` with a short deadline and recheck consent while waiting. The tunnel is one-shot; recreate for a new share.

```pascal
// agent (owner thread)
Tunnel := TLdWebSocketTunnel.Create(Host, Port, RelaySecret, True);
ID := Tunnel.PrepareAgent;
// publish routing ID; wait with authorization checks
if Tunnel.WaitForPeer(200) then
begin
  Tunnel.OpenAgent(TunnelSecret);
  if Tunnel.IsDirect then Server.AddPeer(Tunnel.Transport);
end;
// viewer: create with Agent=False and call OpenConsole(ID,TunnelSecret).
```

A host already owning `TTunnelLocal` and `ITunnelTransmit` can call `OpenDirectTransport`. Keep relay and tunnel objects alive until the session closes; `TLdDirectEndpoint.Bind` must not label an unverified peer as verified. See [direct adapter](../reference/transport.direct.md), [rendezvous](../reference/tunnel.websocket.md), [relay](../reference/tunnel.relay.md).

> **Compatibility:** use the supplied mORMot2 archive with `OpenDirect`, `WaitForHandshake` and tunnel rendezvous methods; older mORMot2 may not compile. Production device authentication, access lists, quotas, revocation and relay hardening are out of scope of the demo.

## Shared-capture development update

For multiple established OpenDirect tunnels, keep their owners in an application list keyed by `TryAddPeer` IDs. Remove the server peer before freeing its tunnel; use `GetPeerInfo` after each step to detect disconnections. See [shared capture](shared-capture.md).

## Signed OpenDirect endpoints

The transport adapter and WebSocket rendezvous wrapper accept optional `SignCert` and `VerifyCert` interfaces. The first is the local signing identity, the second is the expected peer's public certificate. For mutual authentication exchange only the public certificates and reverse the roles on the viewer. Keep the existing tunnel secret, relay credentials and application token.

```pascal
Agent.OpenAgent(TunnelSecret, AgentIdentity, ViewerPublic);
// At the other endpoint, with the same invitation ID:
Viewer.OpenConsole(SessionID, TunnelSecret, ViewerIdentity, AgentPublic);
```

These calls occur in different applications. See [OpenDirect certificates](tunnel-certificates.md) for provisioning, the direct adapter signature, error handling and an end-to-end example.

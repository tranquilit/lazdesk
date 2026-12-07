# Authenticating OpenDirect endpoints with certificates

This guide applies to the mORMot2 snapshot supplied with LazDesk v0.4.1. It covers **end-to-end OpenDirect handshake signatures**, not HTTPS/TLS certificates. The relay needs no signing key and no change to the LazDesk v8 protocol. The API accepts mORMot's `ICryptCert` directly, so an application that already manages device certificates does not need to export them to files.

## 1. Understand the four independent credentials

| Credential | Who knows it | Purpose |
|---|---|---|
| `RelaySecret` | Relay, agent, console | REST authentication and derived encryption key for each WebSocket connection to the relay |
| `TunnelSecret` / `Secret` | Agent and console only | Shared-secret authentication and key derivation in the reciprocal OpenDirect handshake |
| `SignCert`, `VerifyCert` | Each endpoint has its own private signing identity and the expected peer's public certificate | Authenticate the signing identity in addition to possession of the shared secret |
| LazDesk `Token` | Authorized sharer and viewer | Application-level `Hello` authentication and subsequent permissions |

A relay session ID is a public routing identifier, not a credential. The signature is over mORMot's handshake (including its JSON metadata); subsequent binary messages use the established encrypted channel. The LazDesk transport requests `[toEcdhe]` and mORMot handles signature options and AES-GCM internally. Certificates do **not** replace the shared secret or the LazDesk authorization policy. Never distribute private keys or the end-to-end secret to the relay.

## 2. Supply certificates in reciprocal roles

| Endpoint | Local mORMot role | `SignCert` | `VerifyCert` |
|---|---|---|---|
| Sharing agent / LazDesk server | `TTunnelLocalClient` | Agent certificate and its private key | Trusted console certificate (public only) |
| Viewing console / LazDesk client | `TTunnelLocalServer` | Console certificate and its private key | Trusted agent certificate (public only) |

Both certificate objects are `ICryptCert` from `mormot.crypt.factory`. They should have `cuDigitalSignature` usage. A signing object needs a usable private key; a verification object needs the corresponding expected public key. An interface may wrap a provider-managed key without exporting it. The caller establishes trust, e.g. by provisioning a known public certificate through a trusted channel, or validating and selecting a peer leaf certificate using its existing PKI. This API does not discover peers' certificates or validate a CA chain for you. Do not pass an arbitrary CA certificate in place of the peer certificate. mORMot's `Verify` checks the supplied certificate against the received signature; its exact validation depends on the selected engine.

The lower-level API supports asymmetric signatures too. To authenticate the agent to the console only, the agent supplies `(AgentSign, nil)` and the console `(nil, AgentPublic)`. The opposite direction still relies on the shared secret. If one endpoint demands a signature, its peer must sign. mORMot includes the signing/verification choices in the handshake options; mismatches are rejected. Mutual signing is recommended for known device identities. Do not retry a rejected handshake without certificates.

## 3. Use your existing certificate objects

`OpenDirectTransport` takes two new optional trailing parameters, keeping the previous timeout position and defaults:

```pascal
uses
  mormot.core.base, mormot.crypt.factory, mormot.net.tunnel,
  lazdesk.transport, lazdesk.transport.direct;

// Tunnel: TTunnelLocal, Callback: ITunnelTransmit, Relay: ITunnelTransmit;
// SessionID: TTunnelSession, Secret: RawUtf8;
// SignCert, VerifyCert: ICryptCert; Transport: ILdTransport;
Transport := OpenDirectTransport(Tunnel, SessionID, Relay, Secret,
  10000, SignCert, VerifyCert);
```

This snippet assumes the host has registered the reciprocal tunnel callbacks and arranged rendezvous for `SessionID`, on an existing relay. It calls `TTunnelLocal.OpenDirect` with the certificate references directly. If you own the SOA rendezvous, keep `Callback := Tunnel` alive and keep the relay connection/service alive until all session and transport references have been closed. Do not manually `Free` a reference-counted `TTunnelLocal`. See [direct adapter](../reference/transport.direct.md) for all parameters, cleanup and security assertions.

The reference rendezvous wrapper handles registration, callback references, handshake, commit and rollback:

```pascal
// Agent: run after explicit local sharing authorization.
PeerID := 0;
Agent := TLdWebSocketTunnel.Create(Host, Port, RelaySecret, True);
try
  ID := Agent.PrepareAgent;
  // Publish ID through your invitation channel (not the private keys).
  // On the owner loop, wait in short intervals, rechecking authorization.
  if Agent.WaitForPeer(200) then
  begin
    Agent.OpenAgent(TunnelSecret, AgentSign, ConsolePublic);
    Require(Server.TryAddPeer(Agent.Transport, PeerID), 'Add signed peer');
    // Continue Server.Step while Agent remains alive.
  end;
  // In a real app keep Agent alive in a peer-ID -> tunnel map.
finally
  // Example scope ends here: remove the peer before freeing its tunnel.
  if PeerID <> 0 then Server.RemovePeer(PeerID);
  Agent.Free;
end;
```

Initialize `PeerID := 0` before entering this scope; repeat the bounded wait until peer arrival, cancellation or the invitation deadline. `PrepareAgent` returns a routing ID, not an opened transport. Only successful `OpenAgent`/`OpenConsole` makes `Transport` available. A full multi-peer lifecycle is in [application integration](integration.md).

On the viewer, with the matching routing ID and token:

```pascal
Console := TLdWebSocketTunnel.Create(Host, Port, RelaySecret, False);
Client := nil;
try
  Console.OpenConsole(ID, TunnelSecret, ConsoleSign, AgentPublic);
  Client := TLdRemoteClient.Create(Console.Transport, CreateProtocol,
    Sink, Token, lcJpeg, [lpView]);
  // Poll until disconnect; if deferred presentation is enabled,
  // also call Client.PresentPending on the LCL owner thread.
finally
  Client.Free;
  Console.Free;
end;
```

The tunnel retains the supplied certificate interfaces through mORMot. Do not mutate certificates while a tunnel is opening or active. Close and recreate the affected tunnel to rotate an identity; this does not require restarting other peers. The same `TTunnelLocal`/`TLdWebSocketTunnel` instance is one-shot. The 10-second handshake timeout applies per local mORMot handshake; REST calls can add latency. Do not block a GUI timer with unrelated work.

## 4. File-based mutual authentication in the reference applications

The server, client, `server_gui`, `synthetic_share` and `remote_snapshot` explicitly call `LoadTunnelCertificatesFromEnvironment` in tunnel mode. The relay and TLS listener mode do not use these variables. This is a convenience for demos and reference frontends, not an implicit policy in `OpenDirectTransport` or the tunnel wrapper.

| Variable | Required when certificates are configured | Meaning |
|---|---|---|
| `LAZDESK_TUNNEL_CERT_ALGO` | Yes | Registered `Cert(...)` factory name for both files, e.g. `syn-es256` or `x509-es256` |
| `LAZDESK_TUNNEL_SIGN_CERT` | Yes | Path to local certificate **with** its private key, loaded as `cccCertWithPrivateKey` |
| `LAZDESK_TUNNEL_VERIFY_CERT` | Yes | Path to the pinned peer public certificate, loaded as `cccCertOnly` |
| `LAZDESK_TUNNEL_KEY_PASSWORD` | If the private key is encrypted | Password passed to the certificate provider; not the relay/tunnel secret |

If all four are empty, reference applications retain the existing secret-only mode. Any partial configuration fails. The file loader checks the signing private key and both certificates' digital-signature usage; it loads both or returns neither. It never falls back to unsigned mode after a failure. The programmatic API permits the asymmetric policies described above and can mix providers; the convenience file loader uses one explicit algorithm for both files. Use `LoadTunnelCertificates(Algorithm, SignFile, VerifyFile, Password, SignCert, VerifyCert)` for an explicit, non-environment configuration. The file format is provider-specific: `syn-es256` uses mORMot's native certificate format; the internal X.509 engine accepts a combined PEM certificate/private key for `cccCertWithPrivateKey`, not arbitrary PFX/PKCS#12. Provider-managed keys, PKCS#12 or independently loaded key/certificate files should be loaded in the host and passed as `ICryptCert`.

### Generate test credentials without a PKI

Build the [tunnel_credentials](../assets/examples/tunnel_credentials.lpi) project ([Pascal source](../assets/examples/tunnel_credentials.lpr)). It uses `mormot.crypt.ecc`, creates a new `syn-es256` signing identity with digital-signature usage and saves a password-protected identity plus a public-only file. Use a private, non-shared directory. Existing files are refused; this is a single-process demo, not a race-safe key provisioning utility. Run separately on the agent and console with their own password (never publish it). On Unix, for example:

```sh
umask 077
read -rs LAZDESK_TUNNEL_KEY_PASSWORD
export LAZDESK_TUNNEL_KEY_PASSWORD
./tunnel_credentials agent
# On the other endpoint, with its own password:
./tunnel_credentials console
```

Copy only `agent.public` to the console and `console.public` to the agent, checking authenticity via an independent channel. Never copy either `.identity` to the other endpoint or to the relay. The utility reads back the two files to detect basic serialization errors. No certificate keys or example passwords ship in the repository.

### Run the complete synthetic network pair

Build `LazDeskRelay`, `synthetic_share` and `remote_snapshot`, using their LPI files or `python tools/build.py relay --mormot /path/to/mORMot2` and `python tools/build.py examples --mormot /path/to/mORMot2`. In all commands below use the executable paths from your build. Supply the two independent random secrets using the [transport guide](transports.md); only the relay secret goes to the relay.

Relay terminal:

```sh
./LazDeskRelay --bind=127.0.0.1 --port=8444
```

Agent terminal, with its own private-key password and the two secrets set:

```sh
export LAZDESK_TUNNEL_CERT_ALGO=syn-es256
export LAZDESK_TUNNEL_SIGN_CERT=/private/agent.identity
export LAZDESK_TUNNEL_VERIFY_CERT=/private/console.public
./synthetic_share tunnel 127.0.0.1 8444
```

The agent prints a relay routing ID and application token. In the console terminal, set its own private-key password and the same two independent secrets, then:

```sh
export LAZDESK_TUNNEL_CERT_ALGO=syn-es256
export LAZDESK_TUNNEL_SIGN_CERT=/private/console.identity
export LAZDESK_TUNNEL_VERIFY_CERT=/private/agent.public
# Set LAZDESK_DEMO_TOKEN securely to the displayed token, and ID to routing ID.
./remote_snapshot tunnel 127.0.0.1 8444 "$ID" jpeg
```

Expected: the client writes `remote.ppm`, prints the layout and closes. The server sees a peer disconnect; both have zero local forwarding ports. For GUI testing start `server_gui` in the agent environment and `LazDeskClient` in the console environment; select OpenDirect, apply capture, authorize sharing, enter the ID/token and JPEG. The GUI agent loads the configured credentials for each invitation; a production host selects its expected peer certificate per invitation rather than using a single environment pin for every viewer.

Negative test: use a different public certificate on one side while keeping the correct tunnel secret. The verifier must reject the handshake, expose no usable transport, and must not reach LazDesk `Hello`. Restore the correct public certificate and prepare a fresh invitation. A missing signature or mismatched role also fails. To test all cases, run `python tools/build.py tunnel --mormot /path/to/mORMot2`; the test program exercises mutual signatures, each wrong-peer direction, missing signature, one-way signing, file loading and the original secret-only tests. These new Pascal regressions have not been executed in the delivery environment.

## 5. Diagnose a failure at the correct layer

| Failure | Check |
|---|---|
| Unknown certificate algorithm | Provider unit is linked/registered; `Cert(Algorithm)` returns non-nil |
| Cannot load signing identity | File format, password, key presence and `cuDigitalSignature`; choose the correct factory |
| Cannot load peer certificate | Correct public file, not a private key or CA bundle; digital-signature usage |
| OpenDirect handshake failed / timeout | Same routing ID and tunnel secret, opposite tunnel roles, corresponding signature options and public keys, certificate validity and compatible mORMot snapshot |
| Tunnel succeeded, LazDesk denied | Application token, protocol v9, codec, `lpView` permission and desktop guard |
| Tunnel succeeds but no image | Poll/Step, capture sample availability, codec and presentation queue; see [troubleshooting](../technical/troubleshooting.md) |

Keep credential files, password and token out of logs. A wrong certificate cannot be repaired by disabling verification; correct provisioning is required. The demo relay's group membership is still not a production ACL or revocation mechanism. Certificate renewal/revocation policy and trusted identity selection belong to the host application.

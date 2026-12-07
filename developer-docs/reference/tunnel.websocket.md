# WebSocket tunnel rendezvous

`lazdesk.tunnel.websocket` owns one outgoing SOA WebSocket client, the tunnel callback reference, a role-specific `TTunnelLocal` and an opened `ILdTransport`. One instance per invitation/peer; it is not a relay server or a desktop session. All application calls are on one owner thread; the WebSocket-closed callback only marks a disconnected flag.

## Constructor and credentials

| Parameter | Meaning |
|---|---|
| `Host` | Relay host/IP, not the remote desktop host. Nonempty. |
| `Port` | Decimal string, 1–65535; `LD_TUNNEL_PORT='8444'` is the reference relay default. |
| `RelaySecret` | 64 hexadecimal characters, randomly generated independently of the tunnel secret. REST login and derived WebSocket key. |
| `Agent` | True for the desktop-sharing endpoint (`TTunnelLocalClient`); False for viewer (`TTunnelLocalServer`). |

`RequireHexSecret(Value, Name)` checks syntax, not entropy; Name is a diagnostic label. `RelayWebSocketKey` derives a separate key using SHA-256. `Create` may raise for invalid configuration, upgrade failure, authentication failure or missing service. A failed constructor has no reusable object.

## State and methods

| Method | Contract |
|---|---|
| `PrepareAgent` | Agent only, once; registers callback and returns nonzero routing ID. Transport is still nil. |
| `WaitForPeer(TimeoutMS)` | Agent only after prepare; nonnegative milliseconds; zero is a poll. True means peer started handshake, not authenticated. |
| `OpenAgent(Secret,SignCert=nil,VerifyCert=nil)` | Agent after successful wait; same 64-hex tunnel secret as viewer; complete reciprocal handshake and commit. |
| `OpenConsole(Session,Secret,SignCert=nil,VerifyCert=nil)` | Viewer accepts existing nonzero ID then performs handshake and commits. |
| `Alive` | True while outgoing WebSocket and underlying tunnel remain usable; can also be true while waiting. |
| `IsDirect` | True for opened encrypted transport with both mORMot ports zero and no forwarding thread. |
| `Transport` / `Session` | Borrowed interface / public routing ID; Transport nil before successful open, Session reset on close. |
| `Close` / `Free` | Close transport, notify peer, rollback any reservation, stop REST callbacks and release references; no automatic reconnect. |

`SignCert` is an `ICryptCert` with the local signing key; `VerifyCert` is the expected peer public certificate, not a CA bundle. Both are optional and passed through to [OpenDirectTransport](transport.direct.md). The caller establishes trust and provisions the reciprocal pair. The wrapper verifies the shared-secret format, opens an encrypted direct transport and commits only after local success; failure closes/rolls back the tunnel, with no unsigned retry. mORMot stores the certificate interfaces. The relay never needs the private keys.

The reference invitation window `LD_TUNNEL_WAIT_MS=120000` is managed by the caller; `LD_TUNNEL_HANDSHAKE_MS=10000` configures the handshake and client timeouts. Do not equate these with a complete GUI latency guarantee. A host should check consent and the guard while waiting, after the handshake and before adding the peer.

## File configuration helpers

`LoadTunnelCertificates(Algorithm, SignFile, VerifyFile, Password, out SignCert, out VerifyCert)` explicitly loads a local private identity and a peer public certificate using one registered mORMot factory. All-empty configuration returns two nil interfaces; partial/invalid configuration raises and does not expose a half-loaded pair. It checks private-key availability and digital-signature usage. The host must independently trust the peer file. `LoadTunnelCertificatesFromEnvironment` uses the four documented `LAZDESK_TUNNEL_*` variables; only the reference applications call it automatically in tunnel mode. The transport does not read the environment itself during opening. See [certificate guide](../guides/tunnel-certificates.md) for all variable names, supported file modes, examples and negative tests.

```pascal
Tunnel := TLdWebSocketTunnel.Create(Host, '8444', RelaySecret, True);
try
  ID := Tunnel.PrepareAgent;
  // Publish ID. Repeat bounded waits until deadline/cancellation.
  if Tunnel.WaitForPeer(200) then
    Tunnel.OpenAgent(TunnelSecret, LocalSign, PeerPublic);
  // Keep the object alive while any LazDesk peer uses Tunnel.Transport.
finally
  // Close the application session before this owner.
  Tunnel.Free;
end;
```

For a real peer map and repeated invitations see [integration](../guides/integration.md).

## Transfer tunnel ownership

After successfully opening a tunnel, `OwnOpenDirect(var Tunnel)` returns an `ILdConnection` and sets the original object variable to nil. The connection closes and frees the tunnel on release. This is suitable for `TLdSharing.TryAddConnection` or `TLdViewer.Connect`. Pass an optional queue budget to the tunnel constructor to share inbound mailbox limits across peers. Certificate arguments and the relay rendezvous protocol are unchanged.

## SDK admission (0.7.0)

`StartOpenDirect` returns `ILdOpenDirectInvite`, which also implements `ILdConnectionAttempt`. Use `Invite as ILdConnectionAttempt` with `Sharing.QueueConnection` or `Viewer.BeginConnect`. An agent can retain `Invite` to read `Session`, but must not call `Connection` or `Cancel` after queuing. `TakeConnection` is single-use, and `Cancel` cannot close a successfully transferred connection. The legacy `Connection` accessor remains available for applications implementing their own rendezvous. It is not a one-shot transfer; do not combine the two modes. The worker retains the certificates for the handshake; do not concurrently mutate them. See the [SDK guide](../guides/sdk.md).

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.tunnel.websocket.pas) · interface ends before line 125.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  SysUtils,
  mormot.core.base,
  mormot.crypt.factory,
  mormot.net.tunnel,
  mormot.rest.http.client,
  lazdesk.transport,
  lazdesk.transport.buffered,
  lazdesk.core;

const
  /// Default REST/SOA root for the LazDesk tunnel relay.
  LD_TUNNEL_ROOT = 'lazdesktunnel';
  /// Default relay listening port expressed as text.
  LD_TUNNEL_PORT = '8444';
  /// Maximum agent rendezvous wait in milliseconds.
  LD_TUNNEL_WAIT_MS = 120000;
  /// OpenDirect handshake timeout in milliseconds.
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
    /// Create a relay WebSocket connection for the agent or console role.
    constructor Create(const Host, Port, RelaySecret: RawUtf8; Agent: Boolean;
      const QueueBudget: ILdQueueBudget = nil);
    /// Close the tunnel and release its owned relay connection.
    destructor Destroy; override;
    /// agent: register a pending session and share its public routing ID
    function PrepareAgent: TTunnelSession;
    /// agent: wait for the console to start its handshake (bounded wait)
    function WaitForPeer(TimeoutMS: Integer): Boolean;
    /// agent: finish the reciprocal handshake after WaitForPeer succeeded
    procedure OpenAgent(const Secret: RawUtf8; const SignCert: ICryptCert = nil;
      const VerifyCert: ICryptCert = nil);
    /// console: accept a previously prepared session and initiate handshake
    procedure OpenConsole(Session: TTunnelSession; const Secret: RawUtf8;
      const SignCert: ICryptCert = nil; const VerifyCert: ICryptCert = nil);
    /// Report whether the tunnel and its relay connection are still usable.
    function Alive: Boolean;
    /// ports must both be zero and there must be no forwarding thread
    function IsDirect: Boolean;
    /// Close the tunnel and its owned relay connection, rolling back pending rendezvous if needed.
    procedure Close;
    /// Current relay-assigned tunnel session identifier.
    property Session: TTunnelSession read FSession;
    /// Established LazDesk message transport, available after successful OpenDirect handshake.
    property Transport: ILdTransport read FTransport;
  end;

  /// One-shot async rendezvous. The transport is created, used and destroyed
  // on a single I/O worker; the application polls these immutable snapshots.
  // Certificates must not be modified or used concurrently by the host.
  ILdOpenDirectInvite = interface
    ['{D69D0193-0CBB-4BCE-956B-3C6011A641F3}']
    /// Return the relay session ID once assigned; zero means not yet available.
    function Session: TTunnelSession;
    /// Report whether the invitation's connection is still pending.
    function Pending: Boolean;
    /// Return a reference to the live connection, or nil while unavailable.
    // - This does not transfer ownership; use ILdConnectionAttempt.TakeConnection.
    function Connection: ILdConnection;
    /// Return the invitation or connection failure diagnostic.
    function LastError: string;
    /// Cancel the pending invitation; do not close a transferred connection.
    procedure Cancel;
  end;

/// Start an asynchronous agent or console rendezvous, with optional certificate credentials and
// budget.
function StartOpenDirect(const Host, Port, RelaySecret, Secret: RawUtf8;
  Agent: Boolean; Session: TTunnelSession;
  const SignCert: ICryptCert = nil; const VerifyCert: ICryptCert = nil;
  const Budget: ILdQueueBudget = nil): ILdOpenDirectInvite;

/// Transfer ownership of an already authenticated tunnel to a connection.
// On success Tunnel is nil; on failure the caller still owns it.
function OwnOpenDirect(var Tunnel: TLdWebSocketTunnel): ILdConnection;

/// example credentials are independent 256-bit random values, hex encoded
// - checking format does not establish entropy: generate with a CSPRNG
procedure RequireHexSecret(const Value: RawUtf8; const Name: string);
/// Derive the relay WebSocket authentication/encryption key from the relay secret.
function RelayWebSocketKey(const Secret: RawUtf8): RawUtf8;

/// Opt-in file loader for the reference applications. Both files or neither.
// - Algorithm is a registered mORMot certificate factory name (e.g. syn-es256
//   or x509-es256). SignFile contains the local certificate AND private key;
//   VerifyFile contains the pinned remote certificate only, not a CA bundle.
// - the host must establish trust in VerifyFile independently of the relay
// - no implicit loading or downgrade is performed by OpenAgent/OpenConsole
procedure LoadTunnelCertificates(const Algorithm: RawUtf8;
  const SignFile, VerifyFile: TFileName; const Password: SpiUtf8;
  out SignCert, VerifyCert: ICryptCert);
/// Explicit reference-app configuration (see developer guide).
procedure LoadTunnelCertificatesFromEnvironment(out SignCert, VerifyCert: ICryptCert);
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdOpenDirectOpener.Create` | 182 | — | ELazDesk: Invalid invitation |
| `TLdOpenDirectConnection.Create` | 350 | — | ELazDesk: OpenDirect tunnel is not connected |
| `RequireHexSecret` | 390 | — | ELazDesk |
| `LoadTunnelCertificates` | 408 | — | ELazDesk: Cannot load pinned tunnel peer certificate; ELazDesk: Cannot load tunnel signing certificate and key; ELazDesk: Specify certificate algorithm, signing identity and peer certificate; ELazDesk: Tunnel peer certificate requires a public digital-signature key; ELazDesk: Tunnel signing certificate requires a digital-signature private key; ELazDesk: Unsupported tunnel certificate algorithm |
| `TLdWebSocketTunnel.Create` | 451 | — | ELazDesk: Invalid relay host or port; ELazDesk: Relay ITunnelAgent unavailable; ELazDesk: Relay ITunnelConsole unavailable; ELazDesk: Relay WebSocket upgrade failed: ; ELazDesk: Relay authentication failed |
| `TLdWebSocketTunnel.PrepareAgent` | 524 | — | ELazDesk: Agent tunnel is not available for preparation; ELazDesk: Relay refused to prepare session |
| `TLdWebSocketTunnel.WaitForPeer` | 534 | — | ELazDesk: Invalid agent wait |
| `TLdWebSocketTunnel.OpenAgent` | 561 | — | ELazDesk: No pending console handshake |
| `TLdWebSocketTunnel.OpenConsole` | 569 | — | ELazDesk: Invalid console tunnel session; ELazDesk: Relay refused session ID (unknown or expired) |

<!-- END GENERATED API -->

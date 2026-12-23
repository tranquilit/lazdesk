# Examples

All ten projects have Lazarus `.lpi` and `.lpr` entry points. The default preview
is synthetic, so no user's desktop is acquired by accident. The reference native
applications require explicit local startup and consent.

| Example | What it demonstrates |
|---|---|
| `capture` | Save an authorized capture as PPM (`capture synthetic 0 out.ppm`) |
| `preview` | Local LCL preview (`preview synthetic-dual` or explicit native backend) |
| `encoding` | JPEG encode/decode without any transport |
| `memory_session` | Local sharing/viewer pair, audit, RTT and video/session throughput |
| `server` | Same small LCL reference assisted host as LazDeskServer |
| `client` | Same small LCL reference viewer as LazDeskClient |
| `opendirect` | Reuse an existing authenticated mORMot2 WebSocket/SOA service |
| `advanced_sharing` | Two memory peers, independent preview, live video settings |
| `multimonitor` | One synthetic session, selectable root viewport and detached interactive display window |
| `video_file` | Optional standalone synthetic recording and playback |

## Reference server/client

The reference server and client (and these two corresponding examples) accept
command-line options only. See [Command lines](../docs/CLI.md) for all parameters.
TLS is enabled by default:

```sh
server --tls-cert=server.pem --tls-key=server.key
client --host=localhost --tls-ca=ca.pem --token=INVITATION_TOKEN
```

For an isolated test with synthetic pixels and no certificate:

```sh
server --backend=synthetic --no-tls
client --no-tls --token=INVITATION_TOKEN
```

Start the server explicitly; click Invite, verify the helper identity and
transmit the single-use token privately before launching the client. View consent
and control consent remain separate. Use Stop all to revoke and close. A native
preview may show the assistance window itself. The standalone demo is not
intended for public Internet exposure, nor does it register OS notifications
automatically. Cleartext mode exposes the token, images and inputs to network
observers; use only for tests.

## Embedded OpenDirect

Run `LazDeskRelay` with a randomly generated 64-hex relay secret. The relay and
the example use mORMot2 encrypted WebSockets and OpenDirect, not TLS. Use
independent relay/tunnel secrets and a unique high-entropy demo token. See
[Command lines](../docs/CLI.md#opendirect-and-existing-mormot2-websocket) for
optional mutually pinned certificate parameters.

```sh
LazDeskRelay --relay-secret=RELAY_SECRET
opendirect agent 127.0.0.1 8444 --relay-secret=RELAY_SECRET --tunnel-secret=TUNNEL_SECRET --token=DEMO_TOKEN
opendirect console 127.0.0.1 8444 SESSION_ID snapshot.ppm --relay-secret=RELAY_SECRET --tunnel-secret=TUNNEL_SECRET --token=DEMO_TOKEN
```

Replace the placeholders with generated values. The agent shares synthetic
pixels only. The example uses a synchronous handshake and the host owns the
WebSocket after LazDesk closes its channel. It must not be used as an unattended
native assistance service. Command-line credentials may be visible to local
process inspectors and shell history.

## Multi-monitor viewer

Open `multimonitor.lpi` and run it. The synthetic desktop is local and uses
no native injection or network connection. Select First display, Open second
window, or Entire desktop. Close the secondary window to leave the root session
active. See [Multiple interactive windows](../docs/QUICKSTART.md#multiple-interactive-windows)
for the same integration with any established transport.

### Autonomous capture engine

`capture_engine.lpr` opens independent view-only source workers and reports
sample metadata without saving pixels or creating a network connection. Example:
`capture_engine x11 1 2` (adjust indices to the actual authorized desktop).
See [Capture engine](../docs/CAPTURE_ENGINE.md).

# Configuration reference — applications

Source: `applications/server/LazDeskNextServer.lpr`, `applications/client/LazDeskNextClient.lpr`, `applications/relay/LazDeskNextRelay.lpr`. Options below are taken from the actual argument readers, including options omitted from `--help`. They are not a separate configuration file or API.

## Server: capture and media

Use `--name=value` for values and `--flag` for switches (no spaces around `=`). Unknown arguments are not exhaustively rejected by the reference parser. Numeric values are parsed with `StrToInt`; invalid numbers can raise `EConvertError`. Start from the default, change one option at a time.

| Option | Default | Meaning / constraints |
|---|---|---|
| `--help` | off | Print help and exit |
| `--list-monitors` | off | Native display inventory, then exit |
| `--backend=NAME` | `auto` | `auto`, `gdi`, `dxgi`, `x11`, `wayland`, `sck`, `synthetic`, `synthetic-dual`; OS registration applies |
| `--monitor=N` | `0` | Nonnegative native index; Wayland portal decides; 0 means virtual desktop on Windows/X11, primary on macOS |
| `--fps=N` | `10` | Maximum capture cadence, 1–60 |
| `--codec=NAME` | `jpeg` | `jpeg`, `raw`, `rle`, `h264` (must match client) |
| `--quality=N` | `80` | JPEG 1–100; ignored by RAW/RLE |
| `--jpeg-backend=NAME` | `auto` | `auto`, `turbojpeg`, `pascal` |
| `--jpeg-threads=N` | `3` | 1–8 region workers including caller; 1 sequential |
| `--h264-encoder=NAME` | `auto` | Bridge encoder name; actual device/codec availability varies |
| `--h264-device=DEVICE` | empty | Bridge device selector |
| `--h264-kbps=N` | `4000` | 128–100000 kbit/s |
| `--full-frames` | off | Disable differential video; H.264 already uses full frames |
| `--sync-video` | off | Disable async encoding; H.264 reference app is synchronous |
| `--no-tile-cache` | off | Disable versioned tiles, not ordinary deltas |
| `--tile-size=N` | `256` | 64–1024 for async cache; may increase internally to respect patch bound |
| `--async-capture` | off | Opt-in native owner worker: `synthetic`, `synthetic-dual`, Windows GDI/DXGI, X11. Native RPC may wait behind acquisition; no Wayland/macOS |
| `--min-fps=N` | absent | Enable shared adaptive rate; 1 through configured FPS |
| `--min-quality=N` | `0` (when adaptation enabled) | Requires `--min-fps`; 0 means FPS-only, otherwise encoder quality interface and <= initial quality |

## Server: recording and measurements

| Option | Default | Meaning |
|---|---|---|
| `--record=FILE.ldrec` | absent | Record authorized prepared source images, cursor and connection/control markers; JPEG Pascal async recorder; reject existing file and `.part` |
| `--record-mouse` | off | Record authorized logical mouse events |
| `--record-keys` | off | Record keyboard events |
| `--record-text` | off | Record Unicode events and receipts |
| `--stats` | off | Print capture/encode/ACK timing, worker and recorder queue counters every five seconds |

Recording tracks require `--record`. Input data is sensitive; reference recordings are cleartext. No clipboard content or global input hook. See [remote recording](../reference/recording.session.md).

## Server: permissions and transports

| Option | Default | Meaning / constraints |
|---|---|---|
| `--control` | off | Grant keyboard and mouse; requires native injector |
| `--shared-control` | off | Multiple controllers; requires `--control` |
| `--clipboard` | off | Grant read/write text clipboard separately from control |
| `--allow-unverified-session` | off | Accept only unavailable (`lsUnsupported`) guard, not denied/revoked access |
| `--no-session-guard` | off | Linux only; explicitly disable logind checks; mutually exclusive with preceding flag |
| `--bind=ADDRESS` | `127.0.0.1` | WebSocket listener bind, irrelevant for tunnel mode |
| `--port=PORT` | `8443` | WebSocket port |
| `--cert=FILE` | empty | TLS server certificate |
| `--key=FILE` | empty | TLS private key |
| `--no-tls` | off | Explicit unencrypted test mode on any bind; incompatible with `--relay` |
| `--relay=HOST` | empty | Use outgoing OpenDirect via relay instead of listener |
| `--relay-port=PORT` | `8444` | Relay rendezvous port |

`LAZDESK_TLS_PASSWORD` supplies an encrypted key's password. TLS listener uses max 4 clients in the reference program; core server limit is 8 sessions. `LAZDESK_RELAY_SECRET` and `LAZDESK_TUNNEL_SECRET` are independent 64-character random hex strings for tunnel mode.

The local operator must type `SHARE` before the capture starts. The application generates a new token. Enter revokes all sessions and ends the foreground share. `--control` cannot be used with a synthetic source in this app because it requests a native injector from the capture; use the mock-input memory tutorial instead.

> **Security:** default is verified TLS; `--no-tls` intentionally has no loopback restriction but transmits everything in cleartext. Only isolated trusted tests. Explicitly stop the share before leaving a desktop when using a guard override. Do not combine missing verification with untrusted networks.

## Viewer options

Open `applications/client/LazDeskNextClient.lpi`. Labels in the current reference GUI are French.

| Control | Default | Purpose |
|---|---|---|
| `Serveur` | `127.0.0.1` | WebSocket server or tunnel relay host |
| `Port` | `8443` | Relay mode selects `8444` when toggled from default |
| `CA (vide = systeme)` | empty | CA file for verified TLS; blank uses backend/system trust |
| `Token` | empty | Server-generated token (cleared after connect) |
| Codec | `JPEG` | JPEG / H264 / RAW / RLE |
| `Demander le controle` | unchecked | Initial control intent; toggles dynamic control after auth |
| `Presse-papiers` | unchecked | Request read/write clipboard capabilities at connection |
| `Lire distant` / `Envoyer texte` | — | Manual clipboard read / write |
| `Sans TLS` | unchecked | Explicit cleartext, disabled in tunnel mode |
| `Tunnel mORMot2 (OpenDirect)` | unchecked | Outgoing connection to relay |
| `ID session relais` | empty | Public routing ID shown by sharing agent |
| `Clavier distant` | unchecked | On: logical VK key mode; off: local UTF-8 text commits plus necessary nonprinting keys |
| Display selector | whole desktop | Individual display, complete surface, custom fusion |
| `Detacher ecran` | — | Separate view on same decoded surface |
| `Plein ecran (F11)` | — | Toggle active local window full-screen; Ctrl+F11 may go to remote |
| `Fusion...` | — | Select displays; gaps remain black |
| `Repartir ecrans` | — | Assign first remote display to main viewer and subsequent displays to remaining local monitors; closes existing detached views |
| `Presse-papiers auto` | unchecked | Opt-in bidirectional text synchronization using granted permissions; manual buttons disabled while connected |
| `Enregistrer LDREC` | unchecked | Choose a new recording path on connect; publish on disconnect |
| `Souris` / `Touches` / `Unicode` | unchecked | Optional input tracks for viewer recording, explicit sensitive-data confirmation |
| `Connexion` / `Fermer` | — | Connect / disconnect |

Decoder worker enabled except H.264. Deferred presentation is enabled unless `LAZDESK_DEFER_PRESENTATION=0`. `LAZDESK_RAW_IMAGE=0` disables optimized LCL import/DIB path for diagnostic comparison. Windows GDI adapter additionally reads `LAZDESK_GDI_32BIT=1`, `LAZDESK_GDI_CAPTUREBLT=1`, `LAZDESK_GDI_FAST_SCALE=1`; these are diagnostic/native tuning switches, not portable session settings.

## Relay

`LazDeskNextRelay --bind=127.0.0.1 --port=8444` is the default. `--generate-secret` prints a random hex secret and exits. Set only `LAZDESK_RELAY_SECRET` on the relay; never give it the end-to-end tunnel secret or the LazDesk token. This demo relay is for a trusted group, not a production device identity or ACL service.

## Programmatic configuration

The API is more flexible than these applications. [Capture](../reference/capture.md), [native context](../reference/platform.native.md), [session](../reference/session.md), [network](../reference/transport.websocket.md) and [recording](../reference/recording.md) pages describe exact parameters, return values and exceptions. For no-network example parameters see [example catalog](examples.md).

Viewer `REC a la connexion` starts recording before polling; `Demarrer REC` / `Arreter REC` starts/stops while connected. Select input tracks before attaching; a failed/overflowed file stays `.part`. `Envoyer raccourci` sends the selected grouped key sequence and displays its receipt.

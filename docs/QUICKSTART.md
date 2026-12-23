# Quick start

## Options

`lazdesk.options.DefaultOptions`: backend `auto`, monitor 0 (primary/portal),
15 FPS, JPEG quality 80, 1920x1080 maximum, cursor included, control disabled.
Monitor -1 means the entire authorized surface, positive indexes refer to the
latest display list. A selection that is unavailable must not fall back to another
monitor. The Wayland portal may expose an opaque authorized surface. `EnableDelta`,
`TileSize` (fixed at 128 by default), `KeyFrameInterval` (10000 ms),
`Adaptive`, `JpegThreads` and `SeparateCursor` are covered in [Streaming](STREAMING.md). Backend, cursor mode, native control capability,
tile size and the channel acceptance policy are fixed at Start. `Monitor`,
`FPS`, `Quality` and `Options` allow live changes, with a new epoch on geometry/codec parameter changes. Raising FPS may
not raise a native source's initial acquisition rate.

## Local capture and preview

Use `lazdesk.platform.native` to register native services, `lazdesk.sharing`,
`lazdesk.options`, `lazdesk.render` and `lazdesk.renderer.lcl` for an LCL view.

```pascal
Sharing := TLdSharing.Create(DefaultOptions);
Sharing.Start;
Sharing.SetPreview(CreateLclRenderer(PreviewView));
// Timer:
Sharing.Step;
Displays := Sharing.Displays;
```

No network service is needed. On Linux X11, the native guard is now part of the
Pascal binary; no `liblazdesk_session.so` is needed. See [Linux X11](PLATFORMS.md#linux-x11).
`SetPreview(nil)` clears and disables it. For an
independent preview, use `SetPreview(Sink, Monitor, MaxW, MaxH, FPS)`.
For raw pixels, use `ILdCapture.Next` or `AcquireSample` and `SelectFrame` with
an explicitly authorized source; see `capture.lpr`. The facade enforces a native
guard or explicit trusted host source; a low-level source alone is not consent.

## Sharing status

Read `Sharing.Status` at any time while the object is alive. `SharingStatusText`
returns a display label. For example, on the owner thread of a GUI:

```pascal
if Sharing.Status in [lssRunning, lssPaused, lssSuspended] then
  Sharing.Step;
StatusLabel.Caption := SharingStatusText(Sharing.Status);
if Sharing.Status in [lssRevoked, lssFailed] then
  StatusLabel.Caption := StatusLabel.Caption + ': ' + Sharing.LastError;
```

`lssSuspended` means temporary desktop loss. Keep calling `Step` and handle
`lsAgain` as pending. The share automatically resumes after verification.
A running context need not have clients. `Pause` suspends remote publication
and control, but `Step` must continue for local preview and protocol work.
`Resume` returns to Running; old control grants are not restored. Stop is
idempotent and terminal. Do not call Start again after Stopped, Revoked or
Failed; create a new `TLdSharing`. `Start` may raise, and its status then
becomes Failed. Stop before Start also closes the context.

Only Status itself is an atomic cross-thread snapshot; other reads and all
mutations belong to the owner thread. A retained revocation interface can
signal authorization loss from any thread, but the terminal state changes
when the owner processes it. See [architecture](ARCHITECTURE.md#sharing-lifecycle).

## Consent and connection

After the host has verified the identity and obtained viewing consent, attach a
protected logical connection. `AddPeer` is not a remote-callable method.
Generate an invitation using `lazdesk.security.mormot.RandomToken`; keep it private,
unique to the peer and short lived. Use the same token on the viewer. Authentication
expires after ten seconds once attached. The reference server consumes an invitation
on the first connection; the host should not treat an unverified label as identity.

```pascal
Options := DefaultOptions;
Options.AllowControl := True; // capability, NOT permission
Sharing := TLdSharing.Create(Options);
Sharing.Start;
PeerID := Sharing.AddPeer(Connection, Token, HostVerifiedIdentity);
// Owner thread: Sharing.Step;
// Inspect Sharing.Peers; when a helper requests control, ask the local user.
Sharing.GrantControl(PeerID, LocalConsent);
```

Grant is exclusive; keyboard/mouse concern the whole native session, even when
only one monitor is shared. Only grant after a presented image and request. The
viewer sends inputs against the last accepted presentation. `Sharing.RemovePeer`
revokes viewing; `Pause` revokes control and stops remote publication; `Resume`
requires a new grant. `Stop` is terminal. Free the facade before destroying its
native context; LCL sinks automatically detach from destroyed views.

`Sharing.EnableClipboard` before Start enables native clipboard capability; use
`SetPermissions` with separate `lpClipboardRead` / `lpClipboardWrite` local grants.
The viewer offers `RequestClipboardRead`, `RequestClipboardWrite`,
`TakeClipboardReply`, `SendText`, `SendShortcut`. These are explicit operations,
not automatic synchronization. Clipboard backend availability varies.

### Clipboard capability, permission and operation

`EnableClipboard` opens native services at Start, not a remote grant. Every
new peer initially has only `lpView`. The assisted host may grant or withdraw
`lpClipboardRead` (read the assisted desktop's clipboard) and
`lpClipboardWrite` (replace the assisted desktop's clipboard) independently
using `SetPermissions`. This method replaces the full permission set, so keep
`lpView` and preserve any other intended permissions. `GrantControl` grants
keyboard and mouse only; releasing control does not revoke clipboard rights.
The server denies clipboard requests while paused or unauthorized. These
rights cover the desktop clipboard, not an individual shared monitor.

The viewer calls `RequestClipboardRead` or `RequestClipboardWrite(Text)`.
An `lsOk` return means the request was sent, not that the native operation
succeeded. Continue calling both facades' `Step` methods and consume the
reply with `TakeClipboardReply(Status, Text)` before starting another request.
A successful read returns UTF-8 text; a successful write returns an empty
reply body. Only one request/reply slot exists per viewer. A read does not
write the viewer machine's clipboard automatically: host application code
must perform that step if desired. Neither a clipboard transfer nor a
keyboard text commit implicitly presses Ctrl+V. Text is limited to 64 KiB
of valid UTF-8, excluding embedded NUL. No files, images or rich formats.
The audit records operation sizes/results, not clipboard contents.

The native X11 backend may need several Pump/ReadText calls; its busy/no-text
results map to `lsAgain`. The current facade replies immediately and does not
track the pending native read by peer. It also does not periodically pump the
X11 selection owner between requests. These are known integration limitations:
qualification of X11 reads/writes, per-peer transaction ownership/cancellation,
and owner-thread pumping are needed before relying on native clipboard transfer.
The reference server enables capability when native control is enabled, but
has no clipboard permission UI. The portable SDK allows explicit local grants.

### Keyboard input in the LCL viewer

`TLdRemoteView` uses `TLdKeyboardState` from `lazdesk.input` to separate logical
key transitions (`SendInput`) from UTF-8 keyboard commits (`SendText`). Normal
printable characters, composed characters and AltGr characters are sent as
text; navigation and Ctrl/Alt/Meta shortcuts are sent as keys. The UI leaves
printable KeyDown events available for `OnUTF8KeyPress` and does not send a
matching physical key-up for a text-only press. Native right-Alt state and
`ssAltGr` identify AltGr when the widgetset exposes them. When only Ctrl+Alt is
reported, the printable key is deferred: a valid UTF-8 commit wins; otherwise
the pending physical key is sent before the next key transition or pointer
button/wheel event. Focus loss discards the pending key and resets held input.
This deliberately delays a genuinely ambiguous shortcut until that boundary.
A widgetset that does not distinguish right Alt from left Alt and only reports
Alt cannot reliably distinguish AltGr from an Alt accelerator. Real widgetset
and native injection tests remain necessary. `SendText` directly accepts UTF-8
without using the local or remote clipboard (maximum 64 Unicode scalars).

## Reference applications and TLS

All reference application settings are command-line parameters. See
[Command lines](CLI.md) for the complete syntax and examples. TLS remains the
default; both transport and local facade must explicitly opt in to cleartext
with `--no-tls` in the reference GUI apps (test-only). In embedded code use
`Options.AllowUnprotected` before Start and `Viewer.AllowUnprotected` before
Connect, in addition to `UseTLS=False` on the WebSocket functions. Neither
option changes consent, authentication or audit requirements.

## Reuse a host WebSocket

The host prepares or accepts a fresh mORMot2 `TTunnelLocal` via its existing
`ITunnelOpen` service and callback. Use `lazdesk.transport.embedded`:

```pascal
Connection := OpenEmbeddedConnection(Tunnel, SessionID, Relay, TunnelSecret,
  SignCert, VerifyCert);
PeerID := Sharing.AddPeer(Connection, Token, HostVerifiedIdentity);
Connection := nil;
```

This owner retains the tunnel callback and relay until closure. The host retains
its REST/WebSocket object. Closing the logical channel must not close the host
WebSocket. Handshake is synchronous; use the host's network worker as appropriate.
Both endpoints must participate. The demo `opendirect.lpr` retains the host and
checks a SOA call after the LazDesk channel closes; its execution is pending.
`StartOpenDirect` also remains available for a standalone network setup. No
separate session thread is imposed. Use `ILdTransport` for custom ordered channels;
`Security` must describe actual verified protection. A local-memory transport
must not be relabelled as a remote secure channel.

## LCL viewer

`TLdRemoteView` owns a `TLdViewer`; connect and drive Step on the LCL owner thread.
Mouse coordinates are mapped automatically, key events and UTF-8 commits are
forwarded only with consent; Shift+wheel represents horizontal scrolling. Click
a view to focus it. Focus loss releases held keys/buttons without revoking the
grant; `RequestControl(False)` explicitly withdraws it. The portable viewer can use any
`ILdFrameSink` supporting `ILdFrameClearSink`. ACK is sent after sink acceptance,
not proof that a physical screen refresh occurred.

`Step` does bounded message work, but custom inline guards, synchronous transport
send, encoding, modal UI and shutdown may still block. The core is not a hard
real-time runtime. Do not call mutation methods from callbacks or concurrently.

## Multiple interactive windows

The assisted host must authorize the entire capture (`Options.Monitor := -1`
before Start, or `Sharing.Monitor := -1` after an explicit local selection).
Only the transmitted displays appear in `Viewer.Layout.Items`. Each item has a
stable backend-provided ID for the current topology, a name, native dimensions
and its rectangle in the transmitted pixel surface. An opaque portal surface
has no physical display IDs. A single-display share exposes no other screens.

Use the existing root `TLdRemoteView` and its established connection. After Step
has received the layout and frame:

```pascal
Layout := RootView.Viewer.Layout;
if Length(Layout.Items) >= 2 then
begin
  RootView.ShowDisplay(Layout.Items[0].Id);
  DisplayWindow := TLdRemoteForm.CreateDisplay(Owner, RootView, Layout.Items[1].Id);
  DisplayWindow.Show;
end;
// One timer only: RootView.Viewer.Step;
```

`ShowDesktop` restores the full transmitted surface. For an embedded view in a
custom form use `TLdRemoteView.CreateMirror(Form, RootView)`, assign Parent and
Align, and call `ShowDisplay(ID)`. `TLdRemoteForm` owns its mirror, uses caFree on
close, and never opens or disconnects a channel. The root owns the single viewer,
transport and decoded surface; mirrors borrow them and share the root's bitmap.
Do not call Connect/Step/Disconnect on a mirror's borrowed Viewer. Do not retain
that pointer beyond the root's lifetime. Destroying the root detaches all mirrors.
A missing ID remains black and cannot inject input; no automatic fallback to a
different monitor. IDs are backend/topology dependent, not global identifiers.
Close old windows and rebuild choices when connecting to a different host.

A click focuses a view before forwarding input. The supplied detached form and
reference application release held keys/buttons on form deactivation; for a
custom host form call `View.ReleaseInput` in OnDeactivate. All views share the
same control grant. Actual selection/geometry changes on the assisted host still
invalidate video references and revoke control. Local display choices do not.

This is local viewing selection, not per-display stream negotiation: the full
locally authorized surface is still captured/encoded/transmitted once. Opening
or hiding a window does not alter bandwidth or authorize a different monitor.
Set the common MaxWidth/MaxHeight high enough for useful individual screen detail.
The canonical pixel mapping follows nearest-neighbour scaling; native DPI/input
mapping on each target system still requires qualification.

Test without network or native capture using `examples/multimonitor.lpi`.
The reference client also offers the display selector and **Open screen** button.
Rebuild both endpoints together for protocol v16. Earlier versions are incompatible.

# Platform targets and limitations

The requested target matrix is Windows XP, 7, 10, 11; Linux X11 and Wayland;
macOS Intel and Apple Silicon. These are engineering targets, **not validated
compatibility claims** for this rewrite.

| Target | Reused implementation | Remaining qualification |
|---|---|---|
| Windows XP SP3 x86 | GDI, WinAPI input | FPC/LCL/mORMot2 runtime/import table, modern secure channel, native JPEG binaries; horizontal wheel unsupported by XP native API |
| Windows 7 SP1 x86/x64 | GDI, WinAPI input | TLS libraries, session checks, multi-monitor and long-running tests |
| Windows 10/11 | DXGI with GDI fallback, WinAPI input | Native DXGI bridge, lock/UAC/console transitions, DPI/input tests |
| Linux X11 | X11/XShm, XTest, Pascal logind guard | System libraries, real session selection and desktop testing |
| Linux Wayland | Portal + PipeWire bridge, portal input | Consent/capabilities vary by compositor; portal chooses authorized surface, reauthorization may be required to change monitors |
| macOS | Existing ScreenCaptureKit bridge / CoreGraphics input | Screen recording + Accessibility permission; native guard cannot prove unlock, so default facade fails closed; explicit verified host attestation is needed until a suitable guard is implemented |

TurboJPEG can be linked statically without changing any capture or native bridge
profile. See [Static TurboJPEG](TURBOJPEG.md).

For Wayland, use `--with-portal` or build the shared bridges in `native/linux` and `native/session`.
The latter is **not required for X11**. Other optional native bridges use the
build scripts in `native/windows`, `native/macos`, `native/codec`. Place the
correct architecture's shared library beside the executable only when required
by its adapter. The Wayland bridge
requires ABI 3 and DXGI requires ABI 5. Rebuild the ScreenCaptureKit bridge
for its new cancellable open/sample API. Rebuild all native bridges and the host
together; do not mix older bridge binaries with the new Pascal adapters.
No silent fallback to a different display is allowed. Monitor enumeration and
selection are backend-dependent; opaque portal sources expose only the authorized
surface. The macOS reused capture implementation does not provide complete live
switching between arbitrary physical displays. The native worker uses platform
APIs on its owning thread on Windows, X11, Wayland and macOS. Portal startup
still waits for consent, with cooperative host cancellation. See
[Capture engine](CAPTURE_ENGINE.md) for precise support and validation limits.

No unattended service mode, login screen or secure UAC desktop access is supplied.
A missing native guard is not treated as consent for an ordinary native facade.
Use `VerifyDesktop` only for an actual host verification of an unsupported guard,
never `return True` to bypass a check. A denial is not overridable. Forward native
session notifications to `Sharing.Revocation.Revoke`. The worker now checks
the same latch independently of owner Step; automatic registration of every
platform notification and forcible abort of blocked OS calls remain unsupported. Do not weaken TLS or
OpenDirect authentication for old Windows versions. The target minimum macOS and
legacy toolchain versions remain to be qualified.


## Linux X11

Set `Options.Backend := 'x11'` or use `--backend=x11` in the reference server.
On an X11 login the default auto selection already chooses X11. Compile the
normal LazDeskNative package and your application; no separate native session
library build is needed. The guard lives in
`src/platform/host/kvm_session_linux.pas` and is bound to the actual
`XDisplayString` and X11 connection generation. It dynamically resolves the
logind ABI from the installed `libsystemd.so.0`, without systemd headers or a
link-time `libsystemd` development package. C-allocated strings are freed using
libc; bus and message handles are released before unloading the library.

The runtime still requires the installed X11 libraries and an appropriate active
logind session. XShm, XTest and TurboJPEG remain conditional on their existing
system-library support; they are not LazDesk-specific deployment files. The
ordinary X11 capture path requires no LazDesk-specific shared library. Optional
codecs and other backends may have additional dependencies. In particular,
this change does not port the Wayland portal/session bridges or macOS/DXGI.

The check first tries the PID-bound session. Only a missing PID binding
(`-ENODATA`) permits UID enumeration; a conflicting PID binding is rejected.
`XDG_SESSION_ID` is only a desktop-session hint, not an authorization or product
configuration variable. Exactly one session of the expected UID and user/X11
class/type declaring the captured local display is required. Inactive/locked
matching sessions also participate in the uniqueness check. When enumerating
sessions of the UID, `Display=` (or `sd_session_get_display` returning
`-ENODATA`) is a definite nonmatch, not a read error. A session without a
declared display is never itself authorized. An unreadable Display, or
unavailable UID/Class/Type of a potentially matching session, remains a refusal.
If a listed session becomes unreadable (`-ENXIO`), enumerate once more. A
persistent entry can be stale because `sd_uid_get_sessions` reads the user
state file while `sd_session_get_uid` and related APIs read session state
files. On the second pass, query the live login1 Manager `GetSession` over the
system bus for each such entry. Only the exact `NoSuchSession` D-Bus error
allows exclusion of an unrelated missing entry. An existing session with
unreadable metadata, an unclassified errno, timeout, malformed reply or
other D-Bus error still fails closed. The pinned session is never excluded
or substituted; a missing PID-bound session still cannot fall back to another
login. No absence is cached between polls. Successful resolution reports the
number of ignored stale entries and the first ID. Additional D-Bus probes
are only performed on persistent ENXIO entries; each has the existing per-call
timeout, so many stale entries can still increase poll latency.
The guard pins the session ID and monotonic creation timestamp and checks
`Active`, `LockedHint` and `State`. Missing required or ambiguous metadata is
unsupported and the ordinary strict facade fails closed. Loss of an already verified guard
is denied by the native guard (`lazdesk.platform.guard`). A verified X11 session reporting a temporary
lock or inactive state suspends transmission while the same identity remains pinned. The existing 100 ms native check cache and
150 ms per-D-Bus-method timeout remain; the latter is not a total poll deadline.
`LockedHint` is advisory and depends on the desktop reporting lock transitions
correctly. This is not a general proof that the screen is unlocked on every
Linux environment. UID fallback proves uniqueness only among the display
identities declared by logind, not among graphical sessions that have never
been registered correctly. The real display and session must be declared by
the operating system; no configuration flag bypasses this requirement.

### Diagnosing X11 guard failures

Use `loginctl list-sessions`, followed by `loginctl show-session ID -p User -p Class -p Type -p Display -p Active -p State -p LockedHint`.
Compare the recorded display with `echo "$DISPLAY"`. Two active sessions of the
same UID are not an error by themselves. For example, a session with empty
`Display` does not prevent verification of a unique `Display=:10` session.
Both sessions declaring `:10` remain ambiguous. To diagnose a stale entry
(e.g. session 2386 for UID 1002), compare `loginctl show-session 2386` with
`grep '^SESSIONS=' /run/systemd/users/1002` and
`ls -l /run/systemd/sessions/2386`. Query the live manager without modifying
any state:

```sh
busctl call org.freedesktop.login1 /org/freedesktop/login1 \
  org.freedesktop.login1.Manager GetSession s 2386
```

A confirmed missing session may be ignored; do not remove or edit files in
`/run/systemd` to force a successful check. The error names the first
unresolved session and the failing property/API (e.g.
`Cannot query logind Display for session 4 via sd_session_get_display (status -5, EIO: I/O error)`).
The existing `TLdDesktopAccessInfo.NativeError` contains the positive errno
returned by the failing query (or EIO for malformed native replies); zero
means no native errno was associated with the decision. D-Bus connection,
GetSession, timestamp, Active, LockedHint and State errors are distinguished.
Lock, identity change and replacement remain policy refusals, not permission
to retry against another active desktop. A successfully verified native
context is revoked by the existing capture guard on later loss of verification.

See the [systemd sd-session documentation](https://www.freedesktop.org/software/systemd/man/latest/sd_session_get_display.html)
for the errno-style API contract.

For X11 tests, `python tools/build.py session-x11` builds a **test-only** mock
of the system library in a temporary directory, executes the Pascal guard
against deterministic metadata and deletes the mock. The loader override is
restricted to those test processes; do not install the mock or use it to start
LazDesk. `python tools/build.py session` still tests the legacy C resolver used
by the Wayland bridge. A real login and native X11 lock/revoke test are required
in addition to these unit tests.

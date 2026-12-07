# Platform support and native dependencies

Native capture is opt-in. Link `lazdesk.platform.native` and select a registered name with `CreateCapture`. Use a normal, locally authorized interactive desktop. No synthetic fallback from native capture. The platform selection is conditional at compile time; the actual capability depends on runtime libraries and permissions.

| Backend | Desktop / monitor | Requirements and caveats |
|---|---|---|
| `auto` (Windows) | Virtual desktop (0), individual monitor (>0) | DXGI preferred, GDI fallback; interactive desktop, no secure desktop injection |
| `gdi` / `dxgi` | Windows | GDI uses system APIs; DXGI requires supported graphics/OS. Explicit DXGI does not fall back. Windows 7 compatibility depends on selected backend and TLS/codec libraries. |
| `auto` / `x11` | Linux X11, monitor 0 virtual desktop | X11/XRandR/XFixes/XTest as used by adapter; valid DISPLAY/Xauthority; optional logind verification bridge |
| `wayland` | Portal-authorized source | Portal/PipeWire bridge; compositor permissions; no arbitrary monitor selection or full topology |
| `sck` / `auto` | macOS primary or selected screen | ScreenCaptureKit bridge; screen recording/accessibility permissions; no complete virtual desktop |
| `synthetic` / `synthetic-dual` | Any supported FPC target | No OS capture; 640×360 / 1280×360; Core only |

## Build bridges only when needed

Run scripts from repository root; consult their usage/source for SDK dependencies. Place the resulting library next to the executable or in its supported runtime search path.

| Script | Purpose |
|---|---|
| `native/session/build.sh [output_dir]` | Linux logind session verification (`liblazdesk_session.so`) |
| `native/linux/build.sh` | Linux Wayland portal/stream bridge |
| `native/macos/build.sh` | ScreenCaptureKit bridge |
| `native/codec/build.sh` / `build_msvc.cmd` | FFmpeg H.264 native bridge |
| `native/windows/build.cmd` | Optional native Windows support build |

JPEG Pascal needs only RTL/FCL; TurboJPEG acceleration is optional. For H.264 see [codec](../reference/codec.h264.md). Network and TLS use the supplied mORMot2 snapshot; TLS may require OpenSSL libraries depending on platform/backend. A successful package compile does not prove a native bridge is loadable.

## Desktop verification

A strict remote share stops on guard failure or unknown identity. `--allow-unverified-session` permits **only** `lsUnsupported`. Linux-only `--no-session-guard` explicitly skips logind verification (mutually exclusive); it does not skip X11 connection/topology, native permissions or the portal. Use on a trusted test session only, with local consent. Diagnostic examples: `loginctl list-sessions`, `loginctl show-session ID -p User -p Type -p Class -p Display -p State -p Active -p LockedHint`. A missing/ambiguous XRDP session mapping is not proof of authorization.

On Windows the physical-console path uses `WTSGetActiveConsoleSessionId` plus the existing interactive desktop checks. Non-console sessions continue to require a successful WTSActive query; the guard never substitutes an unverified RDP session for the physical console. See [desktop verification](../reference/desktop.md).

**Limit:** one legacy capture lease on Linux/macOS, owner-thread lifetime. Windows can create independent capture handles, but native input is physically shared. Hotplug and identity change can stop sharing; resolution changes of the same authorized desktop trigger a video epoch. Do not retry on a new unauthorized session. See [desktop](../reference/desktop.md).

## Shared-capture development update

Shared selections are crops of the authorized source. Full virtual-desktop acquisition remains backend-dependent, bounded by `LDMaxPixels`; this change does not add native multi-surface capture or permit unrestricted portal capture.


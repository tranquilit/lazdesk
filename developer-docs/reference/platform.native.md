# Native capture, input, cursor and clipboard

`lazdesk.platform.native`

Adapters link vendored platform code. Use `ILdNativeDesktop` (alias of `ILdDesktopContext`) to share one authorized context across native components. Create, use and release on the same thread.

| Factory | Parameters / result |
|---|---|
| `CreateNativeDesktop(Options,NeedCapture=True)` | Context with or without capture resource; validates FPS 1–60, monitor >= 0 and supported backend |
| `CreateNativeCapture(Options)` | Native capture interface, creates its context |
| `CreateNativeCapture(Desktop)` | Query existing capture-capable context; raises if unsupported |
| `CreateNativeInput(Capture/Desktop)` | Native injector for same context; requires `AllowInput`, authorized monitor, physical-input lease |
| `CreateNativeClipboard` | Native text clipboard; raises if unavailable |
| `CreateNativeDisplays` | Native inventory provider, `Displays(out Items)` status |
| `CreateNativeCursor(Desktop)` | Native cursor provider associated with desktop; missing context raises |
| `CreateNativeDesktopWorker(Options,NeedClipboard,AllowUnverified)` | Opt-in thread-owned native context proxy, Windows GDI/DXGI or Linux X11 only; startup checks may raise `ELazDesk` |

```pascal
O := DefaultCaptureOptions;
O.Backend := 'auto';
O.SeparateCursor := True;
Desktop := CreateNativeDesktop(O);
Capture := CreateNativeCapture(Desktop);
CursorProvider := CreateNativeCursor(Desktop);
// release providers before closing desktop
```

**Exceptions:** initialization may raise `ELazDesk` for invalid options, unsupported backend, no monitor, permission unavailable, existing lease or lost session. Guard can be unsupported at runtime; query diagnostics and use strict policy in session/capture recorder. DXGI auto can fall back to GDI and increment revision; explicit DXGI does not fall back. Native capture/clipboard status may be `lsAgain` while waiting for new data.

**Compatibility:** Windows captures own GDI/DXGI handles per instance; input remains exclusive at physical context level. Linux/macOS legacy capture uses one process-wide lease. Wayland source belongs to portal; macOS requires permission. Native `CreateCapture` registrations are conditional on platform. See [platform matrix](../technical/platforms.md) for bridge files, permissions and monitor semantics. Do not instantiate independent input contexts for multiple controllers: use [shared input](input.shared.md).

See [desktop services worker](desktop.worker.md) for its optional contracts, lifetime, status handling and blocking limitations. Query the proxy using `Supports`; do not pass it to the synchronous `CreateNativeInput(Capture)` factory.

## Open a physical display independently (Windows)

`OpenNativeDisplayCapture(Options, DisplayID, Source, Diagnostic)` opens a read-only GDI/DXGI/auto source for a nonzero enumerated monitor ID. Obtain IDs from `CreateNativeDisplays` rather than guessing monitor indices; zero represents the virtual desktop and is not accepted. `AllowInput=True` is rejected. The helper resolves the current monitor index and verifies identity, name and geometry again after opening; a disappeared/reordered target returns `lsAgain`. Native exceptions are converted to `lsFailed` and a diagnostic. Non-Windows systems return `lsUnsupported` for this new helper. Always check actual guard and acquisition statuses as before. Each source is owner-thread-bound and must be closed. This API does not compose screens, schedule multiple sources or expose GPU textures. DXGI runtime limits may restrict simultaneous duplication contexts.

## Compose an explicit set of physical monitors

`CreateNativeDisplayCaptureSet(Options, IDs)` combines the Windows per-display opener with [the portable display set](capture.displays.md). It requires read-only capture options and a nonempty set of enumerated nonzero IDs. This is a synchronous source, not a native desktop interaction context. One monitor retains its native surface; several monitors are composed on a logical grid. No automatic whole-desktop fallback or automatic per-consumer scheduling. Native bridge/runtime validation is still required.

## Forwarding host Windows session notifications

Windows-only `ForwardWindowsSessionChange(Signal, EventCode, EventSession)` accepts an already received `WM_WTSSESSION_CHANGE` event (`wParam`, `lParam`). It revokes the signal on console/remote disconnect, logoff or lock of the process session; inability to determine the process session is treated conservatively. Connect/unlock never restores a revoked context. The helper neither registers a window nor changes the native guard. The host is responsible for registration/unregistration and message delivery. See [Microsoft WM_WTSSESSION_CHANGE](https://learn.microsoft.com/en-us/windows/win32/termserv/wm-wtssession-change) and [WTSRegisterSessionNotification](https://learn.microsoft.com/en-us/windows/win32/api/wtsapi32/nf-wtsapi32-wtsregistersessionnotification). No WTS RPC call is added by forwarding the event.

## Native services for SDK hosts

`CreateNativeDesktopServices(Options, NeedClipboard, Worker, AllowUnverified)` creates a `TLdDesktopServices` bundle containing capture and optional same-context input, cursor and clipboard. `Options.AllowInput`, `Options.SeparateCursor` and `NeedClipboard` select services; worker mode is limited to Windows GDI/DXGI and X11. The owner-thread proxy keeps native handles in its worker. Worker=False uses the caller's thread. `TLdSharing.Create(Services, Options, True)` retains these services and owns closing the source; release additional interface references before final teardown. It does not imply remote input authorization. No automatic Windows notification registration is added; hosts can forward existing events using `ForwardWindowsSessionChange`. See [SDK integration](../guides/sdk.md).

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.platform.native.pas) · interface ends before line 70.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core,
  lazdesk.capture,
  lazdesk.capture.displays,
  lazdesk.input,
  lazdesk.clipboard,
  lazdesk.desktop,
  lazdesk.cursor,
  lazdesk.desktop.worker;

// Windows capture handles are instance-owned. Linux/macOS native adapters
// still use a process-exclusive lease; physical input is exclusive.
// Capture, input and clipboard must be called/destroyed on their owner thread.

type
  /// Compatibility alias for the portable native desktop context interface.
  ILdNativeDesktop = ILdDesktopContext;

/// Open the requested native desktop context with optional capture capability.
function CreateNativeDesktop(const Options: TLdCaptureOptions; NeedCapture: Boolean =
  True): ILdNativeDesktop;

/// Create a native capture from options or an already authorized desktop context.
function CreateNativeCapture(const Options: TLdCaptureOptions): ILdCapture; overload;
/// Create a native capture from options or an already authorized desktop context.
function CreateNativeCapture(const Desktop: ILdNativeDesktop): ILdCapture; overload;
/// Windows GDI/DXGI: open a physical display by its current enumerated identity.
// Independent read-only sources can coexist; no full-desktop capture is opened.
// Other platforms remain unsupported until their native lifetime is isolated.
function OpenNativeDisplayCapture(const Options: TLdCaptureOptions; DisplayID: QWord;
  out Source: ILdCapture; out Diagnostic: string): TLdStatus;
/// Open a set of independent read-only Windows display sources. Configure
// its active IDs through ILdDisplayCaptureSet. No virtual desktop fallback.
function CreateNativeDisplayCaptureSet(const Options: TLdCaptureOptions;
  const IDs: TLdDisplayIDs): ILdCapture;
/// Create native input services associated with the supplied capture/context.
function CreateNativeInput(const Capture: ILdCapture): ILdInputInjector; overload;
/// Create native input services associated with the supplied capture/context.
function CreateNativeInput(const Desktop: ILdNativeDesktop): ILdInputInjector; overload;
/// Create a native text clipboard adapter for the current platform.
function CreateNativeClipboard: ILdClipboard;
/// Create a provider for native display enumeration.
function CreateNativeDisplays: ILdDisplayProvider;
{$IFDEF WINDOWS}
/// Forward wParam/lParam from WM_WTSSESSION_CHANGE after the host has registered
// its window. Does not register, start RPC services or replace the native guard.
procedure ForwardWindowsSessionChange(const Signal: ILdDesktopRevocation;
  EventCode, EventSession: Cardinal);
{$ENDIF}
/// Create a cursor provider associated with the supplied native desktop.
function CreateNativeCursor(const Desktop: ILdDesktopContext): ILdCursorProvider;
/// Opt-in: Windows GDI/DXGI and X11. The proxy also exposes guard, cursor,
// input and clipboard interfaces; native handles never leave the worker.
function CreateNativeDesktopWorker(const Options: TLdCaptureOptions;
  NeedClipboard, AllowUnverified: Boolean): ILdCapture;

/// Build the capture and optional services in one authorized native context.
// Worker=True keeps the thread-affine services inside the existing proxy.
function CreateNativeDesktopServices(const Options: TLdCaptureOptions;
  NeedClipboard, Worker, AllowUnverified: Boolean): TLdDesktopServices;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `CreateNativeCapture` | 1520 | — | ELazDesk: Context cannot capture |
| `OpenNativeDisplayCapture` | 1527 | lsAgain, lsFailed, lsInvalid, lsOk, lsUnsupported | — |
| `CreateNativeDisplayCaptureSet` | 1597 | — | ELazDesk: Display sets are read-only |
| `CreateNativeInput` | 1613 | — | ELazDesk: Expected native desktop context |
| `CreateNativeDesktopWorker` | 1647 | — | ELazDesk: Native desktop worker is not available on this platform; ELazDesk: Native desktop worker requires GDI or DXGI; ELazDesk: Native desktop worker requires X11; ELazDesk: Wayland portal capture must use the synchronous native context |
| `CreateNativeDesktopServices` | 1670 | — | ELazDesk: Native worker clipboard unavailable; ELazDesk: Native worker cursor unavailable; ELazDesk: Native worker input unavailable |

<!-- END GENERATED API -->

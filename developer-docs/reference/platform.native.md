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

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.platform.native.pas) · interface ends before line 39.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core,
  lazdesk.capture,
  lazdesk.input,
  lazdesk.clipboard,
  lazdesk.desktop,
  lazdesk.cursor;

// Windows capture handles are instance-owned. Linux/macOS native adapters
// still use a process-exclusive lease; physical input is exclusive.
// Capture, input and clipboard must be called/destroyed on their owner thread.

type
  ILdNativeDesktop = ILdDesktopContext;

function CreateNativeDesktop(const Options: TLdCaptureOptions; NeedCapture: Boolean =
  True): ILdNativeDesktop;

function CreateNativeCapture(const Options: TLdCaptureOptions): ILdCapture; overload;
function CreateNativeCapture(const Desktop: ILdNativeDesktop): ILdCapture; overload;
function CreateNativeInput(const Capture: ILdCapture): ILdInputInjector; overload;
function CreateNativeInput(const Desktop: ILdNativeDesktop): ILdInputInjector; overload;
function CreateNativeClipboard: ILdClipboard;
function CreateNativeDisplays: ILdDisplayProvider;
function CreateNativeCursor(const Desktop: ILdDesktopContext): ILdCursorProvider;
// Opt-in: Windows GDI/DXGI and X11. The proxy also exposes guard, cursor,
// input and clipboard interfaces; native handles never leave the worker.
function CreateNativeDesktopWorker(const Options: TLdCaptureOptions;
  NeedClipboard, AllowUnverified: Boolean): ILdCapture;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `CreateNativeCapture` | 1361 | — | ELazDesk: Context cannot capture |
| `CreateNativeInput` | 1373 | — | ELazDesk: Expected native desktop context |
| `CreateNativeDesktopWorker` | 1407 | — | ELazDesk: Native desktop worker is not available on this platform; ELazDesk: Native desktop worker requires GDI or DXGI; ELazDesk: Native desktop worker requires X11; ELazDesk: Wayland portal capture must use the synchronous native context |

<!-- END GENERATED API -->

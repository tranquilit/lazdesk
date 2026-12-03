# Capture — source contracts and factories

`lazdesk.capture`

`ILdCapture.Next(out Frame)` returns `lsOk` and a frame, `lsAgain` for no frame, `lsClosed` after Close, or backend failure status. Call periodically; a source is not required to enforce FPS itself. `Backend` returns the name, `Capabilities` returns the declared features, `Close` releases the source; do not reuse it afterward.

| Option (`TLdCaptureOptions`) | Default | Meaning |
|---|---|---|
| Backend | `auto` | Registered name; native adapter registers auto/platform-specific names |
| Monitor | 0 | Backend-specific index (see platforms) |
| FPS | 15 | Requested cadence; native range 1–60 |
| AllowInput | False | Allow creation of an associated injector, not remote rights |
| SeparateCursor | False | Request independent cursor if supported |
| DisableSessionGuard | False | Linux-only explicit logind override |

`CreateSyntheticCapture(W,H)` allocates a test source; invalid size raises through `NewFrame`. `CreateCapture(Options)` resolves case-insensitive factory names; unknown name raises `ELazDesk`. `RegisterCapture(Name,Factory)` rejects empty/nil/duplicate; call at startup only. `DefaultCaptureOptions` initializes all fields. Core registers `synthetic` (640×360) and `synthetic-dual` (1280×360).

Optional interfaces (query via `Supports`):

- `ILdCapturePending.Pending`: work in flight, not an available frame.
- `ILdDisplayProvider.Displays`: enumerate available displays (`TLdDisplays`); native provider is separate from sharing.
- `ILdCaptureLayout.DescribeLayout(Info, Layout)`: current **authorized** capture geometry; call immediately after successful Next on owner thread. `lsUnsupported` allows opaque layout fallback.

```pascal
O := DefaultCaptureOptions;
O.Backend := 'synthetic-dual';
C := CreateCapture(O);
try
  S := C.Next(F);
finally
  C.Close;
end;
```

**Compatibility:** native backend units must be linked to run their registration. Synthetic is not a native input context. Use [native adapter](platform.native.md) and [guard](desktop.md) for a real desktop.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.capture.pas) · interface ends before line 58.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  SysUtils,
  lazdesk.core;

type
  ILdCapture = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A11}']
    function Next(out Frame: TLdFrame): TLdStatus;
    function Backend: string;
    function Capabilities: TLdCapabilities;
    procedure Close;
  end;

  // Optional request-driven capture: lsAgain while a worker owns a request.
  // An owner scheduler may poll earlier instead of waiting a full frame period.
  ILdCapturePending = interface
    ['{678C1861-9CEE-40DC-8291-91671C59D6C2}']
    function Pending: Boolean;
  end;

  ILdDisplayProvider = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A12}']
    function Displays(out Items: TLdDisplays): TLdStatus;
  end;

  // Describes ONLY the authorized source associated with the given frame.
  // Called on the source owner thread immediately after a successful Next.
  ILdCaptureLayout = interface
    ['{37CE156E-4F8E-4F08-A928-00C6F0A44981}']
    function DescribeLayout(const Info: TLdFrameInfo;
      out Layout: TLdDisplayLayout): TLdStatus;
  end;

  TLdCaptureOptions = record
    Backend: string;
    Monitor, FPS: Integer;
    AllowInput, SeparateCursor: Boolean;
    // Explicit Linux-only override of the logind session check. Defaults to
    // False. Native permissions, connection lifetime and topology checks remain.
    DisableSessionGuard: Boolean;
  end;
  TLdCaptureFactory = function(const Options: TLdCaptureOptions): ILdCapture;

function DefaultCaptureOptions: TLdCaptureOptions;
// Registration is a startup-only operation. No global capture instance.
procedure RegisterCapture(const Name: string; Factory: TLdCaptureFactory);
function CreateCapture(const Options: TLdCaptureOptions): ILdCapture;
function CreateSyntheticCapture(W, H: Integer): ILdCapture;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `RegisterCapture` | 91 | — | ELazDesk: Duplicate capture: ; ELazDesk: Invalid factory |
| `CreateCapture` | 106 | — | ELazDesk: Capture backend not registered:  |
| `TLdSynthetic.Next` | 127 | lsClosed, lsOk | — |
| `TLdSynthetic.DescribeLayout` | 157 | lsClosed, lsInvalid, lsOk | — |

<!-- END GENERATED API -->

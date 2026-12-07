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



## Shared-capture development update

`TLdCaptureSample` groups a frame, its matching layout, native desktop revision, applied share revision and source generation. Prefer `AcquireSample` for sample-aware consumers. It checks access and revisions before/after acquisition, discards cross-revision samples, and adapts legacy captures. `ILdCaptureSample` is optional, not a breaking change to `ILdCapture`.

## Acquisition sample parameters and results

| Field | Meaning |
|---|---|
| `Frame` | Complete immutable pixel snapshot with sequence, width/height and timestamp. |
| `Layout` | Matching logical desktop bounds and captured pixel dimensions. Layout items may be empty for an opaque region. |
| `DesktopRevision` | Revision of the same authorized native context; not permission or identity. |
| `ShareRevision` | Application-selected surface revision, independent of OS changes. |
| `SourceGeneration` | Publication generation used by feed readers; zero from a legacy source is replaced with frame sequence. |

`AcquireSample(Source, out Sample, AllowUnverified=False)` returns `lsInvalid` for nil/invalid sample, `lsDenied` when guard policy rejects, `lsAgain` for a revision transition (or pending source), or the delegated acquisition status. When a legacy source has no layout or returns `lsUnsupported`, an opaque `SurfaceLayout` is generated. A valid sample has nonzero sequence, valid pixels and matching dimensions; `ValidCaptureSample` alone does not grant authorization. Both native and share revisions are checked around acquisition. On failure the output is initialized to an empty sample. `AllowUnverified` only tolerates `lsUnsupported`, not a denied native guard. A source without a guard is treated as host-owned/synthetic; a native custom source must provide its own trustworthy authorization contract.

Do not call `Next` and `AcquireSample` on the same physical capture in two different consumers. Use [feed readers](capture.feed.md) or a pipeline when preview, server and recorder need the same acquisition.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.capture.pas) · interface ends before line 114.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  SysUtils,
  lazdesk.core,
  lazdesk.desktop;

type
  /// Portable capture interface providing frames and backend information.
  ILdCapture = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A11}']
    /// Acquire the next frame, returning a status rather than assuming a frame is available.
    function Next(out Frame: TLdFrame): TLdStatus;
    /// Return the capture backend identifier.
    function Backend: string;
    /// Return the capture backend's advertised features.
    function Capabilities: TLdCapabilities;
    /// Stop acquisition and release capture resources.
    procedure Close;
  end;

  /// An immutable frame and its authorized geometry from one acquisition.
  TLdCaptureSample = record
    Frame: TLdFrame;
    Layout: TLdDisplayLayout;
    DesktopRevision, ShareRevision: QWord;
    SourceGeneration: QWord;
    Damage: TLdFrameDamage;
  end;

  /// Application-selected surface revision, independent of OS authorization.
  ILdShareRevision = interface
    ['{910F36B5-59A7-4F86-9CC9-BC9438C22706}']
    /// Return the current application-selected surface revision.
    function ShareRevision: QWord;
  end;

  /// Optional sample-aware capture contract carrying geometry, revisions and damage.
  ILdCaptureSample = interface
    ['{910F36B5-59A7-4F86-9CC9-BC9438C22701}']
    /// Acquire a frame together with its associated layout and revision metadata.
    function NextSample(out Sample: TLdCaptureSample): TLdStatus;
  end;

  /// Optional last-acquisition metadata, owner thread, valid only for Info.
  ILdCaptureDamage = interface
    ['{9DF42AB8-7A31-4DBB-9B9B-45F1742A2A11}']
    /// Return damage metadata for the exact supplied frame information, if available.
    function DescribeDamage(const Info: TLdFrameInfo; out Damage: TLdFrameDamage): TLdStatus;
  end;

  /// Optional request-driven capture: lsAgain while a worker owns a request.
  // An owner scheduler may poll earlier instead of waiting a full frame period.
  ILdCapturePending = interface
    ['{678C1861-9CEE-40DC-8291-91671C59D6C2}']
    /// Report whether a request remains outstanding in the capture implementation.
    function Pending: Boolean;
  end;

  /// Optional service for enumerating displays exposed by a capture backend.
  ILdDisplayProvider = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A12}']
    /// Return the display descriptors available from the source.
    function Displays(out Items: TLdDisplays): TLdStatus;
  end;

  /// Describes ONLY the authorized source associated with the given frame.
  // Called on the source owner thread immediately after a successful Next.
  ILdCaptureLayout = interface
    ['{37CE156E-4F8E-4F08-A928-00C6F0A44981}']
    /// Describe the authorized pixel surface corresponding to the specified acquisition.
    function DescribeLayout(const Info: TLdFrameInfo;
      out Layout: TLdDisplayLayout): TLdStatus;
  end;

  /// Backend, monitor index, capture rate and native interaction/security options.
  TLdCaptureOptions = record
    Backend: string;
    Monitor, FPS: Integer;
    AllowInput, SeparateCursor: Boolean;
    // Explicit Linux-only override of the logind session check. Defaults to
    // False. Native permissions, connection lifetime and topology checks remain.
    DisableSessionGuard: Boolean;
  end;

  /// Startup registry callback used to instantiate a capture backend.
  TLdCaptureFactory = function(const Options: TLdCaptureOptions): ILdCapture;

/// Acquire a validated sample with access and revision checks before and after capture.
function AcquireSample(const Source: ILdCapture; out Sample: TLdCaptureSample;
  AllowUnverified: Boolean = False): TLdStatus;
/// Check frame, layout, sequence and matching pixel dimensions.
function ValidCaptureSample(const Sample: TLdCaptureSample): Boolean;
/// Return the default capture backend and conservative interaction settings.
function DefaultCaptureOptions: TLdCaptureOptions;
/// Registration is a startup-only operation. No global capture instance.
procedure RegisterCapture(const Name: string; Factory: TLdCaptureFactory);
type
  /// List of registered capture factory names.
  TLdCaptureBackendNames = array of string;
/// Startup registry, not a promise that runtime libraries/permissions exist.
function RegisteredCaptureBackends: TLdCaptureBackendNames;
/// Instantiate the registered backend selected in Options.
function CreateCapture(const Options: TLdCaptureOptions): ILdCapture;
/// Create a deterministic in-memory test capture of the requested dimensions.
function CreateSyntheticCapture(W, H: Integer): ILdCapture;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `AcquireSample` | 124 | lsAgain, lsDenied, lsInvalid, lsOk, lsUnsupported | — |
| `RegisterCapture` | 229 | — | ELazDesk: Duplicate capture: ; ELazDesk: Invalid factory |
| `CreateCapture` | 253 | — | ELazDesk: Capture backend not registered:  |
| `TLdSynthetic.Next` | 274 | lsClosed, lsOk | — |
| `TLdSynthetic.DescribeLayout` | 304 | lsClosed, lsInvalid, lsOk | — |

<!-- END GENERATED API -->

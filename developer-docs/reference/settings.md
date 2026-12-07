# SDK settings and error reports

Use `DefaultSharingOptions` and `DefaultViewerOptions` rather than a zero-initialized record. Validation rejects incompatible options instead of silently turning off security or changing the codec.

| Profile | Stream FPS | JPEG quality | Share bounds | Preview FPS |
|---|---:|---:|---|---:|
| `ppEconomy` | 5 | 65 | 1280 × 720 | 3 |
| `ppBalanced` | 15 | 80 | 1920 × 1080 | 10 |
| `ppFluid` | 30 | 85 | 2560 × 1440 | 15 |

These are initial configuration choices, not measured performance guarantees. Default preview bounds are 640 × 360. `CaptureMaxFPS` caps acquisition, independently of `Stream.FPS` and `PreviewMaxFPS`. Bounds preserve aspect ratio; zero means unconstrained along that axis. `MaxPeers` defaults to eight. `AllowUnverified` and `AllowUnprotected` are off by default. `SharedControl` requires input permission. Tile caching requires asynchronous encoding and damage support. H.264 currently uses independent images; disable incompatible options explicitly. The native codec must be registered before construction.

`TLdErrorInfo` identifies the component and status; `Recoverable` is advice about the error scope, not permission to bypass desktop authorization. `PeerID=0` means no particular peer is identified. See [performance](../technical/performance.md).

## Live configuration and active probes

`TLdLiveSharingOptions` groups selection, `TLdStreamOptions`, `CaptureMaxFPS` (1–60) and `MaxPeers` (1–32, never below attached peers). Obtain it from `Sharing.LiveOptions`; apply with `ConfigureLive`. Source, codec, trust and worker settings remain immutable for a context. `ResourceBudget` is optional shared retained-byte accounting for the capture feed; pass the same budget to explicitly opted-in components.

| Method | Behavior |
|---|---|
| `RegisteredRuntimeCapabilities` | Enumerates registered factories; no native I/O |
| `ProbeCapture(Options, TestFrame=False)` | Opens/closes a source, inspects actual backend, guard and capabilities; optionally acquires one authorized sample. May block or prompt. A native guard that is unavailable is not treated as verified. `lsAgain` may mean no first sample yet. |
| `ProbeCodec(Codec, Quality=80)` | Encodes and decodes a 64x64 synthetic image; status, diagnostic and encoded size. No native desktop required. |

`FrameTested` tells whether a frame attempt occurred, `FrameStatus` is meaningful only if it did. `GuardPresent=False` is explicit for synthetic or host-owned sources; it is not evidence that a physical desktop was authorized. The probes do not reserve resources for a future open and are not performance tests.

## Recording, admission and viewer state

`DefaultRecordingOptions` selects JPEG 80, differential and asynchronous recording, no event tracks, 256 jobs and 128 MiB. `ValidateRecordingOptions` rejects H264, nonzero quality for raw/RLE, qualities outside 0–100 and invalid async queue limits (1–4096 jobs, 1 byte–1 GiB). `CreateSdkRecorder` creates a configured writer/encoder; the caller must finalize it or attach to a managed SDK recorder. Requires a new host-controlled path; partial files may remain on error. Use an optional protector for authenticated encryption and an optional shared queue budget. Network full-frame reuse is opt-in and only valid for a server session recorder. Native contexts and recorder files are not implicitly authorized. `TileSize` selects the worker cache tile edge (0=256, otherwise 64–1024); not a live option.

`TLdAdmissionInfo` reports one attempt, not an authenticated user. `TLdViewerState` separates connection opening from the protocol's `TLdSessionState`. `ckClipboard` identifies local synchronization failures. See the [SDK guide](../guides/sdk.md).

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.settings.pas) · interface ends before line 136.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core,
  lazdesk.capture,
  lazdesk.capture.selection,
  lazdesk.session.types,
  lazdesk.desktop,
  lazdesk.transport,
  lazdesk.recording,
  lazdesk.recording.session,
  lazdesk.security;

type
  /// Predefined economy, balanced and fluid resource/cadence presets.
  TLdPerformanceProfile = (ppEconomy, ppBalanced, ppFluid);

  /// Initial SDK source, selection, stream, worker and resource configuration.
  TLdSharingOptions = record
    Capture: TLdCaptureOptions;
    Selection, Preview: TLdShareOptions;
    Stream: TLdStreamOptions;
    Codec: TLdCodec;
    CaptureMaxFPS, PreviewMaxFPS, MaxPeers: Integer;
    TileSize: Integer;  // zero uses the default 256; otherwise 64..1024
    AsyncEncoding, SharedControl, AllowUnverified, AllowUnprotected: Boolean;
    // Optional shared budget for retained feed buffers; also pass the same
    // interface to OpenDirect, recording queues and explicit surface storage.
    ResourceBudget: ILdQueueBudget;
  end;

  /// Only these fields may be changed as one live owner-thread transaction.
  // Source, codec, worker mode, trust and native permissions require reopening.
  TLdLiveSharingOptions = record
    Selection: TLdShareOptions;
    Stream: TLdStreamOptions;
    CaptureMaxFPS, MaxPeers: Integer;
  end;

  /// Result of opening and optionally testing a capture backend.
  TLdCaptureProbe = record
    Status: TLdStatus;
    Backend, Diagnostic: string;
    Capabilities: TLdCapabilities;
    GuardPresent, FrameTested: Boolean;
    FrameStatus: TLdStatus;
    Access: TLdDesktopAccessInfo;
  end;

  /// Result of probing a codec using a synthetic encode/decode round trip.
  TLdCodecProbe = record
    Status: TLdStatus;
    Diagnostic: string;
    Codec: TLdCodec;
    EncodedBytes: Integer;
  end;

  /// Initial viewer codec, requested permissions, transport and presentation options.
  TLdViewerOptions = record
    Codec: TLdCodec;
    Requested: TLdPermissions;
    StartControl, AllowUnprotected, AsyncDecoding: Boolean;
    PresentMaxFPS: Integer;  // zero = present during Poll; positive = deferred
  end;

  /// Viewer connection lifecycle, including transport establishment and authentication.
  TLdViewerState = (vsDisconnected, vsConnecting, vsAuthenticating, vsConnected);

  /// Result of an admission attempt and the peer ID assigned on success.
  TLdAdmissionInfo = record
    ID, PeerID: QWord;
    Status: TLdStatus;  // lsAgain pending; lsOk admitted, NOT authenticated
    Diagnostic: string;
  end;

  /// Recording codec, quality, tracks, differential/async mode and queue bounds.
  TLdRecordingOptions = record
    Codec: TLdCodec;
    Quality: Integer;
    Tracks: TLdRecordTracks;  // opt in; may contain sensitive input
    Differential, Async, ReuseNetworkFull: Boolean;
    MaxJobs: Integer;
    MaxBytes: Int64;
  end;

  /// High-level lifecycle of an authorized capture/sharing context.
  TLdSharingState = (shReady, shSharing, shPaused, shRevoked, shClosed);

  /// Inventory of registered capture backends and codecs, not runtime availability.
  TLdRuntimeCapabilities = record
    RegisteredCaptures: TLdCaptureBackendNames;
    RegisteredCodecs: set of TLdCodec;
  end;

  /// SDK component associated with a diagnostic.
  TLdComponentKind = (ckNone, ckCapture, ckPreview, ckSession, ckTransport, ckRecording, ckClipboard);

  /// Structured operation error with component, status, recoverability and diagnostic text.
  TLdErrorInfo = record
    Component: TLdComponentKind;
    Status: TLdStatus;
    Recoverable: Boolean;
    PeerID: QWord;
    Message: string;
  end;

/// Return the currently registered capture names and codec identifiers.
function RegisteredRuntimeCapabilities: TLdRuntimeCapabilities;
/// Explicit active probes. Capture may request OS consent and cannot run while
// another process-exclusive backend is open. No pixels are returned.
function ProbeCapture(const Options: TLdCaptureOptions; TestFrame: Boolean = False): TLdCaptureProbe;
/// Attempt a small encode/decode round trip with the requested codec and quality.
function ProbeCodec(Codec: TLdCodec; Quality: Integer = 80): TLdCodecProbe;
/// Construct SDK sharing settings for the requested resource profile.
function DefaultSharingOptions(Profile: TLdPerformanceProfile = ppBalanced): TLdSharingOptions;
/// Construct default viewer settings.
function DefaultViewerOptions: TLdViewerOptions;
/// Validate initial sharing option ranges and supported combinations.
function ValidateSharingOptions(const Value: TLdSharingOptions): TLdStatus;
/// Validate viewer codec, permissions and presentation cadence.
function ValidateViewerOptions(const Value: TLdViewerOptions): TLdStatus;
/// Construct default recording settings with optional tracks disabled.
function DefaultRecordingOptions: TLdRecordingOptions;
/// Validate recording settings and asynchronous queue bounds.
function ValidateRecordingOptions(const Value: TLdRecordingOptions): TLdStatus;
/// FileName must be a new host-controlled path. A failure can leave an
// incomplete file. The caller must not publish that file as a valid recording.
function CreateSdkRecorder(const FileName: string; const Options: TLdRecordingOptions;
  const Protector: ILdProtector = nil; const FileContext: RawByteString = '';
  const Budget: ILdQueueBudget = nil): ILdSessionRecorder;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `ValidateSharingOptions` | 286 | lsInvalid, lsOk, lsUnsupported | — |
| `ValidateViewerOptions` | 313 | lsInvalid, lsOk, lsUnsupported | — |
| `ValidateRecordingOptions` | 334 | lsInvalid, lsOk, lsUnsupported | — |
| `CreateSdkRecorder` | 346 | — | ELazDesk: Recording requires a new file |

<!-- END GENERATED API -->

# Configurable capture selection

`lazdesk.capture.selection` supplies virtual captures from a shared feed. `TLdShareOptions` selects the entire captured surface, an existing display by stable ID, or a pixel rectangle relative to the source. `MaxWidth` and `MaxHeight` limit the output dimensions without upscaling; zero means no limit. Layout bounds remain in source desktop-logical coordinates.

`CreateSelectedCapture` returns `ILdCapture`; query `ILdCaptureSelection` to validate and apply options. Applying needs a currently authorized sample. Invalid or unavailable selections leave the old configuration unchanged; an applied display which disappears never falls back to the full desktop. Each selection has its own sequence and share revision, separate from the native desktop revision. `TLdRemoteServer` automatically starts a video epoch on a revision change. Preview and sharing can be independent instances.

`SelectSample` and `CreateSelectionProcessor` transform a coherent sample. `CreateSelectedInput` and `CreateSelectedCursor` map coordinates using the same geometry, and refuse stale geometry. The input adapter is **not a security sandbox**: keyboard, shortcuts and clipboard can affect the complete desktop. The application must explicitly authorize remote control of that desktop. Cursor shapes/hotspots are resized for the selected output. All calls are owner-thread only. The physical backend must already capture the requested area; the selection cannot request unapproved Wayland surfaces or bypass the source size limit. See [shared capture guide](../guides/shared-capture.md).

## Selection options and status handling

| Field | Default | Unit / validation |
|---|---|---|
| `Kind` | `skEntireDesktop` | One of entire captured surface, `skDisplay`, `skRegion`. |
| `DisplayID` | 0 | Match `Layout.Items[I].Id`, not UI index; used only for `skDisplay`. Missing display returns `lsAgain`. |
| `Region` | Zero rect | For `skRegion`, X/Y/W/H in source-frame pixels, fully contained and positive. Not signed logical screen coordinates. |
| `MaxWidth`, `MaxHeight` | 0 | Output pixel constraints, each 0 (unlimited) to `LDMaxSide`; preserve aspect ratio, never upscale. |

`ValidateOptions` tests without applying. `ApplyOptions` revalidates against a current sample, invalidates the previous reader state and increments `ShareRevision` on success. Failed validation leaves prior options unchanged. Even a same-size monitor switch is a new revision. `Options` returns a copy. Invalid rectangle/limit returns `lsInvalid`; missing sample/display or race with a changed revision returns `lsAgain`; guard/closed failures propagate. A selected reader returns new samples only as feed generations change, except after an explicit selection reset. `Geometry(out Value)` needs a matching published sample and current source layout; stale geometry returns `lsAgain`.

```pascal
O := Default(TLdShareOptions);
O.Kind := skDisplay;
O.DisplayID := Layout.Items[1].Id; // ensure a second display exists
O.MaxWidth := 1280;
O.MaxHeight := 720;
S := Selection.ApplyOptions(O);
// Check S; on lsAgain keep the previous selection and retry after acquisition.
```

`SelectSample(Source, Options, out Dest)` performs the pure pixel/layout transformation. Entire surface may reuse the immutable buffer; a crop allocates/copies pixels, resize preserves proportions. For region selection the layout becomes opaque while retaining logical bounds. `MapSelectedPoint` maps a normalized `Word` (0..65535) point in selected surface to normalized source coordinates. `MapSelectedCursor` performs the inverse geometry operation for cursor position and shape. `CreateSelectedInput(Selection, Native)` and `CreateSelectedCursor(Selection, Native)` consume the same geometry; keep the selection and native context alive. They reject stale mapping but are not an authorization sandbox. See [integration](../guides/integration.md) and [rendering](../guides/rendering.md).

## Demand-aware preview

A selection created with an optional demand lease follows the reader's independent cadence. `ILdPreviewControl` allows enabling/disabling the demand and updating its FPS. Selection changes force a fresh eligible read. The selection resolves geometry once and uses the fused transform; identical derived frames can be shared by the feed. A disabled preview does not disable sharing or recording. Release the reader when it is no longer needed.

## Prepare and commit

`ValidShareOptions` checks static shape; `SameShareOptions` compares effective options (unused region/display fields are ignored). `ILdSelectionPreparation.PrepareOptions(Value, Prepared)` validates against the current authorized layout and returns a single-use `ILdPreparedSelection`. `Commit` succeeds only for its still-open owner and unchanged known selection/native revision; stale tokens return `lsAgain`, consumed tokens return `lsClosed`. Preparation and commit must be in the same owner-thread operation, not across a UI wait or an asynchronous job. No native I/O occurs in commit; later acquisition and publication still recheck native access and geometry. `ApplyOptions` remains a convenient prepare/commit wrapper. `ILdDesktopAccessDetails` exposes the last checked feed metadata without starting a native query.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.capture.selection.pas) · interface ends before line 115.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  SysUtils,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.desktop,
  lazdesk.capture.feed,
  lazdesk.processing,
  lazdesk.pipeline,
  lazdesk.cursor,
  lazdesk.input,
  lazdesk.scheduler;

type
  /// Select the complete authorized surface, one display or a pixel region.
  TLdSelectionKind = (skEntireDesktop, skDisplay, skRegion);

  /// Selection geometry and maximum output dimensions; zero limits mean no resizing limit.
  TLdShareOptions = record
    Kind: TLdSelectionKind;
    DisplayID: QWord;
    Region: TLdRect;  // pixel coordinates relative to the complete source
    MaxWidth, MaxHeight: Integer;  // zero = no limit; never upscale
  end;

  /// Resolved source rectangle, output dimensions and source/selection revisions.
  TLdSelectionGeometry = record
    Area: TLdRect;
    SourceWidth, SourceHeight, TargetWidth, TargetHeight: Integer;
    DesktopRevision, ShareRevision: QWord;
  end;

  /// Optional interface exposing the current resolved selection geometry.
  ILdSelectionGeometry = interface
    ['{910F36B5-59A7-4F86-9CC9-BC9438C22707}']
    /// Return valid resolved geometry for the current authorized sample.
    function Geometry(out Value: TLdSelectionGeometry): TLdStatus;
  end;

  /// Optional demand controls for an independently scheduled capture reader.
  ILdPreviewControl = interface
    ['{C7849273-5CA0-4A56-A429-690D5523C8B4}']
    /// Enable or suspend this preview's frame demand.
    procedure SetEnabled(Value: Boolean);
    /// Report whether the preview's demand is active.
    function Enabled: Boolean;
    /// Set the preview's maximum frame cadence.
    procedure SetMaxFPS(Value: Integer);
    /// Return the preview's configured maximum cadence.
    function MaxFPS: Integer;
  end;

  /// A prepared selection is single-use, bound to its owner and revision.
  // Commit is owner-thread only, without further native queries. The capture
  // still validates authorization and geometry before emitting any sample.
  ILdPreparedSelection = interface
    ['{D83142F5-1475-4A3C-A40A-55512BB29641}']
    /// Apply the prepared selection transaction.
    function Commit: TLdStatus;
  end;

  /// Optional interface for validating a selection before committing it.
  ILdSelectionPreparation = interface
    ['{D83142F5-1475-4A3C-A40A-55512BB29642}']
    /// Validate and prepare a selection change without applying it immediately.
    function PrepareOptions(const Value: TLdShareOptions;
      out Prepared: ILdPreparedSelection): TLdStatus;
  end;

  /// Owner-thread interface for querying and changing a capture selection.
  ILdCaptureSelection = interface
    ['{910F36B5-59A7-4F86-9CC9-BC9438C22705}']
    /// Return the currently applied selection options.
    function Options: TLdShareOptions;
    /// Check the requested selection against current authorized source geometry.
    function ValidateOptions(const Value: TLdShareOptions): TLdStatus;
    /// Apply a validated selection and invalidate its previous frame reference.
    function ApplyOptions(const Value: TLdShareOptions): TLdStatus;
  end;

/// A stable capture adapter. It never acquires the native desktop.
// Input/cursor adapters are explicit opt-ins. Keyboard/clipboard permissions
// are NOT isolated to the selected display or region.
function ValidShareOptions(const Value: TLdShareOptions): Boolean;
/// Compare the selection and output-size parameters for equality.
function SameShareOptions(const A, B: TLdShareOptions): Boolean;
/// Zero means the full approved desktop, including pixel-coordinate regions.
function SelectionDisplayID(const Value: TLdShareOptions): QWord;
/// Create an independently selected reader over the shared capture feed.
function CreateSelectedCapture(const Feed: ILdCaptureFeed;
  const Options: TLdShareOptions; const Demand: ILdCaptureDemand = nil): ILdCapture;
/// Create a sample processor that applies the supplied selection.
function CreateSelectionProcessor(const Options: TLdShareOptions): ILdSampleProcessor;
/// Map normalized pointer input to the selected source; other input remains native-context scoped.
function CreateSelectedInput(const Selection: ILdCapture;
  const Native: ILdInputInjector): ILdInputInjector;
/// Map a native cursor into the selected pixel surface.
function CreateSelectedCursor(const Selection: ILdCapture;
  const Native: ILdCursorProvider): ILdCursorProvider;
/// Project a normalized point in the selection into source coordinates.
function MapSelectedPoint(const Value: TLdSelectionGeometry; X, Y: Word;
  out NX, NY: Word): Boolean;
/// Transform cursor position and shape into the selected surface geometry.
function MapSelectedCursor(const Value: TLdSelectionGeometry; const Source: TLdCursor;
  out Dest: TLdCursor): TLdStatus;
/// Resolve selection geometry and return transformed pixels and metadata.
function SelectSample(const Source: TLdCaptureSample; const Options: TLdShareOptions;
  out Dest: TLdCaptureSample): TLdStatus;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdCaptureSelection.ValidateOptions` | 658 | lsAgain, lsInvalid | — |
| `TLdPreparedSelection.Commit` | 702 | lsClosed | — |
| `TLdCaptureSelection.PrepareOptions` | 714 | lsFull | — |
| `TLdCaptureSelection.Geometry` | 836 | lsAgain | — |
| `TLdCaptureSelection.SetEnabled` | 914 | — | ELazDesk: Not a scheduled preview |
| `TLdCaptureSelection.SetMaxFPS` | 931 | — | ELazDesk: Not a scheduled preview |

<!-- END GENERATED API -->

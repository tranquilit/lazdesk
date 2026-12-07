# Independent display capture set

`lazdesk.capture.displays` · LazDeskEngine.

This owner-thread capture source manages a nonempty explicit set of independently opened physical displays. The portable factory contract allows synthetic/custom sources; the Windows native adapter opens GDI, DXGI or auto for nonzero IDs from `CreateNativeDisplays`. No automatic acquisition of all monitors, native input, clipboard, or separate cursor provider.

| Parameter | Meaning |
|---|---|
| `Factory` | Returns a new exclusively owned `ILdCapture` for exactly the requested physical ID. The set calls `Close` when removed or destroyed. Must be synchronous and owner-thread-bound. |
| `IDs` | Nonempty, unique, nonzero display IDs, maximum `LDMaxDisplays`. IDs, not monitor indices. Order controls item order, not physical placement. |
| `AllowHostSources` | Defaults to `False`. `True` permits trusted custom/synthetic sources without a guard; it does not override a guard that returns denial. Do not use this flag for unknown native capture implementations. |

`SetDisplays` reuses retained sources, opens only newly requested IDs and closes removed sources after successful preparation. Invalid IDs or failure to open a new source leave the existing set intact, unless access to an existing source was revoked. Guard checks occur during preparation. The actual layout/identity of each child frame is checked on acquisition; a mismatched child permanently revokes the set. The call may block, and during preparation old and new sources can coexist. DXGI duplication resource limits may therefore reject a change. `ActiveDisplays` returns an independent ID array (empty if revoked or closed).

`NextSample` returns a single independent display at its original native resolution/format, sharing its immutable pixel buffer. Multiple displays are composed into RGB24 at one pixel per logical coordinate unit, with signed desktop placement and black gaps. Mixed DPI monitors may be resampled; the group is not an exact native-resolution mosaic. Overlapping logical rectangles are rejected (`lsUnsupported`); excessive bounding surfaces return `lsFull`. No partially acquired composite is published when any child returns `lsAgain` or another error. Children are sampled sequentially, not synchronously at the same instant. An authorization failure or unexpected identity revokes the context; open a new authorized context to recover. The group propagates damage relative to its last successfully published composition. An exact unchanged child contributes no region; an exact changed child contributes projected nearest-neighbor regions. Missing or stale child bases contribute the whole child. Changed layout/geometry invalidates the group base. Composition writes directly into one RGB24 destination, but still allocates a complete CPU image for multiple displays.

## Windows example

Use the [display_set project](../guides/examples.md#independent-physical-display-set) to enumerate and save selected displays. In a host application:

```pascal
uses lazdesk.core, lazdesk.capture, lazdesk.capture.displays,
  lazdesk.platform.native, lazdesk.settings, lazdesk.sharing;

// IDs is TLdDisplayIDs, filled using actual nonzero IDs from
// CreateNativeDisplays.Displays; never assume index = ID.
Options := DefaultSharingOptions(ppBalanced);
Options.Capture.Backend := 'gdi';
Options.Capture.AllowInput := False;
Options.Capture.SeparateCursor := False;
Source := CreateNativeDisplayCaptureSet(Options.Capture, IDs);
Sharing := TLdSharing.Create(Source, Options, True);
Control := Source as ILdDisplayCaptureSet;
// Set up preview/authorization as in the SDK integration guide.
// To change the physical set while local-only, use the same owner thread:
Require(Control.SetDisplays(NewIDs), 'Select physical displays');
Sharing.RequestCapture;
// Pump Sharing.Step until a fresh layout is available.
// Release preview/control references before closing the SDK.
```

`Control` is `ILdDisplayCaptureSet`; `Source` is `ILdCapture`; `Sharing` is `TLdSharing`; `Options` is `TLdSharingOptions`; `IDs` and `NewIDs` are `TLdDisplayIDs`. Free the sharing object in `finally`; it owns the capture closure with `OwnSource=True`. The display set is manually controlled by default. Alternatively, enable the SDK's automatic routing within the initial authorized catalogue; do not call `SetDisplays` directly while that mode is active. If a preview/share is configured to a display removed from the physical set, update that selection before resuming the share; never fall back to another display silently. Prefer stopping the remote share for changes that remove the active shared display until a new authorized sample and valid selection are available. See [sharing](sharing.md), [native capture](platform.native.md) and [performance](../technical/performance.md).

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.capture.displays.pas) · interface ends before line 42.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core,
  lazdesk.capture,
  lazdesk.desktop;

type
  /// Collection of physical display identifiers used to open capture sources.
  TLdDisplayIDs = array of QWord;

  /// Factory supplies a fresh, exclusively owned, read-only capture per ID.
  // Sources must describe precisely one display and operate on the owner thread.
  ILdDisplayCaptureFactory = interface
    ['{4564BD68-B8AE-4E10-A714-3994FF681600}']
    /// Open a capture for exactly the requested physical display identifier.
    function OpenDisplay(ID: QWord; out Source: ILdCapture): TLdStatus;
  end;

  /// Owner-thread interface for changing and querying the active physical sources.
  ILdDisplayCaptureSet = interface
    ['{4564BD68-B8AE-4E10-A714-3994FF681601}']
    /// Nonempty, unique nonzero IDs. Unchanged sources are reused. Failure
    // to open a new source does not replace the current authorized set.
    function SetDisplays(const IDs: TLdDisplayIDs): TLdStatus;
    /// Return the currently selected physical display identifiers.
    function ActiveDisplays: TLdDisplayIDs;
  end;
  // For synchronous, independently openable sources. One physical display is
  // passed through without a pixel copy. Multiple displays use a RGB24 logical
  // desktop grid (one pixel per logical unit); holes are black, overlap refused.
  // No automatic fallback, input or clipboard. A denied child revokes the set.
  // AllowHostSources is exclusively for trusted custom/synthetic sources.
/// Create a single capture abstraction over independently opened display sources.
function CreateDisplayCaptureSet(const Factory: ILdDisplayCaptureFactory;
  const IDs: TLdDisplayIDs; AllowHostSources: Boolean = False): ILdCapture;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdDisplaySet.SetDisplays` | 203 | lsClosed, lsDenied, lsFailed, lsInvalid, lsOk | — |

<!-- END GENERATED API -->

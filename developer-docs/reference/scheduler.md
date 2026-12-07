# Demand-driven capture scheduler

`ILdCaptureScheduler` tracks independent `ILdCaptureDemand` leases. A lease is an owner-thread object representing a consumer's requested cadence, not a thread or a new capture source. Releasing the last reference unregisters the demand; disabling it suppresses acquisition requests without destroying the reader.

The scheduler chooses the highest active demand, subject to the facade's physical capture ceiling. The sharing facade additionally checks whether any remote peer is ready to receive video. `RequestCapture` requests an initial/one-shot sample even without a preview. The guard remains independent of video demand. See [SDK integration](../guides/sdk.md).

Use a separate lease for each consumer. Do not retain unused active leases; release or disable hidden previews. The scheduler is not a synchronization mechanism for concurrent producers.

## Physical display demand metadata

`ILdDisplayDemandPlanner.SetCatalogue` sets the initial unique nonzero allowed IDs once. `ILdDisplayDemand.SetDisplayID(0)` denotes the complete catalogue (also for regions). The planner unions enabled consumers with additional explicit demands in catalogue order. Disabled or released demand leases do not pin sources. The planner is owner-thread-only and does not itself open any sources. A full-desktop/region layout is only valid if all catalogue IDs are present; selected-display layouts need the requested ID, and no unapproved IDs. `lsAgain` means the required layout is not yet available. The SDK coordinates physical acquisition, which remains one composite per acquisition.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.scheduler.pas) · interface ends before line 70.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  SysUtils,
  lazdesk.core,
  lazdesk.capture.displays;

type
  /// Owner-thread only. A preview owns a lease; releasing the last reference
  // unregisters demand. No reference from scheduler to the lease itself.
  ILdCaptureDemand = interface
    ['{C7849273-5CA0-4A56-A429-690D5523C8B2}']
    /// Enable or suspend the registered frame demand.
    procedure SetEnabled(Value: Boolean);
    /// Report whether this demand is active.
    function Enabled: Boolean;
    /// Update the maximum delivery cadence of the demand.
    procedure SetMaxFPS(Value: Integer);
    /// Return the configured maximum delivery cadence.
    function MaxFPS: Integer;
    /// Report whether the demand is due at the supplied monotonic time.
    function Due(NowMs: QWord): Boolean;
    /// Advance the demand deadline after delivering a sample.
    procedure Delivered(NowMs: QWord);
  end;

  /// Optional display routing metadata. ID=0 pins the entire approved desktop
  // (including regions expressed in that desktop's pixel coordinates).
  ILdDisplayDemand = interface
    ['{4E8B12F6-35C4-42AF-B679-29C24D7438E1}']
    /// Declare the physical display required by this demand; zero requests the complete catalogue.
    procedure SetDisplayID(ID: QWord);
    /// Check that a layout satisfies the requested display selection.
    function ValidateLayout(ID: QWord; const Layout: TLdDisplayLayout): TLdStatus;
  end;

  /// Planner combining authorized physical display demands.
  ILdDisplayDemandPlanner = interface
    ['{4E8B12F6-35C4-42AF-B679-29C24D7438E2}']
    /// Configure once, before routing. Catalogue order is preserved in all plans.
    function SetCatalogue(const IDs: TLdDisplayIDs): TLdStatus;
    /// Report whether an identifier belongs to the authorized display catalogue (zero means all).
    function Allowed(ID: QWord): Boolean;
    /// Combine active demands and additional requested IDs into the authorized source set.
    function Plan(const Additional: TLdDisplayIDs; out IDs: TLdDisplayIDs): TLdStatus;
    /// Check that a layout satisfies the requested display selection.
    function ValidateLayout(ID: QWord; const Layout: TLdDisplayLayout): TLdStatus;
  end;

  /// Capture cadence scheduler combining multiple independent consumer demands.
  ILdCaptureScheduler = interface
    ['{C7849273-5CA0-4A56-A429-690D5523C8B3}']
    /// Register an independent consumer demand with its own maximum cadence.
    function NewDemand(FPS: Integer): ILdCaptureDemand;
    /// Report whether a physical acquisition is due for the supplied time and demands.
    function Due(NowMs: QWord): Boolean;
    /// Advance the physical acquisition deadline after capture.
    procedure Captured(NowMs: QWord);
    /// Disable the scheduler and its registered demands.
    procedure Close;
  end;

/// Create a scheduler for owner-thread capture-demand management.
function CreateCaptureScheduler: ILdCaptureScheduler;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdCaptureScheduler.SetCatalogue` | 138 | lsClosed, lsInvalid, lsOk | — |
| `TLdCaptureScheduler.Plan` | 184 | lsClosed, lsInvalid, lsOk, lsUnsupported | — |
| `TLdCaptureScheduler.ValidateLayout` | 232 | lsAgain, lsClosed, lsDenied, lsInvalid, lsOk | — |
| `TLdDemand.SetMaxFPS` | 281 | — | ELazDesk: Preview FPS must be 1..60 |
| `TLdCaptureScheduler.NewDemand` | 305 | — | ELazDesk: Capture scheduler closed |

<!-- END GENERATED API -->

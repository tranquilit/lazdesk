# Read-only CPU surface leases

`CreateSurface` wraps an immutable packed `TLdFrame` without copying. `Region` returns a view into the same allocation; the returned stride is the parent stride, not necessarily the width times bytes per pixel. `MapRead` returns a lease that keeps storage alive. Never write via `Data` or keep its pointer after releasing the lease. `ToFrame` materializes packed rows only when needed. The optional budget charges each backing allocation once until the last surface/lease is released; it does not track detached `TLdFrame` references, GPU memory, or total RSS. Native GPU-backed surfaces remain future work.

```pascal
Require(CreateSurface(Frame, Surface, Budget), 'Surface');
Require(Surface.Region(Area, View), 'Region');
Require(View.MapRead(Lease), 'Read lease');
// Lease.Data points to the first pixel; Lease.Info.Stride is the row step.
Require(View.ToFrame(Packed), 'Packed compatibility frame');
```

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.surface.pas) · interface ends before line 41.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core,
  lazdesk.transport;

type
  /// A read lease owns the storage, even after the surface itself is released.
  // Data is read-only. Never retain the pointer past release of the lease.
  // Stride may exceed Width * BytesPerPixel (e.g. a region of a CPU buffer).
  ILdSurfaceRead = interface
    ['{EFAD7E24-72BC-46E8-AFB7-E9ACDFB9A241}']
    /// Return a read-only pointer valid for the lifetime of this read lease.
    function Data: PByte;
    /// Return the geometry and metadata of this surface or mapped view, including its stride.
    function Info: TLdFrameInfo;
  end;

  /// Immutable CPU surface contract supporting borrowed region views and read leases.
  ILdSurface = interface
    ['{EFAD7E24-72BC-46E8-AFB7-E9ACDFB9A242}']
    /// Return the geometry and metadata of this surface or mapped view, including its stride.
    function Info: TLdFrameInfo;
    /// Acquire a read lease retaining the underlying storage.
    function MapRead(out Lease: ILdSurfaceRead): TLdStatus;
    /// Create a bounded view into the same backing storage without copying pixels.
    function Region(const Area: TLdRect; out View: ILdSurface): TLdStatus;
    /// Return a portable frame, materializing a view when a contiguous frame is required.
    function ToFrame(out Frame: TLdFrame): TLdStatus;
  end;

/// A CPU surface holds one immutable reference, not a copy. Optional budget
// charges the backing buffer once, independent of how many region leases exist.
function CreateSurface(const Frame: TLdFrame; out Surface: ILdSurface;
  const Budget: ILdQueueBudget = nil): TLdStatus;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdCpuSurface.MapRead` | 120 | lsOk | — |
| `TLdCpuSurface.Region` | 126 | lsInvalid, lsOk | — |
| `TLdCpuSurface.ToFrame` | 141 | lsOk | — |
| `CreateSurface` | 163 | lsFull, lsInvalid, lsOk | — |

<!-- END GENERATED API -->

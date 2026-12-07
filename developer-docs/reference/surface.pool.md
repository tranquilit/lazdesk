# Reusable immutable surfaces

`lazdesk.surface.pool`

`TLdSurfacePool` maintains two reusable snapshot slots. Host owns canonical pixels; `MarkDirty(Area)` must follow every canonical mutation, before `Snapshot`. `Reset` drops snapshots on replacement/geometry change; stats are cumulative. `Snapshot(Source,Frame)` returns False for invalid source, otherwise immutable snapshot; if both slots are retained, makes a private copy rather than blocking. `MarkDirty` raises `ELazDesk` for invalid area or area outside existing slots.

```pascal
Pool := TLdSurfacePool.Create;
try
  Pool.Reset;
  if Pool.Snapshot(Source, Published) then ;
  Require(ApplyPatch(Source, R, Patch), 'patch');
  Pool.MarkDirty(R);
  if Pool.Snapshot(Source, Published) then ;
finally
  Pool.Free;
end;
```

`Stats` counts Allocations, Reuses, PrivateCopies and CopiedBytes. Internal `TLdSurfaceSlot` holds frame and dirty spans. Prefer `CreatePooledCompositor` for patch reconstruction.

**Risk:** an omitted MarkDirty can publish stale pixels. Use one owner; readers on other threads may retain immutable references but must never modify them. Reset on whole-frame replacement even if size unchanged. Retained external snapshots increase memory outside bounded slots.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.surface.pool.pas) · interface ends before line 44.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core;

type
  /// Counters for reusable compositor surfaces and their allocations.
  TLdSurfacePoolStats = record
    Allocations, Reuses, PrivateCopies, CopiedBytes: QWord;
  end;

  /// One reusable surface and the metadata needed to track its current content.
  TLdSurfaceSlot = record
    Frame: TLdFrame;
    Left, Right: array of Integer;
  end;

  /// Owner-thread only. Source is a private canonical surface: call MarkDirty
  // after every mutation and Reset on replacement/geometry change. Published
  // snapshots may be retained on other threads, but must never be mutated.
  TLdSurfacePool = class
  // Private implementation members omitted.
  public
    /// Reset the pool's current base and associated surface state.
    procedure Reset;
    /// Mark regions whose contents need refreshing in reusable surfaces.
    procedure MarkDirty(const Area: TLdRect);
    /// Produce a frame snapshot from the current compositor surface state.
    function Snapshot(const Source: TLdFrame; out Frame: TLdFrame): Boolean;
    /// Return pool allocation and reuse statistics.
    property Stats: TLdSurfacePoolStats read fStats;
  end;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdSurfacePool.MarkDirty` | 66 | — | ELazDesk: Invalid surface damage; ELazDesk: Surface damage outside geometry |

<!-- END GENERATED API -->

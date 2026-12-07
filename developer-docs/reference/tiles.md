# Versioned tile cache

`lazdesk.tiles`

`TLdTileCache.Create(TileSize=256)` validates 64–1024. It compares immutable current and previous images and stores the most recent encoding of changed tiles; effective `TileSize` may grow to limit tile count. `Update(Frame,Encoder,Snapshot)` returns `lsOk` snapshot with Baseline, Sequence, TimeMs and tile versions; initializes a new baseline on geometry/codec changes or cache overflow. A new baseline itself does **not** encode every tile; consumers must have a complete frame. H.264/invalid sequence/invalid frame rejected. `Reset` drops prior reference and encoded cache.

`TileDelta(Snapshot,BaseSequence,MaxBytes,Delta)` reuses cached encodings newer than base, updates their metadata to snapshot sequence/time. `lsAgain` already up to date; `lsFull` base older than baseline or byte/patch limit; `lsInvalid` bad inputs. Supports distinct consumer ACK sequences without per-client encode.

```pascal
Cache := TLdTileCache.Create(256);
try
  Require(Cache.Update(First, Encoder, Snapshot), 'baseline');
  // deliver independent First to every consumer before deltas
  Require(Cache.Update(Current, Encoder, Snapshot), 'update');
  S := TileDelta(Snapshot, AckSeq, LDMaxPayload - 8, U);
finally
  Cache.Free;
end;
```

**Risk:** one owner thread and one source/codec/quality per cache. Reset on encoder parameter change. Snapshot arrays and strings are immutable; don't update retained aliases. Fallback to full if lsFull. `delta_roundtrip.lpi` demonstrates two different consumer bases.

## Shared retained-payload budget

The optional constructor `Budget` charges the raw comparison base and encoded tile payloads retained by this cache. `Stats` reports `RetainedBytes`, `PeakBytes` and `BudgetDrops`; the peak and rejection counters are cumulative over the cache lifetime. On budget denial the cache establishes a new baseline, so older peers need a complete frame (`TileDelta = lsFull`). If even the raw base does not fit, only its sequence metadata is retained and a future sample establishes another baseline. No stale or falsely unchanged delta is returned. `Reset` and destruction release retained reservations. Transient encoding allocations, external snapshots and shared references elsewhere are not covered; the same buffer can be charged by two independent retaining components.

```pascal
Budget := CreateQueueBudget(64*1024*1024);
Cache := TLdTileCache.Create(256, Budget);
```

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.tiles.pas) · interface ends before line 74.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core,
  lazdesk.codec,
  lazdesk.transport;

type
  /// Retained encoded/cache bytes, peak retention and budget-related drops.
  TLdTileCacheStats = record
    RetainedBytes, PeakBytes, BudgetDrops: QWord;
  end;

  /// Encoded patch together with the sequence at which its pixels last changed.
  TLdVersionedTile = record
    Version: QWord;
    Patch: TLdEncodedPatch;
  end;

  /// Collection of versioned tile encodings.
  TLdVersionedTiles = array of TLdVersionedTile;

  /// Immutable snapshot. Baseline is the first sequence in this generation.
  // A consumer acknowledges a complete image, not individual tiles.
  TLdTileSnapshot = record
    Baseline, Sequence, TimeMs: QWord;
    Tiles: TLdVersionedTiles;
  end;

  /// Owner-thread only, one cache per source/codec/quality. Call Reset after
  // changing encoder parameters. No transport, client or protocol dependency.
  TLdTileCache = class
  // Private implementation members omitted.
  public
    /// Create a tile cache with a requested 64..1024 pixel tile size and optional budget.
    constructor Create(TileSize: Integer = 256; const Budget: ILdQueueBudget = nil);
    /// Release the cached frame, encodings and budget reservations.
    destructor Destroy; override;
    /// Invalidate the current tile base and release retained data.
    procedure Reset;
    /// Update the tile cache for a source frame, using damage metadata only when its base matches.
    function Update(const Frame: TLdFrame; const Encoder: ILdEncoder;
      out Snapshot: TLdTileSnapshot): TLdStatus; overload;
    /// Update the tile cache for a source frame, using damage metadata only when its base matches.
    function Update(const Frame: TLdFrame; const Encoder: ILdEncoder;
      const Damage: TLdFrameDamage; out Snapshot: TLdTileSnapshot): TLdStatus; overload;
    /// Effective tile size, which may grow to respect the patch-count bound.
    property TileSize: Integer read fTileSize;
    /// Return cache retention and budget statistics.
    property Stats: TLdTileCacheStats read fStats;
  end;

/// Reuse the newest encoding of each tile changed after BaseSequence. All
// patches describe Snapshot.Sequence, even if their pixels were encoded earlier.
// lsAgain: the consumer is up to date; lsFull: a complete image is required.
function TileDelta(const Snapshot: TLdTileSnapshot; BaseSequence: QWord;
  MaxBytes: Integer; out Delta: TLdEncodedUpdate): TLdStatus;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdTileCache.Create` | 80 | — | ELazDesk: Tile size must be between 64 and 1024 |
| `TLdTileCache.Update` | 164 | lsInvalid, lsOk | — |
| `TileDelta` | 257 | lsAgain, lsFull, lsInvalid, lsOk | — |

<!-- END GENERATED API -->

# Optional clipboard synchronization

`lazdesk.clipboard.sync` · LazDeskCore · owner-thread only.

`TLdClipboardSync.Create(Client, Local, Directions, IntervalMs=500)` borrows a live client and retains `ILdClipboard`. Directions: `csToRemote`, `csFromRemote` or both. Interval 250–60000 ms. Invalid arguments raise `ELazDesk`. Only granted clipboard permissions are used. Call `Step` after `Client.Poll`; free the synchronizer before destroying the client. Never issue or consume manual clipboard transactions while it is active.

```pascal
Sync := TLdClipboardSync.Create(Client, CreateMemoryClipboard,
  [csToRemote, csFromRemote]);
// after Client.Poll: Sync.Step;
// free Sync before Client
```

Initial values establish baselines, not transfers. Nonempty valid UTF-8 changes propagate; empty or nontext contents are not intentionally copied. The latest local change wins if it overlaps a remote read. Equality checks and readback after a local write suppress echoes. One outstanding transaction, no unbounded queue; pauses/epochs discard baselines and outstanding replies rather than replay old text. `Stats` counts reads, successful remote writes, local applications, conflicts and errors; `Pending` reports the transaction. `Step` returns `lsAgain` when idle/pending, `lsOk` on progress, `lsClosed` on disconnection or the local/remote operation status. No clipboard payload logging.

**Risks:** polling misses changes between samples, platform text conversion can alter contents, local writes can fail or block; no file/image sync, revision protocol or distributed conflict resolution. A failed local read delays propagation. Explicit opt-in only; do not enable on sensitive desktops without consent.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.clipboard.sync.pas) · interface ends before line 62.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core,
  lazdesk.clipboard,
  lazdesk.session;

type
  /// Direction of clipboard synchronization relative to the viewer.
  TLdClipboardDirection = (csToRemote, csFromRemote);

  /// Set of permitted synchronization directions.
  TLdClipboardDirections = set of TLdClipboardDirection;

  /// Counters describing clipboard synchronization activity and failures.
  TLdClipboardSyncStats = record
    Reads, Writes, Applied, Conflicts, Errors: QWord;
  end;

  /// State of the outstanding clipboard synchronization operation.
  TLdClipboardOperation = (coNone, coRead, coWrite);

  /// Owner-thread, opt-in text synchronization. This object exclusively owns
  // the client's clipboard request/reply API while attached. It borrows the
  // client (free the synchronizer before destroying the client).
  TLdClipboardSync = class
  // Private implementation members omitted.
  public
    /// Bind the local clipboard and configure the synchronization directions and polling interval.
    constructor Create(Client: TLdRemoteClient; const Local: ILdClipboard;
      Directions: TLdClipboardDirections; IntervalMs: Cardinal = 500);
    /// lsOk = progress; lsAgain = idle/busy; errors are nonfatal locally.
    // A disconnected session returns lsClosed. Never call manual clipboard
    // APIs concurrently with this state machine.
    function Step: TLdStatus;
    /// Return the synchronization counters.
    property Stats: TLdClipboardSyncStats read fStats;
    /// Current clipboard operation state (none, read or write).
    property Pending: TLdClipboardOperation read fOperation;
  end;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdClipboardSync.Create` | 66 | — | ELazDesk: Invalid clipboard sync configuration |
| `TLdClipboardSync.Step` | 123 | lsAgain, lsClosed, lsOk | — |

<!-- END GENERATED API -->

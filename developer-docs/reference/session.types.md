# Common session types

`lazdesk.session.types`

Canonical state, peer information, events, stream options and statistics shared by the client/server roles. `TLdPeerInfo.ID` is server-local, not an authentication credential. Time counters are monotonic milliseconds. `TLdStreamOptions.FPS` is 1–60; `Quality=0` leaves the encoder unchanged; a positive value requires supported quality control. Tile cache requires asynchronous encoding and damage support. See [sessions](session.md) for behavior and [settings](settings.md) for SDK profiles. The legacy unit aliases these exact types.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.session.types.pas) · interface ends before line 55.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core,
  lazdesk.metrics;

type
  /// Protocol session state: awaiting authentication, active or closed.
  TLdSessionState = (ssWaiting, ssActive, ssClosed);

  /// Callback receiving a textual session diagnostic.
  TLdSessionDiagnostic = procedure(const Message: string);

  /// Snapshot of a peer's identifier, connection/authentication timestamps, grants and last error.
  TLdPeerInfo = record
    ID, ConnectedAt, AuthenticatedAt, LastAckSequence: QWord;
    State: TLdSessionState;
    Permissions: TLdPermissions;
    LastError: string;
  end;

  /// Collection of peer information snapshots.
  TLdPeerInfos = array of TLdPeerInfo;

  /// Owner-thread peer lifecycle callback with read-only information about the peer.
  TLdPeerEvent = procedure(Sender: TObject; const Info: TLdPeerInfo) of object;

  /// Live video cadence, quality and differential/tile-cache options.
  TLdStreamOptions = record
    FPS, Quality: Integer;  // Quality=0 leaves encoder quality unchanged
    EnableDamage, EnableTileCache: Boolean;
  end;

  /// Server counters, rates, retention and capture/encode/ACK timing statistics.
  TLdServerStats = record
    Captures, FullFrames, DeltaFrames, CursorUpdates, VideoBytes, SkippedUnchanged,
      CongestedTicks, DesktopEpochs: QWord;
    TileCacheBytes, TileCachePeakBytes, TileCacheBudgetDrops: QWord;
    FPS, Quality: Integer;
    CaptureTime, EncodeTime, AckTime: TLdTiming;
    ActivePeers, OutstandingFrames: Integer;
  end;

  /// Client reception, decoding and presentation statistics.
  TLdClientStats = record
    DecodedFrames, RejectedFrames, VideoBytes: QWord;
    DecodeTime, PresentTime: TLdTiming;
    QueuedMessages: Integer;
  end;
```

<!-- END GENERATED API -->

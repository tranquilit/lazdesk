unit lazdesk.session.types;

{$mode objfpc}{$H+}

interface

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

implementation

end.

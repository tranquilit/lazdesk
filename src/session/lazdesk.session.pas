unit lazdesk.session;

{$mode objfpc}{$H+}

interface

// Compatibility facade. Existing applications can keep this uses clause.
// New applications that only need one role can import the corresponding
// session unit and lazdesk.session.types directly.
uses
  lazdesk.session.types,
  lazdesk.session.server,
  lazdesk.session.client;

const
  /// Compatibility alias for the protocol session state declared in lazdesk.session.types.
  ssWaiting = lazdesk.session.types.ssWaiting;
  /// Compatibility alias for the protocol session state declared in lazdesk.session.types.
  ssActive = lazdesk.session.types.ssActive;
  /// Compatibility alias for the protocol session state declared in lazdesk.session.types.
  ssClosed = lazdesk.session.types.ssClosed;

type
  /// Compatibility alias for the public type declared in lazdesk.session.types.
  TLdSessionState = lazdesk.session.types.TLdSessionState;

  /// Compatibility alias for the public type declared in lazdesk.session.types.
  TLdSessionDiagnostic = lazdesk.session.types.TLdSessionDiagnostic;

  /// Compatibility alias for the public type declared in lazdesk.session.types.
  TLdPeerInfo = lazdesk.session.types.TLdPeerInfo;

  /// Compatibility alias for the public type declared in lazdesk.session.types.
  TLdPeerInfos = lazdesk.session.types.TLdPeerInfos;

  /// Compatibility alias for the public type declared in lazdesk.session.types.
  TLdPeerEvent = lazdesk.session.types.TLdPeerEvent;

  /// Compatibility alias for the public type declared in lazdesk.session.types.
  TLdStreamOptions = lazdesk.session.types.TLdStreamOptions;

  /// Compatibility alias for the public type declared in lazdesk.session.types.
  TLdServerStats = lazdesk.session.types.TLdServerStats;

  /// Compatibility alias for the public type declared in lazdesk.session.types.
  TLdClientStats = lazdesk.session.types.TLdClientStats;

  /// Compatibility alias for the implementation type in lazdesk.session.server.
  TLdServerSession = lazdesk.session.server.TLdServerSession;

  /// Compatibility alias for the implementation type in lazdesk.session.server.
  TLdRemoteServer = lazdesk.session.server.TLdRemoteServer;

  /// Compatibility alias for the implementation type in lazdesk.session.client.
  TLdRemoteClient = lazdesk.session.client.TLdRemoteClient;

implementation

end.

unit lazdesk.sharing;

{$mode objfpc}{$H+}{$B-}

interface

uses
  SysUtils,
  lazdesk.core,
  lazdesk.metrics,
  lazdesk.options,
  lazdesk.cursor,
  lazdesk.capture,
  lazdesk.desktop,
  lazdesk.desktop.worker,
  lazdesk.input,
  lazdesk.clipboard,
  lazdesk.codec,
  lazdesk.tiles,
  lazdesk.transport,
  lazdesk.protocol,
  lazdesk.video.fragments,
  lazdesk.render,
  lazdesk.security,
  lazdesk.audit;

type
  TLdPeerMetrics = record
    AckTime: TLdTiming;
    FullFrames, DeltaFrames, AckedFrames, NackedFrames, FragmentsSent,
      SentBytes, SendRetries: QWord;
  end;

  TLdSharingMetrics = record
    StepTime, StepInterval, GuardTime, AuditTime, SendTime, ReadTime,
      FlushTime, ScheduleTime, AcquireTime, CaptureTime, TileTime,
      EncodeTime, SelectionTime, PreviewTime, InputTime, AckTime: TLdTiming;
    GuardPending, Suspensions, Resumptions, DamageHints, DeltaRejected,
      DeltaBytesSaved, CursorMessages, AdaptiveChanges: QWord;
    CapturedFrames, VideoFrames, FullFrames, DeltaFrames, AckedFrames,
      NackedFrames, FragmentsSent, SentBytes, SendRetries, CaptureAgain: QWord;
  end;

  /// Sharing lifecycle, independent of the operation result TLdStatus.
  // Created is the zero-initialized state; Stopped, Revoked and Failed are terminal.
  TLdSharingStatus = (lssCreated, lssStarting, lssRunning, lssPaused,
    lssStopping, lssStopped, lssRevoked, lssFailed, lssSuspended);

  /// Explicit host attestation only when the OS guard cannot verify access.
  // Never overrides a denial. Default nil fails closed.
  TLdVerifyDesktop = function: Boolean of object;

  /// Read-only peer summary; IDs are never reused by a sharing instance.
  TLdPeerInfo = record
    ID, LastSeen, LastAckSequence, Epoch: QWord;
    InFlightBytes: Integer;
    Metrics: TLdPeerMetrics;
    WaitingAck: Boolean;
    Identity, AuditFile: string;
    Authenticated, ControlRequested, ControlEnabled: Boolean;
    Permissions: TLdPermissions;
  end;
  /// Snapshot of the attached clients.
  TLdPeers = array of TLdPeerInfo;

  { Internal session state. No public factory or independent lifecycle. }
  TLdSharePeer = class
    ID, Base, Cancelled, Epoch, LayoutEpoch, LastSeen, LastPing, Started, LastFull, TransferAt: QWord;
    Metrics: TLdPeerMetrics;
    MetricTransferAt, StateEpoch, CursorSerial: QWord;
    LastCursor: TLdCursor;
    LastState: RawByteString;
    FeedbackAt, FeedbackMs: QWord;
    Connection: ILdConnection;
    Transport: ILdTransport;
    Auth: ILdAuthenticator;
    Identity: string;
    Audit: TLdAuditLog;
    Permissions: TLdPermissions;
    Accepted, Requested, Dead: Boolean;
    Transfer: TLdVideoTransfer;
    WaitingAck: Boolean;
    destructor Destroy; override;
  end;

  /// One capture, one common JPEG stream, independent peer references.
  // All operations except Status and the Revocation latch run on the owner thread.
  // AddPeer is the host's explicit consent to viewing by the supplied
  // authenticated identity. Callbacks must not mutate or destroy the sharing.
  TLdSharing = class
  private
    fMetrics: TLdSharingMetrics;
    fLastStepAt: QWord;
    fHasStep: Boolean;
    fOptions: TLdOptions;
    fServices: TLdDesktopServices;
    fSource: ILdCapture;
    fGuard: ILdDesktopGuard;
    fPoll: ILdDesktopPoll;
    fAccessInfo: TLdDesktopAccessInfo;
    fInStep, fAuthorized, fWasPaused, fReleasePending, fSeparateWasActive: Boolean;
    fEffectiveFPS: Integer;
    fAdaptAt, fLastDamageBase, fCursorSerial: QWord;
    fCursor: TLdCursor;
    fStreamMessage: RawByteString;

    fRevision: ILdDesktopRevision;
    fRevocation: ILdDesktopRevocation;
    fStatus: LongInt; // atomic Ord(TLdSharingStatus), written only by the owner
    fTrustedSource, fBusy, fClipboardEnabled: Boolean;
    fVerifyDesktop: TLdVerifyDesktop;
    fProtocol: ILdProtocol;
    fEncoder: ILdEncoder;
    fCache: TLdTileCache;
    fTiles: TLdTileSnapshot;
    fPeers: array of TLdSharePeer;
    fPeerID, fControlID, fSeq, fEpoch, fNativeRevision, fNextCapture, fNextPreview, fCaptureAt: QWord;
    fFrame: TLdFrame;
    fFull: RawByteString;
    fLayout, fSourceLayout: TLdDisplayLayout;
    fArea, fPreviousOverlay: TLdRect;
    fSourceW, fSourceH: Integer;
    fPreview: ILdFrameSink;
    fPreviewIndependent: Boolean;
    fPreviewMonitor, fPreviewW, fPreviewH, fPreviewFPS: Integer;
    fAuditDirectory, fLastError: string;
    function GetStatus: TLdSharingStatus;
    procedure SetStatus(Value: TLdSharingStatus);
    procedure CheckOwnerOperation;
    procedure CheckConfigurable;
    procedure SetVerifyDesktop(Value: TLdVerifyDesktop);
    function AccessAllowed: Boolean;
    function PollAccess: TLdStatus;
    procedure SuspendDesktop;
    procedure AdjustRate(NowMs: QWord);
    procedure PublishCursor(P: TLdSharePeer);
    procedure UpdateCursor(const Value: TLdCursor);
    function IndexOf(ID: QWord): Integer;
    function Log(P: TLdSharePeer; const EventName, Actor, Detail, Outcome: string): Boolean;
    function Send(P: TLdSharePeer; Kind: TLdMessageKind; const Data: RawByteString): TLdStatus;
    function ReleaseControl(const Reason: string): Boolean;
    procedure ResetPeerInput(P: TLdSharePeer);
    procedure RemoveAt(Index: Integer; const Reason: string);
    procedure StopInternal(const Reason: string; FinalStatus: TLdSharingStatus);
    procedure Invalidate(const Reason: string);
    procedure Handle(P: TLdSharePeer; const Msg: TLdMessage);
    procedure ReadPeer(P: TLdSharePeer);
    procedure FlushPeer(P: TLdSharePeer);
    procedure SchedulePeer(P: TLdSharePeer; NowMs: QWord);
    function Acquire(NowMs: QWord; NeedVideo: Boolean): TLdStatus;
    function GetMonitor: Integer;
    function GetFPS: Integer;
    function GetQuality: Integer;
    procedure SetMonitor(Value: Integer);
    procedure SetFPS(Value: Integer);
    procedure SetQuality(Value: Integer);
    function GetClientCount: Integer;
    procedure SetAuditDirectory(const Value: string);
  public
    /// Owner-thread snapshot; cumulative until ResetMetrics.
    function Metrics: TLdSharingMetrics;
    procedure ResetMetrics;
    function CaptureBackend: string;
    function JpegBackend: string;
    function WorkerMetrics: TLdDesktopWorkerStats;
    function TileMetrics: TLdTileCacheStats;
    /// Video settings applied to the common stream, including actual FPS cap.
    function StreamInfo: TLdStreamInfo;
    function SeparateCursorActive: Boolean;
    property EffectiveFPS: Integer read fEffectiveFPS;
    property DesktopAccess: TLdDesktopAccessInfo read fAccessInfo;
    property ControllerID: QWord read fControlID;
    property Epoch: QWord read fEpoch;
    /// Native backend is opened by Start; link lazdesk.platform.native.
    constructor Create(const Options: TLdOptions); overload;
    /// Explicit host-supplied source and services, e.g. synthetic tests.
    // The host vouches for unguarded sources. The facade owns Capture.Close.
    constructor Create(const Source: ILdCapture; const Options: TLdOptions;
      const Input: ILdInputInjector = nil; const Clipboard: ILdClipboard = nil); overload;
    /// Stop all sessions and release native resources.
    destructor Destroy; override;
    /// Open the desktop context, without acquiring images until demanded.
    procedure Start;
    /// Terminal, idempotent stop, including before Start. Create a new context to restart.
    procedure Stop;
    /// Advance bounded protocol work and at most one capture opportunity.
    function Step: TLdStatus;
    /// Apply initial/live options. Backend, cursor, native input, tile size and
    // transport policy are initial-only. Geometry/quality changes invalidate video references.
    procedure Configure(const Options: TLdOptions);
    /// Attach one local preview following the shared selection; nil disables it.
    procedure SetPreview(const Sink: ILdFrameSink); overload;
    /// Attach an independently sized and selected local preview.
    procedure SetPreview(const Sink: ILdFrameSink; DisplayIndex, MaxWidth, MaxHeight,
      FrameRate: Integer); overload;
    /// Enumerate displays in the latest authorized capture; no fresh OS query.
    function Displays: TLdDisplays;
    /// Attach a logical transport after local viewing consent and channel validation.
    // Token must be random 32..256 bytes, unique per invitation; Identity is
    // verified by the host, never read from a peer-provided display name.
    function AddPeer(const Transport: ILdTransport; const Token: RawByteString;
      const Identity: string): QWord; overload;
    /// Transfer an owning logical connection, including tunnel callbacks.
    function AddPeer(const Connection: ILdConnection; const Token: RawByteString;
      const Identity: string): QWord; overload;
    /// Disconnect one peer and finalize its journal.
    procedure RemovePeer(ID: QWord);
    /// Change local permissions; view must remain granted or remove the peer.
    procedure SetPermissions(ID: QWord; Permissions: TLdPermissions);
    /// Local consent to keyboard/mouse control. Exclusive by default.
    procedure GrantControl(ID: QWord; Enable: Boolean);
    /// Return peer summaries for host consent UI and audit history.
    function Peers: TLdPeers;
    /// Enable native clipboard services before Start; remote grants remain separate.
    procedure EnableClipboard;
    /// Suspend a running share and revoke control; local preview may continue.
    // Repeated Pause is harmless; other non-running states are rejected.
    procedure Pause;
    /// Resume a paused share; control must be granted again.
    // Repeated Resume while running is harmless; other states are rejected.
    procedure Resume;
    /// Atomic lifecycle snapshot; safe to read from any thread while this object lives.
    // Does not query the native guard or imply that a pending revocation is processed.
    property Status: TLdSharingStatus read GetStatus;
    /// Signal loss from any thread; Step performs coordinated teardown.
    property Revocation: ILdDesktopRevocation read fRevocation;
    /// Optional host attestation for a platform with an incomplete native guard.
    property VerifyDesktop: TLdVerifyDesktop read fVerifyDesktop write SetVerifyDesktop;
    /// Local private directory for per-peer JSONL files; set before Start.
    property AuditDirectory: string read fAuditDirectory write SetAuditDirectory;
    /// Current validated options.
    property Options: TLdOptions read fOptions write Configure;
    /// Selected display index, -1 entire authorized desktop.
    property Monitor: Integer read GetMonitor write SetMonitor;
    /// Maximum shared capture cadence.
    property FPS: Integer read GetFPS write SetFPS;
    /// JPEG quality, 1..100.
    property Quality: Integer read GetQuality write SetQuality;
    /// Number of attached clients, including unauthenticated connections.
    property ClientCount: Integer read GetClientCount;
    /// Latest local failure message (owner thread only; no authentication payloads).
    property LastError: string read fLastError;
  end;

/// Human-readable lifecycle label for a host UI or diagnostic.
function SharingStatusText(Value: TLdSharingStatus): string;

implementation

uses
  Math,
  lazdesk.source,
  lazdesk.codec.jpeg,
  lazdesk.processing,
  lazdesk.serialization,
  lazdesk.presentation;

const
  /// Fixed bounds, not user-facing tuning options.
  MaxPeers = 8;
  MaxMessagesPerStep = 16;
  AuthTimeout = 10000;
  PeerTimeout = 20000;
  FrameTimeout = 15000;
  PingInterval = 5000;

function SharingStatusText(Value: TLdSharingStatus): string;
const
  Names: array[TLdSharingStatus] of string = ('Created', 'Starting', 'Running',
    'Paused', 'Stopping', 'Stopped', 'Revoked', 'Failed', 'Suspended');
begin
  Result := Names[Value];
end;

destructor TLdSharePeer.Destroy;
begin
  Audit.Free;
  inherited Destroy;
end;

constructor TLdSharing.Create(const Options: TLdOptions);
begin
  inherited Create;
  if not ValidOptions(Options) then
    raise ELazDesk.Create('Invalid sharing options');
  fOptions := Options;
  fEffectiveFPS := Options.FPS;
  fProtocol := CreateProtocol;
  fRevocation := CreateDesktopRevocation;
  fAuditDirectory := IncludeTrailingPathDelimiter(GetAppConfigDir(False)) + 'sessions';
  fEpoch := 1;
end;

constructor TLdSharing.Create(const Source: ILdCapture; const Options: TLdOptions;
  const Input: ILdInputInjector; const Clipboard: ILdClipboard);
begin
  Create(Options);
  if Source = nil then
    raise ELazDesk.Create('Missing host capture');
  fTrustedSource := True;
  fServices.Capture := Source;
  Supports(Source, ILdCursorProvider, fServices.Cursor);
  fServices.Input := Input;
  fServices.Clipboard := Clipboard;
end;

destructor TLdSharing.Destroy;
begin
  try
    StopInternal('destroyed', lssStopped);
  finally
    inherited Destroy;
  end;
end;

function TLdSharing.GetStatus: TLdSharingStatus;
begin
  Result := TLdSharingStatus(InterlockedCompareExchange(fStatus, 0, 0));
end;

procedure TLdSharing.SetStatus(Value: TLdSharingStatus);
begin
  InterlockedExchange(fStatus, Ord(Value));
end;

procedure TLdSharing.CheckOwnerOperation;
begin
  if fBusy or (Status in [lssStarting, lssStopping]) then
    raise ELazDesk.Create('Sharing callbacks must not mutate the active sharing');
end;

procedure TLdSharing.CheckConfigurable;
begin
  CheckOwnerOperation;
  if not (Status in [lssCreated, lssRunning, lssPaused]) then
    raise ELazDesk.Create('Sharing context is closed');
end;

procedure TLdSharing.SetVerifyDesktop(Value: TLdVerifyDesktop);
begin
  CheckConfigurable;
  fVerifyDesktop := Value;
end;

procedure TLdSharing.SetAuditDirectory(const Value: string);
begin
  CheckOwnerOperation;
  if (Status <> lssCreated) or (Value = '') then
    raise ELazDesk.Create('Audit directory must be set before Start');
  fAuditDirectory := Value;
end;

procedure TLdSharing.EnableClipboard;
begin
  CheckOwnerOperation;
  if Status <> lssCreated then
    raise ELazDesk.Create('Enable clipboard before Start');
  fClipboardEnabled := True;
end;

procedure TLdSharing.Start;
var
  O: TLdCaptureOptions;
begin
  CheckOwnerOperation;
  if Status <> lssCreated then
    raise ELazDesk.Create('Sharing already started or closed');
  SetStatus(lssStarting);
  try
    O := DefaultCaptureOptions;
    O.Backend := fOptions.Backend;
    O.FPS := fOptions.FPS;
    if fPreviewIndependent then
      O.FPS := Max(O.FPS, fPreviewFPS);
    O.Monitor := 0; // authorized virtual desktop (portal/primary on Wayland/macOS)
    O.AllowInput := fOptions.AllowControl;
    O.SeparateCursor := True;
    if fServices.Capture = nil then
      if SameText(O.Backend, 'synthetic') or SameText(O.Backend, 'synthetic-dual') then
      begin
        fServices.Capture := CreateCapture(O);
        fTrustedSource := True;
      end
      else
        OpenDesktopServices(O, fClipboardEnabled, fServices);
    fSource := fServices.Capture;
    Supports(fSource, ILdDesktopGuard, fGuard);
    Supports(fSource, ILdDesktopPoll, fPoll);
    Supports(fSource, ILdDesktopRevision, fRevision);
    if not AccessAllowed then
      raise ELazDesk.Create('Desktop authorization unavailable');
    if fRevision <> nil then
      fNativeRevision := fRevision.Revision;
    fEncoder := CreateJpegEncoder(fOptions.Quality, Max(1, fOptions.JpegThreads));
    fCache := TLdTileCache.Create(fOptions.TileSize);
    SetStatus(lssRunning);
  except
    on E: Exception do
    begin
      fLastError := 'Sharing start failed: ' + E.ClassName;
      StopInternal('startup failed', lssFailed);
      raise;
    end;
  end;
end;

function TLdSharing.PollAccess: TLdStatus;
var
  T: QWord;
  D: ILdDesktopAccessDetails;
  Reason: string;
begin
  T := GetTickCount64;
  fAccessInfo := Default(TLdDesktopAccessInfo);
  Result := lsDenied;
  try
    if (fRevocation = nil) or fRevocation.Revoked(Reason) then
    begin
      fAccessInfo.Revoked := True;
      Exit;
    end;
    if fGuard = nil then
    begin
      if fTrustedSource then Result := lsOk;
      Exit;
    end;
    if fInStep and (fPoll <> nil) then Result := fPoll.PollAccess
    else Result := fGuard.CheckAccess;
    if Supports(fGuard, ILdDesktopAccessDetails, D) then fAccessInfo := D.AccessDetails;
    if fAccessInfo.Revoked then Result := lsDenied;
    if (Result = lsUnsupported) and Assigned(fVerifyDesktop) and fVerifyDesktop() then
      Result := lsOk;
  finally
    case Result of
      lsOk: fAccessInfo.Reason := darNone;
      lsDenied: fAccessInfo.Reason := darDenied;
      lsClosed: fAccessInfo.Reason := darClosed;
      lsUnsupported,lsAgain,lsSuspended: fAccessInfo.Reason := darUnavailable;
    else fAccessInfo.Reason := darNativeError;
    end;
    fAccessInfo.Status := Result;
    fAccessInfo.CheckedAt := T;
    ObserveTiming(fMetrics.GuardTime, GetTickCount64 - T);
  end;
end;

function TLdSharing.AccessAllowed: Boolean;
var
  Reason: string;
begin
  Result := (Status in [lssStarting,lssRunning,lssPaused]) and
    (fRevocation <> nil) and not fRevocation.Revoked(Reason);
  if not Result then Exit;
  if not fInStep then Exit(PollAccess = lsOk);
  // Only test the latch and the current publication. Never dispatch another RPC.
  Result := fAuthorized and ((fPoll = nil) or fPoll.IsCurrent);
end;

procedure TLdSharing.SuspendDesktop;
begin
  if Status = lssSuspended then Exit;
  fWasPaused := Status = lssPaused;
  fAuthorized := False;
  fReleasePending := fControlID <> 0;
  SetStatus(lssSuspended);
  Inc(fMetrics.Suspensions);
  Invalidate('temporary desktop interruption');
  fSourceLayout := Default(TLdDisplayLayout);
end;

procedure TLdSharing.AdjustRate(NowMs: QWord);
var
  P: TLdSharePeer;
  Old: Integer;
  Delay, Best: QWord;
begin
  if not fOptions.Adaptive or (NowMs < fAdaptAt) then Exit;
  fAdaptAt := NowMs + 1000;
  Best := High(QWord);
  // A slow observer must not dictate the common rate to all other peers.
  for P in fPeers do
    if P.Accepted and not P.Dead and (P.FeedbackAt <> 0) and
       (P.WaitingAck or (NowMs-P.FeedbackAt <= 1000)) then
    begin
      Delay := P.FeedbackMs;
      if P.WaitingAck and (NowMs >= P.TransferAt) and (NowMs-P.TransferAt > Delay) then
        Delay := NowMs-P.TransferAt;
      if Delay < Best then Best := Delay;
    end;
  if Best = High(QWord) then Exit;
  Old := fEffectiveFPS;
  if Best * fEffectiveFPS > 1250 then
    fEffectiveFPS := Max(Min(5, fOptions.FPS), fEffectiveFPS * 3 div 4)
  else if Best * fEffectiveFPS < 850 then
    fEffectiveFPS := Min(fOptions.FPS, fEffectiveFPS + 2);
  if Old <> fEffectiveFPS then Inc(fMetrics.AdaptiveChanges);
end;

function TLdSharing.WorkerMetrics: TLdDesktopWorkerStats;
var
  W: ILdDesktopWorkerMetrics;
begin
  CheckOwnerOperation;
  Result := Default(TLdDesktopWorkerStats);
  if Supports(fSource, ILdDesktopWorkerMetrics, W) then Result := W.WorkerStats;
end;

function TLdSharing.TileMetrics: TLdTileCacheStats;
begin
  CheckOwnerOperation;
  Result := Default(TLdTileCacheStats);
  if fCache <> nil then Result := fCache.Stats;
end;

function TLdSharing.StreamInfo: TLdStreamInfo;
begin
  Result := Default(TLdStreamInfo);
  Result.Available := Status in [lssRunning,lssPaused,lssSuspended];
  Result.Adaptive := fOptions.Adaptive;
  Result.Delta := fOptions.EnableDelta;
  Result.IncludeCursor := fOptions.IncludeCursor;
  Result.SeparateCursor := SeparateCursorActive;
  Result.FPS := fOptions.FPS;
  Result.EffectiveFPS := fEffectiveFPS;
  Result.Quality := fOptions.Quality;
  Result.JpegThreads := Max(1,fOptions.JpegThreads);
  Result.TileSize := fOptions.TileSize;
end;

function TLdSharing.SeparateCursorActive: Boolean;
begin
  Result := fOptions.SeparateCursor and fOptions.IncludeCursor and
    (fServices.Cursor <> nil) and (fSource <> nil) and
    not (capCursorEmbedded in fSource.Capabilities);
end;

// Keep the hotspot inside the selected display. Never send the position
// or shape of a cursor that belongs to a different display.
function ProjectCursor(const Value: TLdCursor; SourceW, SourceH: Integer;
  const Area: TLdRect; const Dest: TLdFrameInfo): TLdCursor;
var
  X, Y, W, H, SX, SY: Integer;
begin
  Result := Default(TLdCursor);
  if not ValidCursor(Value) then Exit;
  Result.VisibilityKnown := Value.VisibilityKnown;
  if not Value.Visible then Exit;
  X := (Int64(Value.X)*(SourceW-1)+32767) div 65535 - Area.X;
  Y := (Int64(Value.Y)*(SourceH-1)+32767) div 65535 - Area.Y;
  if (X < 0) or (Y < 0) or (X >= Area.W) or (Y >= Area.H) then Exit;
  Result := Value;
  Result.X := Int64(X)*65535 div Max(1,Area.W-1);
  Result.Y := Int64(Y)*65535 div Max(1,Area.H-1);
  W := Max(1,(Value.Width*Dest.Width + Area.W div 2) div Area.W);
  H := Max(1,(Value.Height*Dest.Height + Area.H div 2) div Area.H);
  if (W = Value.Width) and (H = Value.Height) then Exit;
  Result.Width := W;
  Result.Height := H;
  Result.HotX := Value.HotX*W div Value.Width;
  Result.HotY := Value.HotY*H div Value.Height;
  Result.PremultipliedBGRA := '';
  SetLength(Result.PremultipliedBGRA,W*H*4);
  for Y := 0 to H-1 do
  begin
    SY := Y*Value.Height div H;
    for X := 0 to W-1 do
    begin
      SX := X*Value.Width div W;
      Move(Value.PremultipliedBGRA[1+4*(SY*Value.Width+SX)],
        Result.PremultipliedBGRA[1+4*(Y*W+X)],4);
    end;
  end;
end;

procedure TLdSharing.UpdateCursor(const Value: TLdCursor);
var
  C: TLdCursor;
begin
  C := ProjectCursor(Value,fSourceW,fSourceH,fArea,fFrame.Info);
  if (fCursorSerial <> 0) and (C.Visible = fCursor.Visible) and
    (C.VisibilityKnown = fCursor.VisibilityKnown) and
    (C.X = fCursor.X) and (C.Y = fCursor.Y) and
    (C.ShapeRevision = fCursor.ShapeRevision) and
    (C.Width = fCursor.Width) and (C.Height = fCursor.Height) and
    (C.HotX = fCursor.HotX) and (C.HotY = fCursor.HotY) and
    (C.PremultipliedBGRA = fCursor.PremultipliedBGRA) then Exit;
  fCursor := C;
  Inc(fCursorSerial);
end;

procedure TLdSharing.PublishCursor(P: TLdSharePeer);
var
  Body: RawByteString;
  S: TLdStatus;
  Oversize: Boolean;
begin
  if (P.CursorSerial = fCursorSerial) or (P.Base = 0) or
     (P.LayoutEpoch <> fEpoch) or not SeparateCursorActive then Exit;
  if (P.CursorSerial <> 0) and fCursor.Visible and P.LastCursor.Visible and
     (fCursor.ShapeRevision = P.LastCursor.ShapeRevision) and
     (fCursor.Width = P.LastCursor.Width) and (fCursor.Height = P.LastCursor.Height) and
     (fCursor.HotX = P.LastCursor.HotX) and (fCursor.HotY = P.LastCursor.HotY) and
     (fCursor.PremultipliedBGRA = P.LastCursor.PremultipliedBGRA) then
    Body := #1 + PackAck(QWord(fCursor.X) or (QWord(fCursor.Y) shl 16))
  else
    Body := #0 + PackCursor(fCursor);
  // A small transport must still be able to carry the session.
  Oversize := Length(Body)+8 > P.Transport.MaxMessage;
  if Oversize then Body := #0 + PackCursor(Default(TLdCursor));
  S := Send(P,mkCursor,Body);
  if S = lsOk then
  begin
    P.CursorSerial := fCursorSerial;
    if Oversize then P.LastCursor := Default(TLdCursor) else P.LastCursor := fCursor;
    Inc(fMetrics.CursorMessages);
  end
  else if not (S in [lsAgain,lsFull]) then P.Dead := True;
end;

function TLdSharing.IndexOf(ID: QWord): Integer;
begin
  for Result := 0 to High(fPeers) do
    if fPeers[Result].ID = ID then
      Exit;
  Result := -1;
end;

function TLdSharing.Log(P: TLdSharePeer; const EventName, Actor, Detail, Outcome: string): Boolean;
var
  MetricStarted: QWord;
begin
  MetricStarted := GetTickCount64;
  try
    Result := (P.Audit <> nil) and P.Audit.Append(EventName, Actor, Detail, Outcome);
    if not Result then
    begin
      fLastError := 'Local audit write failed';
      P.Dead := True;
      if P.Transport <> nil then
        AbortTransport(P.Transport);
    end;
  finally
    ObserveTiming(fMetrics.AuditTime, GetTickCount64 - MetricStarted);
  end;
end;

function TLdSharing.Send(P: TLdSharePeer; Kind: TLdMessageKind; const Data: RawByteString): TLdStatus;
var
  MetricStarted: QWord;
  Wire: RawByteString;
begin
  MetricStarted := GetTickCount64;
  try
    if P.Dead then
      Exit(lsClosed);
    Wire := fProtocol.Pack(Kind, Data);
    if (Wire = '') or (Length(Wire) > P.Transport.MaxMessage) then
      Exit(lsInvalid);
    if (Kind in [mkVideoFragment,mkCursor,mkDisplayLayout]) and not AccessAllowed then
      Exit(lsAgain);
    if (Kind = mkClipboardReply) and (Length(Data) > 1) and not AccessAllowed then
      Wire := fProtocol.Pack(mkClipboardReply, AnsiChar(Ord(lsDenied)));
    Result := P.Transport.Send(Wire);
    if Result = lsOk then
    begin
      Inc(fMetrics.SentBytes, Length(Wire));
      Inc(P.Metrics.SentBytes, Length(Wire));
      if Kind = mkVideoFragment then
      begin
        Inc(fMetrics.FragmentsSent);
        Inc(P.Metrics.FragmentsSent);
      end;
    end
    else if Result in [lsAgain, lsFull] then
    begin
      Inc(fMetrics.SendRetries);
      Inc(P.Metrics.SendRetries);
    end;
  finally
    ObserveTiming(fMetrics.SendTime, GetTickCount64 - MetricStarted);
  end;
end;

function TLdSharing.ReleaseControl(const Reason: string): Boolean;
var
  I: Integer;
begin
  Result := True;
  I := IndexOf(fControlID);
  fControlID := 0;
  if I >= 0 then
  begin
    try
      Log(fPeers[I], 'control.released', 'local', Reason, 'revoked');
    finally
      fPeers[I].Permissions := fPeers[I].Permissions - [lpMouse,lpKeyboard];
      fPeers[I].Requested := False;
      if (fServices.Input <> nil) and not fReleasePending then
        try
          fServices.Input.ReleaseAll;
        except
          fLastError := 'Native input release failed';
          fPeers[I].Dead := True;
          Result := False;
        end;
    end;
    if not fPeers[I].Dead and ((Send(fPeers[I], mkControlState, #0) <> lsOk) or
      (Send(fPeers[I], mkAccepted, AnsiChar(PermissionBits(fPeers[I].Permissions))) <> lsOk)) then
      fPeers[I].Dead := True;
  end;
end;

procedure TLdSharing.ResetPeerInput(P: TLdSharePeer);
var
  Recovery: ILdInputRecovery;
begin
  if fControlID <> P.ID then
    Exit;
  if not Log(P, 'input.reset', 'remote', 'keys/buttons', 'requested') then
  begin
    ReleaseControl('audit failure');
    Exit;
  end;
  try
    if (fServices.Input = nil) or not AccessAllowed then
      raise ELazDesk.Create('Input reset unavailable');
    fServices.Input.ReleaseAll;
    if Supports(fServices.Input, ILdInputRecovery, Recovery) then
      Require(Recovery.RetryRelease, 'Release input');
    if not Log(P, 'input.reset', 'remote', 'keys/buttons', 'released') then
      ReleaseControl('audit failure');
  except
    Log(P, 'input.reset', 'remote', 'keys/buttons', 'failed');
    ReleaseControl('native input reset failed');
    P.Dead := True;
  end;
end;

procedure TLdSharing.RemoveAt(Index: Integer; const Reason: string);
var
  P: TLdSharePeer;
  I: Integer;
begin
  P := fPeers[Index];
  P.Dead := True;
  try
    try
      try
        AbortTransport(P.Transport);
      finally
        if fControlID = P.ID then
          ReleaseControl(Reason);
        Log(P, 'session.end', 'local', Reason, 'closed');
      end;
    finally
      P.Connection.Close;
    end;
  finally
    for I := Index to High(fPeers) - 1 do
      fPeers[I] := fPeers[I + 1];
    SetLength(fPeers, Length(fPeers) - 1);
    P.Free;
  end;
end;

procedure TLdSharing.StopInternal(const Reason: string; FinalStatus: TLdSharingStatus);
var
  I: Integer;
  procedure ShutdownFailed(const Detail: string);
  begin
    if (FinalStatus = lssFailed) and (fLastError <> '') then
      fLastError := fLastError + '; ' + Detail
    else
      fLastError := Detail;
    FinalStatus := lssFailed;
  end;
begin
  if Status in [lssStopping, lssStopped, lssRevoked, lssFailed] then
    Exit;
  SetStatus(lssStopping);
  try
    try
      if fRevocation <> nil then
        fRevocation.Revoke(Reason);
    except
      ShutdownFailed('Revocation signal failed');
    end;
    for I := 0 to High(fPeers) do
      fPeers[I].Dead := True;
    // Abort every buffered transport before any joining close or renderer callback.
    for I := 0 to High(fPeers) do
      try
        AbortTransport(fPeers[I].Transport);
      except
        ShutdownFailed('Transport abort failed');
      end;
    try
      if not ReleaseControl(Reason) then
        ShutdownFailed('Native input release failed');
    except
      ShutdownFailed('Control release failed');
    end;
    while Length(fPeers) <> 0 do
      try
        RemoveAt(High(fPeers), Reason);
      except
        ShutdownFailed('Peer shutdown failed');
      end;
    try
      ClearFrameSink(fPreview);
      fPreview := nil;
      fFrame := Default(TLdFrame);
      fTiles := Default(TLdTileSnapshot);
      fFull := '';
      fLayout := Default(TLdDisplayLayout);
      fSourceLayout := Default(TLdDisplayLayout);
      FreeAndNil(fCache);
      fEncoder := nil;
      fServices.Input := nil;
      fServices.Cursor := nil;
      fServices.Clipboard := nil;
      fPoll := nil;
      fGuard := nil;
      fRevision := nil;
    finally
      try
        if fSource <> nil then
          fSource.Close
        else if fServices.Capture <> nil then
          fServices.Capture.Close;
      finally
        fSource := nil;
        fServices.Capture := nil;
      end;
    end;
  except
    on E: Exception do
      ShutdownFailed('Sharing shutdown failed: ' + E.ClassName)
    else
      ShutdownFailed('Sharing shutdown failed');
  end;
  SetStatus(FinalStatus);
end;

procedure TLdSharing.Stop;
begin
  CheckOwnerOperation;
  StopInternal('local stop', lssStopped);
end;

procedure TLdSharing.Invalidate(const Reason: string);
var
  P: TLdSharePeer;
begin
  Inc(fEpoch);
  fLastDamageBase := 0;
  fPreviousOverlay := Default(TLdRect);
  fCursorSerial := 0;
  fCursor := Default(TLdCursor);
  ReleaseControl(Reason);
  ClearFrameSink(fPreview);
  fFrame := Default(TLdFrame);
  fTiles := Default(TLdTileSnapshot);
  fFull := '';
  if fCache <> nil then
    fCache.Reset;
  fNextCapture := 0;
  fNextPreview := 0;
  for P in fPeers do
  begin
    if P.Transfer.Sequence > P.Cancelled then
      P.Cancelled := P.Transfer.Sequence;
    P.Transfer := Default(TLdVideoTransfer);
    P.WaitingAck := False;
    P.Base := 0;
    P.FeedbackAt := 0;
    P.CursorSerial := 0;
    P.LastCursor := Default(TLdCursor);
    P.Requested := False;
    P.LastFull := 0;
    Log(P, 'desktop.change', 'local', Reason + '; monitor=' + IntToStr(fOptions.Monitor), 'invalidated');
  end;
end;

procedure TLdSharing.Configure(const Options: TLdOptions);
var
  Changed: Boolean;
begin
  CheckConfigurable;
  fBusy := True;
  try
    if not ValidOptions(Options) then
      raise ELazDesk.Create('Invalid sharing options');
    if (Status <> lssCreated) and ((Options.Backend <> fOptions.Backend) or
      (Options.IncludeCursor <> fOptions.IncludeCursor) or
      (Options.SeparateCursor <> fOptions.SeparateCursor) or
      (Options.AllowControl <> fOptions.AllowControl) or
      (Options.AllowUnprotected <> fOptions.AllowUnprotected) or
      (Options.TileSize <> fOptions.TileSize)) then
      raise ELazDesk.Create('Backend, cursor, native control, transport policy and tile size are initial-only');
    Changed := (Options.Monitor <> fOptions.Monitor) or
      (Options.MaxWidth <> fOptions.MaxWidth) or (Options.MaxHeight <> fOptions.MaxHeight) or
      (Options.Quality <> fOptions.Quality) or (Options.EnableDelta <> fOptions.EnableDelta);
    if (Status <> lssCreated) and ((Options.Quality <> fOptions.Quality) or
        (Options.JpegThreads <> fOptions.JpegThreads)) then
      fEncoder := CreateJpegEncoder(Options.Quality, Max(1, Options.JpegThreads));
    if (Options.Adaptive <> fOptions.Adaptive) or (Options.FPS <> fOptions.FPS) then
    begin
      fEffectiveFPS := Options.FPS;
      fAdaptAt := 0;
    end;
    fOptions := Options;
    if Changed and (Status <> lssCreated) then
      Invalidate('local video configuration changed');
  finally
    fBusy := False;
  end;
end;

function TLdSharing.GetMonitor: Integer;
begin
  Result := fOptions.Monitor;
end;

function TLdSharing.GetFPS: Integer;
begin
  Result := fOptions.FPS;
end;

function TLdSharing.GetQuality: Integer;
begin
  Result := fOptions.Quality;
end;

procedure TLdSharing.SetMonitor(Value: Integer);
var O: TLdOptions;
begin
  O := fOptions;
  O.Monitor := Value;
  Configure(O);
end;

procedure TLdSharing.SetFPS(Value: Integer);
var O: TLdOptions;
begin
  O := fOptions;
  O.FPS := Value;
  Configure(O);
end;

procedure TLdSharing.SetQuality(Value: Integer);
var O: TLdOptions;
begin
  O := fOptions;
  O.Quality := Value;
  Configure(O);
end;

procedure TLdSharing.SetPreview(const Sink: ILdFrameSink);
var
  Clearable: ILdFrameClearSink;
begin
  CheckConfigurable;
  fBusy := True;
  try
    if (Sink <> nil) and not Supports(Sink, ILdFrameClearSink, Clearable) then
      raise ELazDesk.Create('Preview sink must support clearing');
    ClearFrameSink(fPreview);
    fPreview := Sink;
    fPreviewIndependent := False;
    fNextPreview := 0;
  finally
    fBusy := False;
  end;
end;

procedure TLdSharing.SetPreview(const Sink: ILdFrameSink; DisplayIndex, MaxWidth, MaxHeight, FrameRate: Integer);
begin
  if (DisplayIndex < -1) or (DisplayIndex > LDMaxDisplays) or (MaxWidth < 0) or (MaxHeight < 0) or
    (MaxWidth > LDMaxSide) or (MaxHeight > LDMaxSide) or not (FrameRate in [1..60]) then
    raise ELazDesk.Create('Invalid preview options');
  SetPreview(Sink);
  fPreviewIndependent := True;
  fPreviewMonitor := DisplayIndex;
  fPreviewW := MaxWidth;
  fPreviewH := MaxHeight;
  fPreviewFPS := FrameRate;
end;

function TLdSharing.Displays: TLdDisplays;
begin
  Result := Copy(fSourceLayout.Items);
end;

function TLdSharing.GetClientCount: Integer;
begin
  Result := Length(fPeers);
end;

function TLdSharing.AddPeer(const Transport: ILdTransport; const Token: RawByteString;
  const Identity: string): QWord;
var
  P: TLdSharePeer;
begin
  CheckOwnerOperation;
  for P in fPeers do
    if P.Transport = Transport then
      raise ELazDesk.Create('Transport already attached');
  Result := AddPeer(OwnTransport(Transport), Token, Identity);
end;

function TLdSharing.AddPeer(const Connection: ILdConnection; const Token: RawByteString;
  const Identity: string): QWord;
var
  P, Existing: TLdSharePeer;
  T: ILdTransport;
begin
  CheckOwnerOperation;
  fBusy := True;
  try
    if not (Status in [lssRunning, lssPaused]) or not AccessAllowed or (Length(fPeers) >= MaxPeers) then
      raise ELazDesk.Create('Sharing unavailable or full');
    if (Connection = nil) or not Connection.Connected then
      raise ELazDesk.Create('Missing connected channel');
    T := Connection.Transport;
    for Existing in fPeers do
      if (Existing.Connection = Connection) or (Existing.Transport = T) then
        raise ELazDesk.Create('Connection already attached');
    if not ChannelAllowed(T, fOptions.AllowUnprotected) or (T.MaxMessage < 1024) then
      raise ELazDesk.Create('Protected transport required');
    P := TLdSharePeer.Create;
    try
      P.Auth := CreateTokenAuthenticator(Token, [lpView]);
      P.Identity := Identity;
      P.Audit := TLdAuditLog.Create(fAuditDirectory, Identity);
      if (T.Security = csUnprotected) and
        not Log(P, 'transport.unprotected', 'local', 'explicit test mode; no TLS', 'allowed') then
        raise ELazDesk.Create('Cannot journal transport policy');
      if not Log(P, 'permission.granted', 'local', 'view', 'consented') then
        raise ELazDesk.Create('Cannot journal consent');
      P.Permissions := [lpView];
      P.Connection := Connection;
      P.Transport := T;
      P.Started := GetTickCount64;
      P.LastSeen := P.Started;
      Inc(fPeerID);
      P.ID := fPeerID;
      SetLength(fPeers, Length(fPeers) + 1);
      fPeers[High(fPeers)] := P;
      Result := P.ID;
    except
      P.Free;
      raise;
    end;
  finally
    fBusy := False;
  end;
end;

procedure TLdSharing.RemovePeer(ID: QWord);
var I: Integer;
begin
  CheckOwnerOperation;
  fBusy := True;
  try
    I := IndexOf(ID);
    if I >= 0 then
      RemoveAt(I, 'local disconnect');
  finally
    fBusy := False;
  end;
end;

procedure TLdSharing.SetPermissions(ID: QWord; Permissions: TLdPermissions);
var
  I: Integer;
  P: TLdSharePeer;
begin
  CheckOwnerOperation;
  fBusy := True;
  try
    I := IndexOf(ID);
    if I < 0 then
      raise ELazDesk.Create('Unknown peer');
    P := fPeers[I];
    if not (lpView in Permissions) then
    begin
      RemoveAt(I, 'view consent withdrawn');
      Exit;
    end;
    if not fOptions.AllowControl or (fServices.Input = nil) then
      Permissions := Permissions - [lpMouse, lpKeyboard];
    if fControlID <> ID then
      Permissions := Permissions - [lpMouse, lpKeyboard];
    if fServices.Clipboard = nil then
      Permissions := Permissions - [lpClipboardRead, lpClipboardWrite];
    if not Log(P, 'permission.changed', 'local', IntToStr(PermissionBits(Permissions)), 'consented') then
      Exit;
    if (fControlID = ID) and ([lpMouse, lpKeyboard] * Permissions <> [lpMouse, lpKeyboard]) then
      ReleaseControl('permissions changed');
    P.Permissions := Permissions;
    if P.Accepted and (Send(P, mkAccepted, AnsiChar(PermissionBits(Permissions))) <> lsOk) then
      P.Dead := True;
  finally
    fBusy := False;
  end;
end;

procedure TLdSharing.GrantControl(ID: QWord; Enable: Boolean);
var
  I: Integer;
  P: TLdSharePeer;
begin
  CheckOwnerOperation;
  fBusy := True;
  try
    I := IndexOf(ID);
    if I < 0 then
      raise ELazDesk.Create('Unknown peer');
    P := fPeers[I];
    if not Enable then
    begin
      P.Requested := False;
      Log(P, 'control.consent', 'local', 'keyboard/mouse', 'denied');
      if fControlID = ID then
        ReleaseControl('local withdrawal')
      else if Send(P, mkControlState, #0) <> lsOk then
        P.Dead := True;
      Exit;
    end;
    if P.Dead or not P.Accepted or not P.Requested or (P.Base = 0) or (P.Epoch <> fEpoch) or (Status <> lssRunning) or not fOptions.AllowControl or
      (fServices.Input = nil) or not AccessAllowed then
      raise ELazDesk.Create('No eligible control request');
    ReleaseControl('control transferred');
    if not Log(P, 'control.consent', 'local', 'whole native session keyboard/mouse', 'granted') then
      Exit;
    P.Permissions := P.Permissions + [lpKeyboard, lpMouse];
    P.Requested := False;
    fControlID := ID;
    if (Send(P, mkAccepted, AnsiChar(PermissionBits(P.Permissions))) <> lsOk) or
      (Send(P, mkControlState, #1) <> lsOk) then
      P.Dead := True;
  finally
    fBusy := False;
  end;
end;

function TLdSharing.Peers: TLdPeers;
var I: Integer;
begin
  SetLength(Result, Length(fPeers));
  for I := 0 to High(fPeers) do
  begin
    Result[I].ID := fPeers[I].ID;
    Result[I].Metrics := fPeers[I].Metrics;
    Result[I].Epoch := fPeers[I].Epoch;
    Result[I].LastSeen := fPeers[I].LastSeen;
    Result[I].LastAckSequence := fPeers[I].Base;
    Result[I].InFlightBytes := fPeers[I].Transfer.Sent-fPeers[I].Transfer.Acked;
    Result[I].WaitingAck := fPeers[I].WaitingAck;
    Result[I].Identity := fPeers[I].Identity;
    Result[I].AuditFile := fPeers[I].Audit.FileName;
    Result[I].Authenticated := fPeers[I].Accepted;
    Result[I].ControlRequested := fPeers[I].Requested;
    Result[I].ControlEnabled := fControlID = fPeers[I].ID;
    Result[I].Permissions := fPeers[I].Permissions;
  end;
end;

procedure TLdSharing.Pause;
begin
  CheckOwnerOperation;
  if Status = lssPaused then Exit;
  if Status <> lssRunning then
    raise ELazDesk.Create('Pause requires a running sharing');
  fBusy := True;
  try
    SetStatus(lssPaused);
    try
      Invalidate('local pause');
    except
      on E: Exception do
      begin
        fLastError := 'Sharing pause failed: ' + E.ClassName;
        StopInternal('pause failed', lssFailed);
        raise;
      end;
    end;
  finally
    fBusy := False;
  end;
end;

procedure TLdSharing.Resume;
begin
  CheckOwnerOperation;
  if Status = lssRunning then Exit;
  if Status <> lssPaused then
    raise ELazDesk.Create('Resume requires a paused sharing');
  fBusy := True;
  try
    try
      Invalidate('local resume');
      SetStatus(lssRunning);
    except
      on E: Exception do
      begin
        fLastError := 'Sharing resume failed: ' + E.ClassName;
        StopInternal('resume failed', lssFailed);
        raise;
      end;
    end;
  finally
    fBusy := False;
  end;
end;

procedure TLdSharing.Handle(P: TLdSharePeer; const Msg: TLdMessage);
var
  Allowed: TLdPermissions;
  Seq: QWord;
  E: TLdInputEvent;
  Events: TLdInputEvents;
  Keys: TLdShortcutKeys;
  I: Integer;
  S: TLdStatus;
  Detail, Kind: string;
  Text: RawByteString;
  function CanInput: Boolean;
  begin
    Result := not P.Dead and (Status = lssRunning) and (fControlID = P.ID) and (fServices.Input <> nil) and
      (P.Epoch = fEpoch) and (P.Base <> 0) and (Length(Msg.Data) >= 8) and
      (Get64(Msg.Data, 1) = P.Base) and AccessAllowed and
      ((fRevision = nil) or (fRevision.Revision = fNativeRevision));
  end;
  function InjectOne(const Value: TLdInputEvent): Boolean;
  var V: TLdInputEvent;
    StageAt: QWord;
  begin
    Result := False;
    V := Value;
    case V.Kind of
      ikMove: begin Kind := 'mouse.move'; Detail := Format('%d,%d',[V.X,V.Y]); end;
      ikButton: begin Kind := 'mouse.button'; Detail := Format('%d,%d button=%d down=%d',[V.X,V.Y,V.Code,Ord(V.Down)]); end;
      ikWheel: begin Kind := 'mouse.wheel'; Detail := Format('axis=%d steps=%d',[V.Code,V.Wheel]); end;
      ikKey: begin Kind := 'keyboard.key'; Detail := 'down=' + IntToStr(Ord(V.Down)); end;
      ikText: begin Kind := 'keyboard.text'; Detail := 'characters=1'; end;
    end;
    if not CanInput or ((V.Kind in [ikMove,ikButton,ikWheel]) and not (lpMouse in P.Permissions)) or
      ((V.Kind in [ikKey,ikText]) and not (lpKeyboard in P.Permissions)) then
    begin
      Log(P, Kind, 'remote', Detail, 'denied');
      Exit;
    end;
    if not Log(P, Kind, 'remote', Detail, 'requested') then
      Exit;
    if V.Kind in [ikMove,ikButton] then
      MapPosition(fArea, fSourceW, fSourceH, fLayout.Width, fLayout.Height, V.X, V.Y);
    if not CanInput then
      S := lsDenied
    else
    begin
      StageAt := GetTickCount64;
      try
        S := fServices.Input.Inject(V);
      finally
        ObserveTiming(fMetrics.InputTime, GetTickCount64 - StageAt);
      end;
    end;
    if S = lsOk then
      Result := Log(P, Kind, 'remote', Detail, 'injected')
    else
    begin
      Log(P, Kind, 'remote', Detail, StatusText(S));
      ReleaseControl('native input failure');
    end;
  end;
begin
  if not P.Accepted then
  begin
    if (Msg.Kind <> mkHello) or not P.Auth.Authenticate(Msg.Data, Allowed) then
    begin
      Log(P, 'authentication', 'remote', '', 'denied');
      P.Dead := True;
      Exit;
    end;
    P.Auth := nil;
    P.Accepted := Log(P, 'authentication', 'remote', '', 'accepted');
    if P.Accepted then P.Accepted := Log(P, 'desktop.selection', 'local', 'monitor=' + IntToStr(fOptions.Monitor), 'authorized');
    if not P.Accepted or (Send(P, mkAccepted, AnsiChar(PermissionBits(P.Permissions))) <> lsOk) then
      P.Dead := True;
    Exit;
  end;
  case Msg.Kind of
    mkHeartbeat: if Msg.Data <> '' then P.Dead := True;
    mkClose: P.Dead := True;
    mkControlRequest:
      begin
        if (Length(Msg.Data) <> 1) or not (Msg.Data[1] in [#0,#1]) then
          P.Dead := True
        else if Msg.Data[1] = #0 then
        begin
          P.Requested := False;
          Log(P, 'control.request', 'remote', 'release', 'received');
          if fControlID = P.ID then
            ReleaseControl('remote release');
        end
        else if fOptions.AllowControl and (fServices.Input <> nil) and (Status = lssRunning) then
        begin
          P.Requested := Log(P, 'control.request', 'remote', 'keyboard/mouse', 'pending local consent');
          if Send(P, mkControlState, #2) <> lsOk then P.Dead := True;
        end
        else
        begin
          Log(P, 'control.request', 'remote', '', 'denied');
          if Send(P, mkControlState, #0) <> lsOk then P.Dead := True;
        end;
      end;
    mkVideoProgress:
      begin
        if Length(Msg.Data) <> 12 then P.Dead := True
        else if Get64(Msg.Data, 1) > P.Cancelled then
          if not AcceptVideoProgress(P.Transfer, Msg.Data) then P.Dead := True;
      end;
    mkFrameAck, mkFrameNack:
      begin
        if not UnpackAck(Msg.Data, Seq) then P.Dead := True
        else if Seq > P.Cancelled then
          if not P.WaitingAck or (Seq <> P.Transfer.Sequence) or not VideoTransferComplete(P.Transfer) then
            P.Dead := True
          else
          begin
            ObserveTiming(fMetrics.AckTime, GetTickCount64 - P.MetricTransferAt);
            ObserveTiming(P.Metrics.AckTime, fMetrics.AckTime.LastMs);
            P.FeedbackAt := GetTickCount64;
            P.FeedbackMs := fMetrics.AckTime.LastMs;
            if Msg.Kind = mkFrameAck then
            begin
              Inc(fMetrics.AckedFrames);
              Inc(P.Metrics.AckedFrames);
            end
            else
            begin
              Inc(fMetrics.NackedFrames);
              Inc(P.Metrics.NackedFrames);
            end;
            if Msg.Kind = mkFrameAck then P.Base := Seq else P.Base := 0;
            P.Transfer := Default(TLdVideoTransfer);
            P.WaitingAck := False;
          end;
      end;
    mkInput:
      if (Length(Msg.Data) < 8) or not lazdesk.serialization.UnpackInput(Copy(Msg.Data,9,MaxInt), E) then
        P.Dead := True
      else
        InjectOne(E);
    mkResetInput:
      if Msg.Data <> '' then
        P.Dead := True
      else
        ResetPeerInput(P);
    mkTextRequest, mkShortcutRequest:
      begin
        if Length(Msg.Data) < 8 then begin P.Dead := True; Exit; end;
        Text := Copy(Msg.Data,9,MaxInt);
        if Msg.Kind = mkTextRequest then
        begin
          if not DecodeInputText(Text, Events) then begin P.Dead := True; Exit; end;
          Detail := 'characters=' + IntToStr(Length(Events));
          Kind := 'keyboard.text_commit';
        end
        else
        begin
          if not UnpackShortcutKeys(Text, Keys) or not BuildShortcut(Keys, Events) then
            begin P.Dead := True; Exit; end;
          Detail := 'explicit shortcut keys=' + IntToStr(Length(Keys));
          Kind := 'keyboard.shortcut';
        end;
        if not Log(P, Kind, 'remote', Detail, 'requested') then Exit;
        I := 0;
        while (I < Length(Events)) and not P.Dead do
        begin
          if not InjectOne(Events[I]) then Break;
          Inc(I);
        end;
        if Msg.Kind = mkTextRequest then Kind := 'keyboard.text_commit' else Kind := 'keyboard.shortcut';
        Log(P, Kind, 'remote', IntToStr(I) + '/' + IntToStr(Length(Events)), 'completed prefix');
      end;
    mkClipboardRead, mkClipboardWrite:
      begin
        if Msg.Kind = mkClipboardRead then Kind := 'clipboard.read' else Kind := 'clipboard.write';
        Text := '';
        S := lsDenied;
        if (Status = lssRunning) and (fServices.Clipboard <> nil) and AccessAllowed and
          (((Msg.Kind = mkClipboardRead) and (Msg.Data = '') and (lpClipboardRead in P.Permissions)) or
           ((Msg.Kind = mkClipboardWrite) and (lpClipboardWrite in P.Permissions) and ValidText(Msg.Data))) then
        begin
          if not Log(P, Kind, 'remote', 'bytes=' + IntToStr(Length(Msg.Data)), 'requested') then Exit;
          fServices.Clipboard.Pump;
          if AccessAllowed and not P.Dead then
            if Msg.Kind = mkClipboardRead then S := fServices.Clipboard.ReadText(Text)
            else S := fServices.Clipboard.WriteText(Msg.Data);
          if (S <> lsOk) or not ValidText(Text) then Text := '';
        end;
        if Msg.Kind = mkClipboardWrite then Detail := 'bytes=' + IntToStr(Length(Msg.Data))
        else Detail := 'bytes=' + IntToStr(Length(Text));
        if Log(P, Kind, 'remote', Detail, StatusText(S)) then
          if Send(P, mkClipboardReply, AnsiChar(Ord(S)) + Text) <> lsOk then P.Dead := True;
      end;
  else
    P.Dead := True;
  end;
end;

procedure TLdSharing.ReadPeer(P: TLdSharePeer);
var
  MetricStarted: QWord;
  I: Integer;
  Wire: RawByteString;
  Msg: TLdMessage;
  S: TLdStatus;
  NowMs: QWord;
begin
  MetricStarted := GetTickCount64;
  try
    NowMs := GetTickCount64;
    if P.Dead or not P.Connection.Connected or not ChannelAllowed(P.Transport, fOptions.AllowUnprotected) or
      (not P.Accepted and (NowMs-P.Started > AuthTimeout)) or
      (NowMs-P.LastSeen > PeerTimeout) or (P.WaitingAck and (NowMs-P.TransferAt > FrameTimeout)) then
    begin
      P.Dead := True;
      Exit;
    end;
    for I := 1 to MaxMessagesPerStep do
    begin
      S := P.Transport.Receive(Wire);
      if S = lsAgain then Break;
      if (S <> lsOk) or (Length(Wire) > 65536 + 32) or not fProtocol.Unpack(Wire, Msg) then
      begin
        P.Dead := True;
        Break;
      end;
      P.LastSeen := NowMs;
      Handle(P, Msg);
      if P.Dead then Break;
    end;
    if not P.Dead and P.Accepted and (NowMs-P.LastPing >= PingInterval) then
    begin
      P.LastPing := NowMs;
      if Send(P, mkHeartbeat, '') <> lsOk then P.Dead := True;
    end;
  finally
    ObserveTiming(fMetrics.ReadTime, GetTickCount64 - MetricStarted);
  end;
end;

procedure TLdSharing.FlushPeer(P: TLdSharePeer);
var
  MetricStarted: QWord;
  Body: RawByteString;
  Offset, I: Integer;
  S: TLdStatus;
begin
  MetricStarted := GetTickCount64;
  try
    if P.Dead or not P.Accepted then Exit;
    if P.Epoch <> fEpoch then
    begin
      S := Send(P, mkDesktopEpoch, PackAck(fEpoch));
      if S in [lsAgain, lsFull] then Exit;
      if S <> lsOk then begin P.Dead := True; Exit; end;
      P.Epoch := fEpoch;
    end;
    if (P.StateEpoch <> fEpoch) or (P.LastState <> fStreamMessage) then
    begin
      S := Send(P,mkStreamState,fStreamMessage);
      if S in [lsAgain,lsFull] then Exit;
      if S <> lsOk then begin P.Dead := True; Exit; end;
      P.StateEpoch := fEpoch;
      P.LastState := fStreamMessage;
    end;
    if (Status <> lssRunning) or not AccessAllowed then Exit;
    PublishCursor(P);
    if ValidFrame(fFrame) and (P.LayoutEpoch <> fEpoch) then
    begin
      S := Send(P, mkDisplayLayout, lazdesk.serialization.PackDisplayLayout(fLayout));
      if S in [lsAgain, lsFull] then Exit;
      if S <> lsOk then begin P.Dead := True; Exit; end;
      P.LayoutEpoch := fEpoch;
    end;
    if not P.WaitingAck or (P.LayoutEpoch <> fEpoch) then Exit;
    for I := 1 to LDVideoWindow do
    begin
      if not AccessAllowed then Exit;
      S := NextVideoFragment(P.Transfer, Body, Offset);
      if S = lsAgain then Exit;
      if S <> lsOk then begin P.Dead := True; Exit; end;
      S := Send(P, mkVideoFragment, Body);
      if S in [lsAgain,lsFull] then Exit;
      if S <> lsOk then begin P.Dead := True; Exit; end;
      P.Transfer.Sent := Offset;
    end;
  finally
    ObserveTiming(fMetrics.FlushTime, GetTickCount64 - MetricStarted);
  end;
end;

procedure TLdSharing.SchedulePeer(P: TLdSharePeer; NowMs: QWord);
var
  MetricStarted, StageAt: QWord;
  D: TLdEncodedUpdate;
  E: TLdEncoded;
  Data, Candidate: RawByteString;
  S: TLdStatus;
  Kind: TLdMessageKind;
begin
  MetricStarted := GetTickCount64;
  try
    if P.Dead or not P.Accepted or (Status <> lssRunning) or (P.Epoch <> fEpoch) or (P.LayoutEpoch <> fEpoch) or P.WaitingAck or
      (NowMs-fCaptureAt > 1000) or not ValidFrame(fFrame) or (P.Base = fFrame.Info.Sequence) then Exit;
    S := lsFull;
    if fOptions.EnableDelta and (P.Base <> 0) and (NowMs-P.LastFull < fOptions.KeyFrameInterval) then
      S := TileDelta(fTiles, P.Base, LDMaxPayload-8, D);
    if S = lsAgain then Exit;
    // Strict wire-size comparison. The full JPEG is memoized across peers.
    if fFull = '' then
    begin
      StageAt := GetTickCount64;
      try
        Require(fEncoder.Encode(fFrame,E), 'JPEG encoding');
      finally
        ObserveTiming(fMetrics.EncodeTime, GetTickCount64 - StageAt);
      end;
      fFull := PackEncoded(E);
    end;
    Data := fFull;
    Kind := mkFrame;
    if S = lsOk then
    begin
      Candidate := PackDelta(D);
      if (Candidate <> '') and (Length(Candidate) < Length(fFull)) then
      begin
        Inc(fMetrics.DeltaBytesSaved, Length(fFull)-Length(Candidate));
        Data := Candidate;
        Kind := mkDelta;
      end
      else Inc(fMetrics.DeltaRejected);
    end;
    if (Data = '') or (Length(Data) > LDMaxVideoBody) then
      raise ELazDesk.Create('Encoded video exceeds bounded transfer size');
    if BeginVideoTransfer(Kind, fFrame.Info.Sequence, Data, P.Transport.MaxMessage, P.Transfer) <> lsOk then
    begin
      P.Dead := True;
      Exit;
    end;
    if Kind = mkFrame then P.LastFull := NowMs;
    if Kind = mkFrame then
    begin
      Inc(fMetrics.FullFrames);
      Inc(P.Metrics.FullFrames);
    end
    else
    begin
      Inc(fMetrics.DeltaFrames);
      Inc(P.Metrics.DeltaFrames);
    end;
    P.MetricTransferAt := GetTickCount64;
    P.WaitingAck := True;
    P.TransferAt := NowMs;
  finally
    ObserveTiming(fMetrics.ScheduleTime, GetTickCount64 - MetricStarted);
  end;
end;

// TransformFrame samples floor(destination * source / size). Project both
// edges with ceil and include both footprints when the cursor is painted.
function ProjectDamage(const Source: TLdFrameDamage; const Crop: TLdRect;
  const Info: TLdFrameInfo; const OldCursor, NewCursor: TLdRect;
  Base: QWord): TLdFrameDamage;
var
  N, I: Integer;
  Areas: TLdRects;
  procedure Add(const R: TLdRect);
  var
    A, D: TLdRect;
  begin
    if (R.W = 0) or not IntersectArea(R,Crop,A) then Exit;
    Dec(A.X,Crop.X);
    Dec(A.Y,Crop.Y);
    D.X := (Int64(A.X)*Info.Width+Crop.W-1) div Crop.W;
    D.Y := (Int64(A.Y)*Info.Height+Crop.H-1) div Crop.H;
    D.W := (Int64(A.X+A.W)*Info.Width+Crop.W-1) div Crop.W - D.X;
    D.H := (Int64(A.Y+A.H)*Info.Height+Crop.H-1) div Crop.H - D.Y;
    if (D.W = 0) or (D.H = 0) then Exit;
    Areas[N] := D;
    Inc(N);
  end;
begin
  Result := Default(TLdFrameDamage);
  SetLength(Areas,Length(Source.Areas)+2);
  N := 0;
  for I := 0 to High(Source.Areas) do Add(Source.Areas[I]);
  Add(OldCursor);
  Add(NewCursor);
  if N > LDMaxPatches then Exit;
  Result.BaseSequence := Base;
  if N = 0 then Result.Kind := dkUnchanged else Result.Kind := dkRegions;
  SetLength(Areas,N);
  Result.Areas := Areas;
end;

function TLdSharing.Acquire(NowMs: QWord; NeedVideo: Boolean): TLdStatus;
var
  MetricStarted, StageAt: QWord;
  Sample: TLdCaptureSample;
  F, Patch, PreviewFrame: TLdFrame;
  A, PreviewArea, CursorRect: TLdRect;
  Layout: TLdDisplayLayout;
  C: TLdCursor;
  S: TLdStatus;
  Period, PreviewMonitor, W, H, PreviewRate: Integer;
  PreviewDue, VideoDue, ReuseSelection, HasCursor, ReusePixels: Boolean;
  CursorSink: ILdCursorSink;
  Damage: TLdFrameDamage;
  PreviousSeq: QWord;
begin
  MetricStarted := GetTickCount64;
  try
    PreviewRate := fEffectiveFPS;
    if fPreviewIndependent then PreviewRate := fPreviewFPS;
    PreviewDue := (fPreview <> nil) and (NowMs >= fNextPreview);
    VideoDue := NeedVideo and (NowMs >= fNextCapture);
    if not (PreviewDue or VideoDue) then Exit(lsAgain);
    StageAt := GetTickCount64;
    try
      Result := AcquireSample(fSource, Sample, Assigned(fVerifyDesktop), @AccessAllowed);
    finally
      ObserveTiming(fMetrics.CaptureTime, GetTickCount64 - StageAt);
    end;
    if Result = lsAgain then Inc(fMetrics.CaptureAgain);
    if Result <> lsOk then Exit;
    Inc(fMetrics.CapturedFrames);
    if not AccessAllowed then Exit(lsAgain);
    if (Length(Sample.Layout.Items) = 0) and (fOptions.Monitor = 0) and
      ((fSource.Backend = 'gdi') or (fSource.Backend = 'dxgi') or (fSource.Backend = 'x11')) then Exit(lsUnsupported);
    if (fRevision <> nil) and (Sample.DesktopRevision <> fNativeRevision) then
    begin
      fNativeRevision := Sample.DesktopRevision;
      Invalidate('native desktop revision changed');
    end;
    if not fOptions.IncludeCursor and (capCursorEmbedded in fSource.Capabilities) then
      Exit(lsUnsupported);
    CursorRect := Default(TLdRect);
    C := Default(TLdCursor);
    HasCursor := fOptions.IncludeCursor and not (capCursorEmbedded in fSource.Capabilities) and
      (fServices.Cursor <> nil);
    if HasCursor then
      if Sample.CursorSampled then C := Sample.Cursor
      else HasCursor := fServices.Cursor.ReadCursor(C) = lsOk;
    if HasCursor and not SeparateCursorActive then
    begin
      S := CursorPatch(Sample.Frame,C,CursorRect,Patch);
      if S = lsOk then Require(ApplyPatch(Sample.Frame,CursorRect,Patch),'cursor overlay')
      else CursorRect := Default(TLdRect);
    end;
    if ValidDisplayLayout(fSourceLayout) and
       not SameDisplayLayout(fSourceLayout, Sample.Layout) then
      Invalidate('source display layout changed');
    fSourceLayout := Sample.Layout;
    ReuseSelection := False;
    ReusePixels := ValidFrame(fFrame) and (Sample.Damage.Kind = dkUnchanged) and
      (Sample.Damage.BaseSequence = fLastDamageBase) and ValidDamage(Sample.Damage,Sample.Frame.Info) and
      (fSourceW = Sample.Frame.Info.Width) and (fSourceH = Sample.Frame.Info.Height) and
      (fPreviousOverlay.W = 0) and (CursorRect.W = 0);
    if PreviewDue then
    begin
      PreviewMonitor := fOptions.Monitor; W := fOptions.MaxWidth; H := fOptions.MaxHeight;
      if fPreviewIndependent then begin PreviewMonitor := fPreviewMonitor; W := fPreviewW; H := fPreviewH; end;
      ReuseSelection := (PreviewMonitor = fOptions.Monitor) and
        (W = fOptions.MaxWidth) and (H = fOptions.MaxHeight);
      if ReuseSelection and ReusePixels then
      begin
        PreviewFrame := fFrame;
        PreviewFrame.Info.Sequence := Sample.Frame.Info.Sequence;
        PreviewFrame.Info.TimeMs := Sample.Frame.Info.TimeMs;
        PreviewArea := fArea;
        Layout := fLayout;
        S := lsOk;
      end
      else S := SelectFrame(Sample,PreviewMonitor,W,H,PreviewFrame,PreviewArea,Layout);
      ReuseSelection := ReuseSelection and (S = lsOk);
      if (S = lsOk) and AccessAllowed then
      begin
        StageAt := GetTickCount64;
        try
          S := fPreview.Consume(PreviewFrame);
          if (S = lsOk) and SeparateCursorActive and Supports(fPreview,ILdCursorSink,CursorSink) then
            CursorSink.ConsumeCursor(ProjectCursor(C, Sample.Frame.Info.Width,
              Sample.Frame.Info.Height, PreviewArea, PreviewFrame.Info));
        finally
          ObserveTiming(fMetrics.PreviewTime, GetTickCount64 - StageAt);
        end;
      end;
      if S <> lsOk then ClearFrameSink(fPreview);
      fNextPreview := NowMs + QWord(Max(1,1000 div PreviewRate));
    end;
    if not VideoDue then Exit(lsOk);
    StageAt := GetTickCount64;
    try
      if ReuseSelection then
      begin
        F := PreviewFrame;
        A := PreviewArea;
        S := lsOk;
      end
      else if ReusePixels then
      begin
        F := fFrame;
        F.Info.TimeMs := Sample.Frame.Info.TimeMs;
        A := fArea;
        Layout := fLayout;
        S := lsOk;
      end
      else S := SelectFrame(Sample, fOptions.Monitor, fOptions.MaxWidth,
        fOptions.MaxHeight, F, A, Layout);
    finally
      ObserveTiming(fMetrics.SelectionTime, GetTickCount64 - StageAt);
    end;
    if S <> lsOk then
    begin
      Invalidate('selection unavailable');
      fNextCapture := NowMs + 250;
      Exit(lsAgain);
    end;
    if ValidFrame(fFrame) and ((fFrame.Info.Width <> F.Info.Width) or (fFrame.Info.Height <> F.Info.Height) or
      (fArea.X <> A.X) or (fArea.Y <> A.Y) or (fArea.W <> A.W) or (fArea.H <> A.H) or
      (fSourceW <> Sample.Frame.Info.Width) or (fSourceH <> Sample.Frame.Info.Height) or
      not SameDisplayLayout(fLayout, Layout)) then
      Invalidate('capture geometry changed');
    PreviousSeq := fFrame.Info.Sequence;
    Inc(fSeq);
    F.Info.Sequence := fSeq;
    fFrame := F;
    fCaptureAt := NowMs;
    fFull := '';
    fArea := A;
    fSourceW := Sample.Frame.Info.Width;
    fSourceH := Sample.Frame.Info.Height;
    fLayout := Layout;
    if SeparateCursorActive then UpdateCursor(C);
    Damage := Default(TLdFrameDamage);
    if (PreviousSeq <> 0) and (Sample.Damage.BaseSequence = fLastDamageBase) and
       (Sample.Damage.Kind in [dkUnchanged,dkRegions]) and
       ValidDamage(Sample.Damage,Sample.Frame.Info) then
    begin
      Damage := ProjectDamage(Sample.Damage,A,F.Info,fPreviousOverlay,CursorRect,PreviousSeq);
      if Damage.Kind <> dkUnknown then Inc(fMetrics.DamageHints);
    end;
    fPreviousOverlay := CursorRect;
    fLastDamageBase := Sample.Frame.Info.Sequence;
    if fOptions.EnableDelta then
    begin
      StageAt := GetTickCount64;
      try
        Require(fCache.Update(F,fEncoder,Damage,fTiles),'tile cache');
      finally
        ObserveTiming(fMetrics.TileTime, GetTickCount64 - StageAt);
      end;
    end;
    Inc(fMetrics.VideoFrames);
    Period := Max(1,1000 div fEffectiveFPS);
    fNextCapture := NowMs + QWord(Period);
    Result := lsOk;
  finally
    ObserveTiming(fMetrics.AcquireTime, GetTickCount64 - MetricStarted);
  end;
end;

function TLdSharing.Step: TLdStatus;
var
  MetricStarted: QWord;
  I: Integer;
  P: TLdSharePeer;
  NeedVideo: Boolean;
  GuardResult: TLdStatus;
  Reason: string;
  Recovery: ILdInputRecovery;
  NowMs: QWord;
begin
  CheckOwnerOperation;
  if not (Status in [lssRunning, lssPaused, lssSuspended]) then Exit(lsClosed);
  MetricStarted := GetTickCount64;
  if fHasStep then ObserveTiming(fMetrics.StepInterval, MetricStarted - fLastStepAt);
  fLastStepAt := MetricStarted;
  fHasStep := True;
  try
    fBusy := True;
    fInStep := True;
    try
      try
        GuardResult := PollAccess;
        fAuthorized := GuardResult = lsOk;
        case GuardResult of
          lsAgain: begin Inc(fMetrics.GuardPending); Exit(lsAgain); end;
          lsSuspended: SuspendDesktop;
          lsOk:
            if Status = lssSuspended then
            begin
              if fReleasePending and (fServices.Input <> nil) then
              begin
                fServices.Input.ReleaseAll;
                if Supports(fServices.Input, ILdInputRecovery, Recovery) then
                  Require(Recovery.RetryRelease, 'Resume input cleanup');
              end;
              fReleasePending := False;
              if fWasPaused then SetStatus(lssPaused) else SetStatus(lssRunning);
              if fRevision <> nil then fNativeRevision := fRevision.Revision;
              Invalidate('verified desktop returned');
              Inc(fMetrics.Resumptions);
            end;
        else
          fLastError := 'Desktop access: ' + StatusText(GuardResult);
          if GuardResult = lsFailed then
            StopInternal('desktop check failed', lssFailed)
          else StopInternal('desktop access revoked', lssRevoked);
          Exit(GuardResult);
        end;
        if (Status <> lssSuspended) and (fRevision <> nil) and
          (fRevision.Revision <> fNativeRevision) then
        begin
          fNativeRevision := fRevision.Revision;
          Invalidate('native revision changed');
        end;
        if fSeparateWasActive <> SeparateCursorActive then
        begin
          fSeparateWasActive := SeparateCursorActive;
          if ValidFrame(fFrame) then Invalidate('native cursor mode changed');
        end;
        for P in fPeers do ReadPeer(P);
        for I := High(fPeers) downto 0 do
          if fPeers[I].Dead then RemoveAt(I,'connection or policy failure');
        NeedVideo := False;
        for P in fPeers do
          if P.Accepted and not P.WaitingAck then NeedVideo := True;
        NeedVideo := NeedVideo and (Status = lssRunning);
        NowMs := GetTickCount64;
        AdjustRate(NowMs);
        Result := lsAgain;
        if AccessAllowed then Result := Acquire(NowMs,NeedVideo);
        if Result = lsSuspended then
        begin
          SuspendDesktop;
          Result := lsAgain;
        end;
        if (Result = lsDenied) and (fPoll <> nil) and not fPoll.IsCurrent then
          Result := lsAgain; // consume the worker's published decision next Step
        if not (Result in [lsOk,lsAgain]) then
        begin
          fLastError := 'Capture unavailable: ' + StatusText(Result);
          if Result = lsDenied then
            StopInternal('desktop access revoked', lssRevoked)
          else
            StopInternal('capture unavailable', lssFailed);
          Exit;
        end;
        if Length(fPeers) > 0 then
          fStreamMessage := AnsiChar(Ord(Status = lssPaused) + 2*Ord(Status = lssSuspended)) +
            PackStreamInfo(StreamInfo);
        for P in fPeers do
        begin
          FlushPeer(P);
          if AccessAllowed then SchedulePeer(P,NowMs);
          FlushPeer(P);
        end;
        if fRevocation.Revoked(Reason) then
        begin
          fLastError := 'Desktop access revoked';
          StopInternal('desktop access revoked', lssRevoked);
          Exit(lsDenied);
        end;
        for I := High(fPeers) downto 0 do
          if fPeers[I].Dead then RemoveAt(I,'connection or policy failure');
        if Length(fPeers) = 0 then
        begin
          fFrame := Default(TLdFrame);
          fTiles := Default(TLdTileSnapshot);
          fFull := '';
          fCache.Reset;
        end;
        Result := lsOk;
      except
        on E: Exception do
        begin
          fLastError := 'Sharing operation failed: ' + E.ClassName;
          StopInternal('internal error', lssFailed);
          Result := lsFailed;
        end;
      end;
    finally
      fInStep := False;
      fBusy := False;
    end;
  finally
    ObserveTiming(fMetrics.StepTime, GetTickCount64 - MetricStarted);
  end;
end;

function TLdSharing.Metrics: TLdSharingMetrics;
begin
  CheckOwnerOperation;
  Result := fMetrics;
end;

procedure TLdSharing.ResetMetrics;
var
  P: TLdSharePeer;
begin
  CheckOwnerOperation;
  fMetrics := Default(TLdSharingMetrics);
  for P in fPeers do P.Metrics := Default(TLdPeerMetrics);
  fHasStep := False;
end;

function TLdSharing.CaptureBackend: string;
begin
  CheckOwnerOperation;
  Result := '';
  if fSource <> nil then Result := fSource.Backend;
end;

function TLdSharing.JpegBackend: string;
var
  Info: ILdJpegEncoderInfo;
begin
  CheckOwnerOperation;
  Result := '';
  if Supports(fEncoder, ILdJpegEncoderInfo, Info) then
    Result := Info.ImplementationName;
end;

end.

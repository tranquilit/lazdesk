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
  lazdesk.video.planner,
  lazdesk.render,
  lazdesk.security,
  lazdesk.audit,
  lazdesk.sharing.peer,
  lazdesk.sharing.source;

type
  /// Counters of one viewer.
  TLdPeerMetrics = lazdesk.sharing.peer.TLdPeerMetrics;
  /// Counters of the whole sharing.
  TLdSharingMetrics = lazdesk.sharing.source.TLdSharingMetrics;
  /// Explicit host attestation only when the OS guard cannot verify access.
  // Never overrides a denial. Default nil fails closed.
  TLdVerifyDesktop = lazdesk.sharing.source.TLdVerifyDesktop;

  /// Sharing lifecycle, independent of the operation result TLdStatus.
  // Created is the zero-initialized state; Stopped, Revoked and Failed are terminal.
  TLdSharingStatus = (lssCreated, lssStarting, lssRunning, lssPaused,
    lssStopping, lssStopped, lssRevoked, lssFailed, lssSuspended);

  /// Read-only peer summary; IDs are never reused by a sharing instance.
  TLdPeerInfo = record
    ID, LastSeen, LastAckSequence, LastPresentedSequence, Epoch: QWord;
    InFlightBytes: Integer; // payload awaiting fragment progress
    FramesInFlight, BufferedVideoBytes, EffectiveWindow: Integer;
    LastScheduledSequence, SubscriptionMask: QWord;
    SubscribedDisplays: Boolean;
    Metrics: TLdPeerMetrics;
    NetworkMetrics: TLdNetworkMetrics;
    WaitingAck: Boolean;
    Identity, AuditFile: string;
    Authenticated, ControlRequested, ControlEnabled: Boolean;
    Permissions: TLdPermissions;
  end;
  /// Snapshot of the attached clients.
  TLdPeers = array of TLdPeerInfo;

  /// The part of a captured sample chosen for one consumer.
  TLdSelection = record
    Valid: Boolean;
    Frame: TLdFrame;
    Area: TLdRect;
    Layout: TLdDisplayLayout;
  end;

  /// One capture and planner, independent peer references and display subscriptions.
  // All operations except Status and the Revocation latch run on the owner thread.
  // AddPeer is the host's explicit consent to viewing by the supplied
  // authenticated identity. Callbacks must not mutate or destroy the sharing.
  TLdSharing = class
  private
    fMetrics: TLdSharingMetrics;
    fNetwork: TLdNetworkMeter;
    fLastStepAt: QWord;
    fHasStep: Boolean;
    fOptions: TLdOptions;
    fSource: TLdShareSource;
    fWasPaused, fReleasePending, fSeparateWasActive: Boolean;
    fEffectiveFPS: Integer;
    fAdaptAt, fLastDamageBase, fCursorSerial: QWord;
    fCursor: TLdCursor;
    fStreamMessage: RawByteString;

    fRevocation: ILdDesktopRevocation;
    fStatus: LongInt; // atomic Ord(TLdSharingStatus), written only by the owner
    fBusy, fClipboardEnabled: Boolean;
    fProtocol: ILdProtocol;
    fPlanEngine: TLdPlanEngine;
    fPlanWorker: TLdPlanWorker;
    fPlanGeneration, fLastPlanSeq: QWord;
    fPlanStats: TLdTileCacheStats;
    fJpegBackend: string;
    fPlanDamage: TLdFrameDamage;
    fPeers: array of TLdSharePeer;
    fPeerID, fControlID, fSeq, fEpoch, fCaptureAt: QWord;
    fHasVideoCapture: Boolean;
    fLastVideoCaptureAt: QWord;
    fFrame: TLdFrame;
    fLayout, fSourceLayout: TLdDisplayLayout;
    fArea, fPreviousOverlay: TLdRect;
    fSourceW, fSourceH: Integer;
    fPreview: ILdFrameSink;
    fPreviewIndependent: Boolean;
    fPreviewMonitor, fPreviewW, fPreviewH, fPreviewFPS: Integer;
    fAuditDirectory, fLastError: string;
    function GetStatus: TLdSharingStatus;
    function GetNativeCaptureOptions: TLdCaptureOptions;
    procedure SetStatus(Value: TLdSharingStatus);
    procedure CheckOwnerOperation;
    procedure CheckConfigurable;
    procedure SetVerifyDesktop(Value: TLdVerifyDesktop);
    function AccessAllowed: Boolean;
    function GetAccessInfo: TLdDesktopAccessInfo;
    function GetVerifyDesktop: TLdVerifyDesktop;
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
    procedure Invalidate(const Reason: string; StopCapture: Boolean = True);
    procedure Handle(P: TLdSharePeer; const Msg: TLdMessage);
    procedure ReadPeer(P: TLdSharePeer; AllowOperations: Boolean = True);
    function PeerWindow(P: TLdSharePeer): Integer;
    procedure ProbePeer(P: TLdSharePeer);
    procedure FlushPeer(P: TLdSharePeer);
    procedure PlanVideo(NowMs: QWord);
    procedure CancelPlan;
    procedure AdmitVideo(P: TLdSharePeer; Kind: TLdMessageKind;
      const Data: RawByteString; Seq, CaptureAt, NowMs: QWord);
    function CaptureDemand(NowMs: QWord; NeedVideo: Boolean): TLdCaptureDemand;
    procedure RestartCadence(AndPreview: Boolean);
    function Acquire(NowMs: QWord; NeedVideo: Boolean): TLdStatus;
    function OverlayCursor(var Sample: TLdCaptureSample; out Cursor: TLdCursor;
      out Painted: TLdRect): Boolean;
    function CurrentSelection(const Sample: TLdCaptureSample): TLdSelection;
    function SelectPreview(const Sample: TLdCaptureSample; const Reusable: TLdSelection;
      out Shared: Boolean): TLdSelection;
    procedure PublishPreview(const Sample: TLdCaptureSample; const Selection: TLdSelection;
      const Cursor: TLdCursor);
    procedure PublishVideo(const Sample: TLdCaptureSample; const Selection: TLdSelection;
      const Cursor: TLdCursor; const Painted: TLdRect; NowMs: QWord);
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
    /// Total traffic across all connections, including previously removed peers.
    function NetworkMetrics: TLdNetworkMetrics;
    procedure ResetMetrics;
    function CaptureBackend: string;
    function JpegBackend: string;
    function WorkerMetrics: TLdDesktopWorkerStats;
    function TileMetrics: TLdTileCacheStats;
    /// Video settings applied to the common stream, including actual FPS cap.
    function StreamInfo: TLdStreamInfo;
    function SeparateCursorActive: Boolean;
    property EffectiveFPS: Integer read fEffectiveFPS;
    property DesktopAccess: TLdDesktopAccessInfo read GetAccessInfo;
    property ControllerID: QWord read fControlID;
    property Epoch: QWord read fEpoch;
    /// Native backend is opened by Start; link lazdesk.platform.native.
    constructor Create; overload;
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
    /// Configure an explicit native source and capture bounds before Start.
    // The host's sharing permissions, guard and revocation remain authoritative.
    procedure ConfigureNativeCapture(const Options: TLdCaptureOptions);
    /// Change acquisition ceiling under demand; zero follows the video/preview rate.
    function SetNativeCaptureRate(FPS: Integer): TLdStatus;
    /// Last authorized capture metadata; pixel and cursor data are not retained.
    function CaptureInfo: TLdCaptureInfo;
    /// Initial advanced capture configuration; live rate/size use the methods above.
    property NativeCaptureOptions: TLdCaptureOptions read GetNativeCaptureOptions write ConfigureNativeCapture;
    /// Resize the already authorized source; invalidate all previous references.
    function SetNativeCaptureSize(MaxWidth, MaxHeight: Integer): TLdStatus;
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
    property VerifyDesktop: TLdVerifyDesktop read GetVerifyDesktop write SetVerifyDesktop;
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

function SharingStatusText(Value: TLdSharingStatus): string;
const
  Names: array[TLdSharingStatus] of string = ('Created', 'Starting', 'Running',
    'Paused', 'Stopping', 'Stopped', 'Revoked', 'Failed', 'Suspended');
begin
  Result := Names[Value];
end;

constructor TLdSharing.Create;
begin
  Create(DefaultOptions);
end;

constructor TLdSharing.Create(const Options: TLdOptions);
begin
  inherited Create;
  fRevocation := CreateDesktopRevocation;
  fSource := TLdShareSource.Create(fRevocation, @fMetrics);
  if not ValidOptions(Options) then
    raise ELazDesk.Create('Invalid sharing options');
  fOptions := Options;
  fEffectiveFPS := Options.FPS;
  fProtocol := CreateProtocol;
  fAuditDirectory := IncludeTrailingPathDelimiter(GetAppConfigDir(False)) + 'sessions';
  fEpoch := 1;
end;

constructor TLdSharing.Create(const Source: ILdCapture; const Options: TLdOptions;
  const Input: ILdInputInjector; const Clipboard: ILdClipboard);
begin
  Create(Options);
  if Source = nil then
    raise ELazDesk.Create('Missing host capture');
  fSource.Adopt(Source, Input, Clipboard);
end;

destructor TLdSharing.Destroy;
begin
  try
    StopInternal('destroyed', lssStopped);
  finally
    fSource.Free;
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
  fSource.VerifyDesktop := Value;
end;

function TLdSharing.GetVerifyDesktop: TLdVerifyDesktop;
begin
  Result := fSource.VerifyDesktop;
end;

function TLdSharing.GetAccessInfo: TLdDesktopAccessInfo;
begin
  Result := fSource.AccessInfo;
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
  fSource.CheckCompatible(fOptions, True);
  fClipboardEnabled := True;
end;

procedure TLdSharing.ConfigureNativeCapture(const Options: TLdCaptureOptions);
begin
  CheckOwnerOperation;
  if Status <> lssCreated then
    raise ELazDesk.Create('Native source must be configured before Start');
  fSource.Configure(Options, fOptions, fClipboardEnabled);
  fOptions.Backend := Options.Backend;
end;

function TLdSharing.GetNativeCaptureOptions: TLdCaptureOptions;
begin
  Result := fSource.NativeOptions(fOptions);
end;

function TLdSharing.SetNativeCaptureRate(FPS: Integer): TLdStatus;
begin
  CheckConfigurable;
  Result := fSource.SetRate(FPS, fOptions, Status <> lssCreated);
end;

function TLdSharing.CaptureInfo: TLdCaptureInfo;
begin
  Result := Default(TLdCaptureInfo);
  CheckOwnerOperation;
  if Status in [lssRunning, lssPaused] then
    Result := fSource.LastInfo;
end;

function TLdSharing.SetNativeCaptureSize(MaxWidth, MaxHeight: Integer): TLdStatus;
begin
  CheckConfigurable;
  fBusy := True;
  try
    Result := fSource.SetSize(MaxWidth, MaxHeight, fOptions, Status <> lssCreated);
    if (Result <> lsOk) or (Status = lssCreated) then
      Exit;
    Invalidate('native capture output size changed', False);
    fSource.SyncRevision;
  finally
    fBusy := False;
  end;
end;

procedure TLdSharing.Start;
var
  Engine: TLdPlanEngine;
begin
  CheckOwnerOperation;
  if Status <> lssCreated then
    raise ELazDesk.Create('Sharing already started or closed');
  fNetwork.Reset(GetTickCount64);
  SetStatus(lssStarting);
  try
    if fPreviewIndependent then
      fSource.Open(fOptions, Max(fOptions.FPS, fPreviewFPS), fClipboardEnabled)
    else
      fSource.Open(fOptions, fOptions.FPS, fClipboardEnabled);
    if not AccessAllowed then
      raise ELazDesk.Create('Desktop authorization unavailable');
    fSource.SyncRevision;
    Engine := TLdPlanEngine.Create(fOptions);
    fPlanEngine := Engine;
    fJpegBackend := Engine.Backend;
    fPlanGeneration := 1;
    if fOptions.AsyncEncoding then
    begin
      fPlanWorker := TLdPlanWorker.Create(Engine);
      fPlanEngine := nil;
    end;
    fSeparateWasActive := SeparateCursorActive;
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

function TLdSharing.AccessAllowed: Boolean;
begin
  Result := (Status in [lssStarting, lssRunning, lssPaused]) and fSource.Allowed;
end;

procedure TLdSharing.SuspendDesktop;
begin
  if Status = lssSuspended then Exit;
  fWasPaused := Status = lssPaused;
  fSource.Withdraw;
  fReleasePending := fControlID <> 0;
  SetStatus(lssSuspended);
  Inc(fMetrics.Suspensions);
  Invalidate('temporary desktop interruption');
  fSourceLayout := Default(TLdDisplayLayout);
end;

function TLdSharing.PeerWindow(P: TLdSharePeer): Integer;
var
  N: TLdNetworkMetrics;
  Rtt: QWord;
begin
  Result := fOptions.MaxFramesInFlight;
  if not fOptions.Adaptive then Exit;
  N := P.Network.Snapshot(GetTickCount64,Ord(P.Probe.Pending),True);
  if N.RoundTripTime.Count = 0 then Exit;
  Rtt := N.RoundTripTime.LastMs;
  if (P.FeedbackMs > Rtt+80) then
    // Keep approximately a bandwidth-delay product of frames, not a long
    // queue of stale desktop states. A fast peer remains independent.
    Result := Min(Result,Max(1,Integer(((Min(Rtt,QWord(1000))+40)*fEffectiveFPS+999) div 1000)+1));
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
       ((P.FlightCount > 0) or (NowMs-P.FeedbackAt <= 1000)) then
    begin
      Delay := P.FeedbackMs;
      if (P.FlightCount > 0) and (NowMs >= P.Flights[0].StartedAt) then
        if NowMs-P.Flights[0].StartedAt > Delay then Delay := NowMs-P.Flights[0].StartedAt;
      if Delay < Best then Best := Delay;
    end;
  if Best = High(QWord) then Exit;
  Old := fEffectiveFPS;
  if Best * fEffectiveFPS > 1250 * fOptions.MaxFramesInFlight then
    fEffectiveFPS := Max(Min(5, fOptions.FPS), fEffectiveFPS * 3 div 4)
  else if Best * fEffectiveFPS < 850 * fOptions.MaxFramesInFlight then
    fEffectiveFPS := Min(fOptions.FPS, fEffectiveFPS + 2);
  if Old <> fEffectiveFPS then
  begin
    Inc(fMetrics.AdaptiveChanges);
    RestartCadence(not fPreviewIndependent);
  end;
end;

procedure TLdSharing.RestartCadence(AndPreview: Boolean);
begin
  fSource.ResetDeadline(ccVideo);
  if AndPreview then
    fSource.ResetDeadline(ccPreview);
end;

function TLdSharing.WorkerMetrics: TLdDesktopWorkerStats;
begin
  CheckOwnerOperation;
  Result := fSource.WorkerStats;
end;

function TLdSharing.TileMetrics: TLdTileCacheStats;
begin
  CheckOwnerOperation;
  Result := Default(TLdTileCacheStats);
  Result := fPlanStats;
end;

function TLdSharing.StreamInfo: TLdStreamInfo;
begin
  Result := Default(TLdStreamInfo);
  Result.Available := Status in [lssRunning,lssPaused,lssSuspended];
  Result.Adaptive := fOptions.Adaptive;
  Result.IndependentDisplays := fOptions.IndependentDisplays and IndependentLayout(fLayout);
  Result.Delta := fOptions.EnableDelta and (fOptions.DeltaPolicy <> ldpFullOnly) and
    not Result.IndependentDisplays;
  Result.ParallelFullFrames := fOptions.ParallelFullFrames;
  Result.AsyncEncoding := fPlanWorker <> nil;
  Result.AsyncCapture := fSource.Autonomous;
  Result.DeltaPolicy := Ord(fOptions.DeltaPolicy);
  Result.DeltaEstimatePercent := fOptions.DeltaEstimatePercent;
  Result.VideoKbps := fOptions.VideoKbps;
  Result.MaxVideoAgeMs := fOptions.MaxVideoAgeMs;
  Result.IncludeCursor := fOptions.IncludeCursor and not fSource.CursorHidden;
  Result.SeparateCursor := SeparateCursorActive;
  Result.FPS := fOptions.FPS;
  Result.EffectiveFPS := fEffectiveFPS;
  Result.Quality := fOptions.Quality;
  Result.JpegThreads := Max(1,fOptions.JpegThreads);
  Result.TileSize := fOptions.TileSize;
  Result.MaxFramesInFlight := fOptions.MaxFramesInFlight;
end;

function TLdSharing.SeparateCursorActive: Boolean;
begin
  Result := fOptions.SeparateCursor and fOptions.IncludeCursor and
    fSource.CursorAvailable;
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
  Payload: Integer;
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
      Payload := 0;
      if Kind = mkVideoFragment then Payload := Length(Data) - LDVideoFragmentHeader;
      fNetwork.Sent(Length(Wire), Payload);
      P.Network.Sent(Length(Wire), Payload);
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
      if (fSource.Input <> nil) and not fReleasePending then
        try
          fSource.Input.ReleaseAll;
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
    if (fSource.Input = nil) or not AccessAllowed then
      raise ELazDesk.Create('Input reset unavailable');
    fSource.Input.ReleaseAll;
    if Supports(fSource.Input, ILdInputRecovery, Recovery) then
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
    try
      fSource.StopDrive;
    except
      ShutdownFailed('Capture drive shutdown failed');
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
      fLayout := Default(TLdDisplayLayout);
      fSourceLayout := Default(TLdDisplayLayout);
      FreeAndNil(fPlanWorker);
      FreeAndNil(fPlanEngine);
      fPlanDamage := Default(TLdFrameDamage);
    finally
      fSource.Close;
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

procedure TLdSharing.Invalidate(const Reason: string; StopCapture: Boolean);
var
  P: TLdSharePeer;
begin
  Inc(fEpoch);
  if StopCapture then
    fSource.StopDrive;
  fSource.Forget;
  fLastDamageBase := 0;
  fPreviousOverlay := Default(TLdRect);
  fCursorSerial := 0;
  fCursor := Default(TLdCursor);
  ReleaseControl(Reason);
  ClearFrameSink(fPreview);
  fFrame := Default(TLdFrame);
  CancelPlan;
  RestartCadence(True);
  // Any pending worker result retains its original request epoch. It is
  // drained but never published after this invalidation.
  for P in fPeers do
  begin
    P.CancelVideo;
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
      (Options.TileSize <> fOptions.TileSize) or
      (Options.AsyncCapture <> fOptions.AsyncCapture) or
      (Options.AsyncEncoding <> fOptions.AsyncEncoding)) then
      raise ELazDesk.Create('Backend, cursor, native control, transport policy, tile size and worker modes are initial-only');
    fSource.CheckCompatible(Options, fClipboardEnabled);
    Changed := (Options.Monitor <> fOptions.Monitor) or
      (Options.MaxWidth <> fOptions.MaxWidth) or (Options.MaxHeight <> fOptions.MaxHeight) or
      (Options.Quality <> fOptions.Quality) or (Options.EnableDelta <> fOptions.EnableDelta) or
      (Options.DeltaPolicy <> fOptions.DeltaPolicy) or
      (Options.DeltaEstimatePercent <> fOptions.DeltaEstimatePercent) or
      (Options.JpegThreads <> fOptions.JpegThreads) or
      (Options.ParallelFullFrames <> fOptions.ParallelFullFrames) or
      (Options.IndependentDisplays <> fOptions.IndependentDisplays);
    if (Options.Adaptive <> fOptions.Adaptive) or (Options.FPS <> fOptions.FPS) then
    begin
      fEffectiveFPS := Options.FPS;
      fAdaptAt := 0;
      RestartCadence(not fPreviewIndependent);
    end;
    fSource.SetBackend(Options.Backend);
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
    fSource.ResetDeadline(ccPreview);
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
      P.Network.Reset(P.Started);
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
    if not fOptions.AllowControl or (fSource.Input = nil) then
      Permissions := Permissions - [lpMouse, lpKeyboard];
    if fControlID <> ID then
      Permissions := Permissions - [lpMouse, lpKeyboard];
    if fSource.Clipboard = nil then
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
    if P.Dead or not P.Accepted or not P.Requested or (P.Presented = 0) or (P.SubscribedDisplays and (P.SubscriptionMask=0)) or (P.Epoch <> fEpoch) or (Status <> lssRunning) or not fOptions.AllowControl or
      (fSource.Input = nil) or not AccessAllowed then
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
var
  I: Integer;
  NowMs: QWord;
begin
  NowMs := GetTickCount64;
  SetLength(Result, Length(fPeers));
  for I := 0 to High(fPeers) do
  begin
    Result[I].ID := fPeers[I].ID;
    Result[I].Metrics := fPeers[I].Metrics;
    Result[I].NetworkMetrics := fPeers[I].Network.Snapshot(
      NowMs, Ord(fPeers[I].Probe.Pending), not fPeers[I].Dead);
    Result[I].Epoch := fPeers[I].Epoch;
    Result[I].LastSeen := fPeers[I].LastSeen;
    Result[I].LastAckSequence := fPeers[I].Base;
    Result[I].LastPresentedSequence := fPeers[I].Presented;
    Result[I].InFlightBytes := fPeers[I].OutstandingBytes;
    Result[I].FramesInFlight := fPeers[I].FlightCount;
    Result[I].LastScheduledSequence := fPeers[I].LastScheduled;
    Result[I].SubscribedDisplays := fPeers[I].SubscribedDisplays;
    Result[I].SubscriptionMask := fPeers[I].SubscriptionMask;
    Result[I].BufferedVideoBytes := fPeers[I].BufferedBytes;
    Result[I].EffectiveWindow := PeerWindow(fPeers[I]);
    Result[I].WaitingAck := fPeers[I].FlightCount > 0;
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
  Seq, ReceivedAt, RttMs, Mask, Bit, ID: QWord;
  E: TLdInputEvent;
  Events: TLdInputEvents;
  Keys: TLdShortcutKeys;
  I,J,N: Integer;
  S: TLdStatus;
  Detail, Kind: string;
  Text: RawByteString;
  function CanInput: Boolean;
  begin
    Result := not P.Dead and (Status = lssRunning) and (fControlID = P.ID) and (fSource.Input <> nil) and
      (P.Epoch = fEpoch) and (P.Presented <> 0) and not (P.SubscribedDisplays and (P.SubscriptionMask=0)) and (Length(Msg.Data) >= 8) and
      (Get64(Msg.Data, 1) = P.Presented) and AccessAllowed and
      fSource.RevisionCurrent;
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
        S := fSource.Input.Inject(V);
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
    mkPing, mkPong:
      begin
        if not UnpackProbe(Msg.Data, Seq) then
        begin
          P.Dead := True;
          Exit;
        end;
        if Msg.Kind = mkPing then
        begin
          S := Send(P, mkPong, Msg.Data);
          if not (S in [lsOk, lsAgain, lsFull]) then P.Dead := True;
        end
        else
        begin
          ReceivedAt := GetTickCount64;
          if P.Probe.Accept(Seq, ReceivedAt, RttMs) then
          begin
            P.Network.Reply(ReceivedAt, RttMs);
            fNetwork.Reply(ReceivedAt, RttMs);
          end;
        end;
      end;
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
        else if fOptions.AllowControl and (fSource.Input <> nil) and (Status = lssRunning) and not (P.SubscribedDisplays and (P.SubscriptionMask=0)) then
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
          if not P.AcceptProgress(Msg.Data) then P.Dead := True;
      end;
    mkFrameAck, mkFrameNack:
      begin
        if not UnpackAck(Msg.Data, Seq) then P.Dead := True
        else if Seq > P.Cancelled then
          if (P.FlightCount = 0) or (Seq <> P.Flights[0].Transfer.Sequence) or
             not VideoTransferComplete(P.Flights[0].Transfer) or
             (P.Recovering and (Msg.Kind = mkFrameAck) and
              (P.Flights[0].Transfer.Kind = mkDelta)) then
            P.Dead := True
          else
          begin
            ObserveTiming(fMetrics.AckTime, GetTickCount64 - P.Flights[0].StartedAt);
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
            if Msg.Kind = mkFrameAck then
            begin
              P.Base := Seq;
              P.RecordApplied(Seq);
            end
            else
            begin
              P.Base := 0;
              P.ClearApplied;
              FillChar(P.DisplayAt,SizeOf(P.DisplayAt),0);
              ResetPeerInput(P);
            end;
            // Drain the broken dependency chain. A full frame already in the
            // queue can repair it. Otherwise the next schedule starts with JPEG.
            P.Recovering := Msg.Kind = mkFrameNack;
            P.RetireFirst;
          end;
      end;
    mkDisplaySubscription:
      begin
        if Length(Msg.Data) < 9 then begin P.Dead := True; Exit; end;
        Seq := Get64(Msg.Data,1);
        if Seq < fEpoch then Exit; // ordered but stale because of epoch replacement
        if (Seq <> fEpoch) or (P.LayoutEpoch <> fEpoch) or
          not fOptions.IndependentDisplays or not IndependentLayout(fLayout) then
        begin P.Dead := True; Exit; end;
        N := Ord(Msg.Data[9]);
        Mask := 0;
        if N=255 then
        begin
          if Length(Msg.Data)<>9 then begin P.Dead := True; Exit; end;
          P.SubscribedDisplays := False;
        end
        else
        begin
          if (N > LDMaxDisplays) or (Length(Msg.Data) <> 9+8*N) then
          begin P.Dead := True; Exit; end;
          for I := 0 to N-1 do
          begin
            ID := Get64(Msg.Data,10+8*I);
            J := 0;
            while (J<Length(fLayout.Items)) and (fLayout.Items[J].ID<>ID) do Inc(J);
            if J=Length(fLayout.Items) then begin P.Dead := True; Exit; end;
            Bit := QWord(1) shl J;
            if Mask and Bit <> 0 then begin P.Dead := True; Exit; end;
            Mask := Mask or Bit;
          end;
          P.SubscribedDisplays := True;
        end;
        P.SubscriptionMask := Mask;
        if P.SubscribedDisplays and (Mask=0) and (fControlID=P.ID) then
          ReleaseControl('all displays unsubscribed');
        Inc(P.SubscriptionRevision);
        FillChar(P.DisplayAt,SizeOf(P.DisplayAt),0);
      end;
    mkFramePresented:
      begin
        if not UnpackAck(Msg.Data,Seq) then P.Dead := True
        else if Seq > P.Cancelled then
          // The viewer may skip presentations but cannot announce an
          // unapplied image or regress the input reference.
          if (P.Epoch <> fEpoch) or not P.WasApplied(Seq) or
            (Seq <= P.Presented) then P.Dead := True
          else P.Presented := Seq;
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
        if (Status = lssRunning) and (fSource.Clipboard <> nil) and AccessAllowed and
          (((Msg.Kind = mkClipboardRead) and (Msg.Data = '') and (lpClipboardRead in P.Permissions)) or
           ((Msg.Kind = mkClipboardWrite) and (lpClipboardWrite in P.Permissions) and ValidText(Msg.Data))) then
        begin
          if not Log(P, Kind, 'remote', 'bytes=' + IntToStr(Length(Msg.Data)), 'requested') then Exit;
          fSource.Clipboard.Pump;
          if AccessAllowed and not P.Dead then
            if Msg.Kind = mkClipboardRead then S := fSource.Clipboard.ReadText(Text)
            else S := fSource.Clipboard.WriteText(Msg.Data);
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

procedure TLdSharing.ReadPeer(P: TLdSharePeer; AllowOperations: Boolean);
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
      (NowMs-P.LastSeen > PeerTimeout) or ((P.FlightCount > 0) and
      (NowMs >= P.Flights[0].StartedAt) and (NowMs-P.Flights[0].StartedAt > FrameTimeout)) then
    begin
      P.Dead := True;
      Exit;
    end;
    for I := 1 to MaxMessagesPerStep do
    begin
      if P.HasDeferred then
      begin
        if not AllowOperations then Break;
        Msg := P.Deferred;
        P.Deferred := Default(TLdMessage);
        P.HasDeferred := False;
      end
      else
      begin
        S := P.Transport.Receive(Wire);
        if S = lsOk then
        begin
          P.Network.Received(Length(Wire));
          fNetwork.Received(Length(Wire));
        end;
        if S = lsAgain then Break;
        if (S <> lsOk) or (Length(Wire) > 65536 + 32) or not fProtocol.Unpack(Wire, Msg) then
        begin
          P.Dead := True;
          Break;
        end;
        P.LastSeen := NowMs;
        if not AllowOperations and (not P.Accepted or not
          (Msg.Kind in [mkHeartbeat,mkPing,mkPong,mkVideoProgress,mkFrameAck,mkFramePresented,mkClose])) then
        begin
          P.Deferred := Msg;
          P.HasDeferred := True;
          Break;
        end;
      end;
      Handle(P, Msg);
      if P.Dead then Break;
    end;
  finally
    ObserveTiming(fMetrics.ReadTime, GetTickCount64 - MetricStarted);
  end;
end;

procedure TLdSharing.ProbePeer(P: TLdSharePeer);
var
  NowMs, ID: QWord;
  S: TLdStatus;
begin
  if P.Dead or not P.Accepted then Exit;
  NowMs := GetTickCount64;
  if P.Probe.Expire(NowMs) then
  begin
    P.Network.Timeout;
    fNetwork.Timeout;
  end;
  if not P.Probe.Due(NowMs, ID) then Exit;
  S := Send(P, mkPing, PackAck(ID));
  if S = lsOk then
  begin
    P.Probe.Sent(NowMs);
    P.Network.PingSent;
    fNetwork.PingSent;
  end
  else if not (S in [lsAgain, lsFull]) then P.Dead := True;
end;

procedure TLdSharing.FlushPeer(P: TLdSharePeer);
var
  MetricStarted, NowMs: QWord;
  Burst: Double;
  Body, StateMessage: RawByteString;
  Info: TLdStreamInfo;
  Offset, I, NextBytes: Integer;
  T: ^TLdVideoTransfer;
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
    StateMessage := fStreamMessage;
    if P.FlightCount > fOptions.MaxFramesInFlight then
    begin
      // When shrinking, the old tail may still be waiting for its first
      // transport slot. Allow the receiver to drain every admitted body.
      Info := StreamInfo;
      Info.MaxFramesInFlight := P.FlightCount;
      StateMessage := fStreamMessage[1] + PackStreamInfo(Info);
    end;
    if (P.StateEpoch <> fEpoch) or (P.LastState <> StateMessage) then
    begin
      S := Send(P,mkStreamState,StateMessage);
      if S in [lsAgain,lsFull] then Exit;
      if S <> lsOk then begin P.Dead := True; Exit; end;
      P.StateEpoch := fEpoch;
      P.LastState := StateMessage;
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
    if (P.FlightCount = 0) or (P.LayoutEpoch <> fEpoch) then Exit;
    T := @P.Flights[P.FlightCount-1].Transfer;
    NowMs := GetTickCount64;
    // An entirely unsent tail has never established a wire reference.
    // Replace stale deltas (or full refreshes with a valid base) here only;
    // never discard fragments or an admitted dependency on the wire.
    if (T^.Sent = 0) and (P.Base <> 0) and
      (fFrame.Info.Sequence > T^.Sequence) and
      (P.LastVideoSentAt<>0) and (NowMs-P.LastVideoSentAt < 1000) and
      (NowMs-P.Flights[P.FlightCount-1].CaptureAt > QWord(fOptions.MaxVideoAgeMs)) then
    begin
      Dec(P.FlightCount);
      Dec(P.BufferedBytes,Length(T^.Data));
      T^ := Default(TLdVideoTransfer);
      if P.FlightCount = 0 then P.LastScheduled := P.Base
      else P.LastScheduled := P.Flights[P.FlightCount-1].Transfer.Sequence;
      P.LastFull := 0;
      FillChar(P.DisplayAt,SizeOf(P.DisplayAt),0);
      Inc(P.Metrics.StaleDrops);
      Inc(fMetrics.StaleVideoDrops);
      Exit;
    end;
    if fOptions.VideoKbps > 0 then
    begin
      // Max one chunk or 100 ms of budget in reserve. Token bucket in
      // decimal kbit/s, accounting only payload (not tunnel/TCP overhead).
      Burst := Max(Double(T^.ChunkSize),fOptions.VideoKbps*12.5);
      if P.CreditRate <> fOptions.VideoKbps then
      begin
        P.CreditRate := fOptions.VideoKbps;
        P.VideoCredit := Burst;
      end
      else P.VideoCredit := Min(Burst,P.VideoCredit+(NowMs-P.CreditAt)*fOptions.VideoKbps/8.0);
      P.CreditAt := NowMs;
    end
    else P.CreditRate := 0;
    for I := 1 to LDVideoWindow do
    begin
      if not AccessAllowed then Exit;
      // Check the shared fragment budget before copying a large payload.
      NextBytes := Min(T^.ChunkSize, Integer(Length(T^.Data))-T^.Sent);
      if (NextBytes <= 0) or (P.OutstandingBytes + NextBytes > LDVideoWindow*T^.ChunkSize) then Exit;
      if (fOptions.VideoKbps > 0) and (P.VideoCredit < NextBytes) then
      begin
        Inc(P.Metrics.RateLimited);
        Exit;
      end;
      S := NextVideoFragment(T^, Body, Offset);
      if S = lsAgain then Exit;
      if S <> lsOk then begin P.Dead := True; Exit; end;
      S := Send(P, mkVideoFragment, Body);
      if S in [lsAgain,lsFull] then Exit;
      if S <> lsOk then begin P.Dead := True; Exit; end;
      T^.Sent := Offset;
      if fOptions.VideoKbps > 0 then P.VideoCredit := P.VideoCredit-NextBytes;
      if Offset = Length(T^.Data) then
      begin
        P.LastVideoSentAt := GetTickCount64;
        P.Network.Frame;
        fNetwork.Frame;
      end;
    end;
  finally
    ObserveTiming(fMetrics.FlushTime, GetTickCount64 - MetricStarted);
  end;
end;

procedure TLdSharing.CancelPlan;
begin
  Inc(fPlanGeneration);
  fLastPlanSeq := 0;
  fPlanDamage := Default(TLdFrameDamage);
  fPlanStats := Default(TLdTileCacheStats);
  fMetrics.FullSizeEstimate := 0;
  if fPlanWorker <> nil then fPlanWorker.Cancel(fPlanGeneration)
  else if fPlanEngine <> nil then fPlanEngine.Reset;
end;

procedure TLdSharing.AdmitVideo(P: TLdSharePeer; Kind: TLdMessageKind;
  const Data: RawByteString; Seq, CaptureAt, NowMs: QWord);
var MaxMessage: Integer;
begin
  if (Data = '') or (Length(Data) > LDMaxVideoBody-P.BufferedBytes) then Exit;
  MaxMessage := P.Transport.MaxMessage;
  if fOptions.VideoKbps > 0 then
    MaxMessage := Min(MaxMessage,Max(16384,Min(LDVideoChunk,fOptions.VideoKbps*12))+LDVideoFragmentHeader+8);
  if BeginVideoTransfer(Kind, Seq, Data, MaxMessage,
    P.Flights[P.FlightCount].Transfer) <> lsOk then
  begin
    P.Dead := True;
    Exit;
  end;
  if Kind in [mkFrame,mkFrameSet] then
  begin
    P.LastFull := NowMs;
    Inc(fMetrics.FullFrames);
    Inc(P.Metrics.FullFrames);
    if Kind = mkFrameSet then
    begin
      Inc(fMetrics.ParallelFullFrames);
      Inc(P.Metrics.ParallelFullFrames);
    end;
  end
  else if Kind=mkDisplayFrame then
  begin
    Inc(fMetrics.DisplayFrames);
    Inc(P.Metrics.DisplayFrames);
  end
  else
  begin
    Inc(fMetrics.DeltaFrames);
    if fPlanStats.PartitionGroups>0 then Inc(fMetrics.MultiScreenDeltaFrames);
    Inc(P.Metrics.DeltaFrames);
  end;
  P.LastScheduled := Seq;
  P.Flights[P.FlightCount].StartedAt := GetTickCount64;
  P.Flights[P.FlightCount].CaptureAt := CaptureAt;
  Inc(P.BufferedBytes, Length(Data));
  Inc(P.FlightCount);
end;

procedure TLdSharing.PlanVideo(NowMs: QWord);
var
  J: TLdPlanJob;
  R: TLdPlanResult;
  P: TLdSharePeer;
  I, N, K, Rate, OldestDisplay: Integer;
  Reference, T, Superseded, Scheduled, Mask, Bit, Oldest: QWord;
  Independent: Boolean;
  Stats: TLdPlanWorkStats;
  WorkAt: QWord;
  procedure UseStats;
  begin
    MergeTiming(fMetrics.TileTime,Stats.TileTime);
    MergeTiming(fMetrics.EncodeTime,Stats.EncodeTime);
    MergeTiming(fMetrics.DeltaPlanTime,Stats.PlanTime);
    MergeTiming(fMetrics.EncoderQueueTime,Stats.QueueTime);
    MergeTiming(fMetrics.EncoderWorkTime,Stats.WorkTime);
    Inc(fMetrics.EncodingJobs,Stats.Jobs);
    Inc(fMetrics.AvoidedFullEncodes,Stats.Avoided);
    Inc(fMetrics.CancelledEncodingJobs,Stats.Cancelled);
  end;
  procedure UseResult;
  var C: TLdPlanCandidate;
      K: Integer;
  begin
    if (R.Generation <> fPlanGeneration) or (R.Epoch <> fEpoch) then Exit;
    if R.Failed then raise ELazDesk.Create('Video planner failed');
    fMetrics.FullSizeEstimate := R.FullEstimate;
    fPlanStats := R.TileStats;
    if (Status <> lssRunning) or not AccessAllowed then Exit;
    for C in R.Candidates do
    begin
      if C.Data = '' then Continue;
      I := IndexOf(C.Target.ID);
      if I < 0 then Continue;
      P := fPeers[I];
      if not P.CanSchedule(PeerWindow(P)) or (P.Epoch <> fEpoch) or
        (P.LayoutEpoch <> fEpoch) or (P.LastScheduled >= R.Seq) then Continue;
      Reference := P.Base;
      if P.FlightCount > 0 then Reference := P.LastScheduled;
      if (C.Kind = mkDelta) and (Reference <> C.Target.Reference) then Continue;
      if (C.Kind = mkDisplayFrame) and
        ((C.Target.SubscriptionRevision <> P.SubscriptionRevision) or
         (Reference <> C.Target.Reference)) then Continue;
      if (Reference <> 0) and (fFrame.Info.Sequence > R.Seq) and
        (P.LastVideoSentAt <> 0) and (NowMs-P.LastVideoSentAt < 1000) and
        (NowMs-R.CaptureAt > QWord(fOptions.MaxVideoAgeMs)) then
      begin
        Inc(fMetrics.StaleVideoDrops);
        Inc(P.Metrics.StaleDrops);
        Continue;
      end;
      Scheduled := P.LastScheduled;
      AdmitVideo(P,C.Kind,C.Data,R.Seq,R.CaptureAt,NowMs);
      if P.LastScheduled <> Scheduled then
      begin
        if C.Kind = mkDisplayFrame then
          for K := 0 to High(fLayout.Items) do
            if C.DisplayMask and (QWord(1) shl K) <> 0 then P.DisplayAt[K] := R.CaptureAt;
        if C.Rejected then Inc(fMetrics.DeltaRejected);
        if C.Estimated then Inc(fMetrics.EstimatedDeltaBytesSaved,C.Saved)
        else Inc(fMetrics.DeltaBytesSaved,C.Saved);
      end;
    end;
  end;
begin
  T := GetTickCount64;
  try
    if fPlanWorker <> nil then
    begin
      if fPlanWorker.Collect(R,Superseded,Stats) then UseResult;
      UseStats;
      Inc(fMetrics.SupersededEncodingJobs,Superseded);
    end;
    if (Status <> lssRunning) or not AccessAllowed or not ValidFrame(fFrame) or
      (fFrame.Info.Sequence <= fLastPlanSeq) then Exit;
    if (NowMs >= fCaptureAt) and (NowMs-fCaptureAt > 1000) then Exit;
    J := Default(TLdPlanJob);
    J.Generation := fPlanGeneration;
    J.Epoch := fEpoch;
    J.CaptureAt := fCaptureAt;
    J.Frame := fFrame;
    J.Layout := fLayout;
    J.Damage := fPlanDamage;
    J.Options := fOptions;
    Independent := fOptions.IndependentDisplays and IndependentLayout(fLayout);
    for P in fPeers do
      if P.CanSchedule(PeerWindow(P)) and (P.Epoch = fEpoch) and
        (P.LayoutEpoch = fEpoch) and (P.LastScheduled < J.Frame.Info.Sequence) then
      begin
        Mask := 0;
        Oldest := High(QWord);
        OldestDisplay := 0;
        if Independent then
        begin
          for K := 0 to High(fLayout.Items) do
          begin
            Bit := QWord(1) shl K;
            if P.SubscribedDisplays and (P.SubscriptionMask and Bit = 0) then Continue;
            Rate := fOptions.DisplayFPS[K+1];
            if Rate = 0 then Rate := fEffectiveFPS else Rate := Min(Rate,fEffectiveFPS);
            if (P.DisplayAt[K] = 0) or ((NowMs-P.DisplayAt[K]+1)*QWord(Rate) >= 1000) then
            begin
              Mask := Mask or Bit;
              if P.DisplayAt[K] < Oldest then
              begin
                Oldest := P.DisplayAt[K];
                OldestDisplay := K;
              end;
            end;
          end;
          if Mask = 0 then Continue;
        end;
        N := Length(J.Targets);
        SetLength(J.Targets,N+1);
        with J.Targets[N] do
        begin
          ID := P.ID;
          DisplayMask := Mask;
          FirstDisplay := OldestDisplay;
          SubscriptionRevision := P.SubscriptionRevision;
          Reference := P.Base;
          if P.FlightCount > 0 then Reference := P.LastScheduled;
          ForceFull := (Reference = 0) or (P.LastFull = 0) or
            (NowMs-P.LastFull >= fOptions.KeyFrameInterval);
        end;
      end;
    if Length(J.Targets) = 0 then Exit;
    fLastPlanSeq := fFrame.Info.Sequence;
    J.SubmittedAt := GetTickCount64;
    if fPlanWorker <> nil then fPlanWorker.Submit(J)
    else
    begin
      WorkAt := GetTickCount64;
      fPlanEngine.Run(J,R);
      R.WorkMs := GetTickCount64-WorkAt;
      Stats := Default(TLdPlanWorkStats);
      AccountPlan(Stats,R);
      UseStats;
      UseResult;
    end;
  finally
    ObserveTiming(fMetrics.ScheduleTime,GetTickCount64-T);
  end;
end;

function TLdSharing.CaptureDemand(NowMs: QWord; NeedVideo: Boolean): TLdCaptureDemand;
var
  P: TLdSharePeer;
begin
  Result := Default(TLdCaptureDemand);
  Result.NowMs := NowMs;
  Result.Epoch := fEpoch;
  Result.Needed[ccVideo] := NeedVideo;
  Result.Needed[ccPreview] := fPreview <> nil;
  Result.FPS[ccVideo] := fEffectiveFPS;
  Result.FPS[ccPreview] := fEffectiveFPS;
  if fPreviewIndependent then
    Result.FPS[ccPreview] := fPreviewFPS;
  if Status = lssRunning then
    for P in fPeers do
      if P.Accepted and not P.Dead and (not P.SubscribedDisplays or (P.SubscriptionMask <> 0)) then
        Result.Viewers := True;
end;

// Read the cursor of this sample and paint it when viewers cannot draw it.
function TLdSharing.OverlayCursor(var Sample: TLdCaptureSample; out Cursor: TLdCursor;
  out Painted: TLdRect): Boolean;
var
  Patch: TLdFrame;
begin
  Cursor := Default(TLdCursor);
  Painted := Default(TLdRect);
  Result := fOptions.IncludeCursor and fSource.CursorAvailable;
  if not Result then
    Exit;
  if Sample.CursorSampled then
    Cursor := Sample.Cursor
  else
    Result := fSource.Cursor.ReadCursor(Cursor) = lsOk;
  if not Result or SeparateCursorActive then
    Exit;
  if CursorPatch(Sample.Frame, Cursor, Painted, Patch) = lsOk then
    Require(ApplyPatch(Sample.Frame, Painted, Patch), 'cursor overlay')
  else
    Painted := Default(TLdRect);
end;

// The current video selection when this sample did not change any of its pixels.
function TLdSharing.CurrentSelection(const Sample: TLdCaptureSample): TLdSelection;
begin
  Result := Default(TLdSelection);
  Result.Valid := ValidFrame(fFrame) and (Sample.Damage.Kind = dkUnchanged) and
    (Sample.Damage.BaseSequence = fLastDamageBase) and
    ValidDamage(Sample.Damage, Sample.Frame.Info) and
    (fSourceW = Sample.Frame.Info.Width) and (fSourceH = Sample.Frame.Info.Height) and
    (fPreviousOverlay.W = 0);
  if not Result.Valid then
    Exit;
  Result.Frame := fFrame;
  Result.Frame.Info.Sequence := Sample.Frame.Info.Sequence;
  Result.Frame.Info.TimeMs := Sample.Frame.Info.TimeMs;
  Result.Area := fArea;
  Result.Layout := fLayout;
end;

// Shared tells that viewers receive exactly the same selection.
function TLdSharing.SelectPreview(const Sample: TLdCaptureSample; const Reusable: TLdSelection;
  out Shared: Boolean): TLdSelection;
var
  Target, W, H: Integer;
begin
  Target := fOptions.Monitor;
  W := fOptions.MaxWidth;
  H := fOptions.MaxHeight;
  if fPreviewIndependent then
  begin
    Target := fPreviewMonitor;
    W := fPreviewW;
    H := fPreviewH;
  end;
  Shared := (Target = fOptions.Monitor) and (W = fOptions.MaxWidth) and (H = fOptions.MaxHeight);
  if Shared and Reusable.Valid then
    Exit(Reusable);
  Result := Default(TLdSelection);
  Result.Valid := SelectFrame(Sample, Target, W, H, Result.Frame, Result.Area, Result.Layout) = lsOk;
end;

procedure TLdSharing.PublishPreview(const Sample: TLdCaptureSample; const Selection: TLdSelection;
  const Cursor: TLdCursor);
var
  CursorSink: ILdCursorSink;
  Started: QWord;
  Published: Boolean;
begin
  Published := Selection.Valid;
  if Published and AccessAllowed then
  begin
    Started := GetTickCount64;
    try
      Published := fPreview.Consume(Selection.Frame) = lsOk;
      if Published and SeparateCursorActive and Supports(fPreview, ILdCursorSink, CursorSink) then
        CursorSink.ConsumeCursor(ProjectCursor(Cursor, Sample.Frame.Info.Width,
          Sample.Frame.Info.Height, Selection.Area, Selection.Frame.Info));
    finally
      ObserveTiming(fMetrics.PreviewTime, GetTickCount64 - Started);
    end;
  end;
  if not Published then
    ClearFrameSink(fPreview);
end;

// Make this selection the reference of the next video plan.
procedure TLdSharing.PublishVideo(const Sample: TLdCaptureSample; const Selection: TLdSelection;
  const Cursor: TLdCursor; const Painted: TLdRect; NowMs: QWord);
var
  PreviousSeq: QWord;
begin
  if ValidFrame(fFrame) and ((fFrame.Info.Width <> Selection.Frame.Info.Width) or
    (fFrame.Info.Height <> Selection.Frame.Info.Height) or
    (fArea.X <> Selection.Area.X) or (fArea.Y <> Selection.Area.Y) or
    (fArea.W <> Selection.Area.W) or (fArea.H <> Selection.Area.H) or
    (fSourceW <> Sample.Frame.Info.Width) or (fSourceH <> Sample.Frame.Info.Height) or
    not SameDisplayLayout(fLayout, Selection.Layout)) then
    Invalidate('capture geometry changed');
  PreviousSeq := fFrame.Info.Sequence;
  Inc(fSeq);
  fFrame := Selection.Frame;
  fFrame.Info.Sequence := fSeq;
  fCaptureAt := NowMs;
  fArea := Selection.Area;
  fLayout := Selection.Layout;
  fSourceW := Sample.Frame.Info.Width;
  fSourceH := Sample.Frame.Info.Height;
  if SeparateCursorActive then
    UpdateCursor(Cursor);
  fPlanDamage := Default(TLdFrameDamage);
  if (PreviousSeq <> 0) and (Sample.Damage.BaseSequence = fLastDamageBase) and
    (Sample.Damage.Kind in [dkUnchanged, dkRegions]) and
    ValidDamage(Sample.Damage, Sample.Frame.Info) then
  begin
    fPlanDamage := ProjectDamage(Sample.Damage, fArea, fFrame.Info, fPreviousOverlay,
      Painted, PreviousSeq);
    if fPlanDamage.Kind <> dkUnknown then
      Inc(fMetrics.DamageHints);
  end;
  fPreviousOverlay := Painted;
  fLastDamageBase := Sample.Frame.Info.Sequence;
  Inc(fMetrics.VideoFrames);
  if fHasVideoCapture then
    ObserveTiming(fMetrics.VideoCaptureInterval, NowMs - fLastVideoCaptureAt);
  fHasVideoCapture := True;
  fLastVideoCaptureAt := NowMs;
end;

function TLdSharing.Acquire(NowMs: QWord; NeedVideo: Boolean): TLdStatus;
var
  Started, SelectionAt: QWord;
  Demand: TLdCaptureDemand;
  Due: TLdCaptureDue;
  Sample: TLdCaptureSample;
  Cursor: TLdCursor;
  Painted: TLdRect;
  Reusable, Preview, Video: TLdSelection;
  Shared: Boolean;
begin
  Started := GetTickCount64;
  try
    Demand := CaptureDemand(NowMs, NeedVideo);
    Result := fSource.Acquire(Demand, Sample, Due);
    if Result <> lsOk then
      Exit;
    if fSource.LacksDisplays(Sample) and (fOptions.Monitor = 0) then
      Exit(lsUnsupported);
    if fSource.AcceptRevision(Sample.DesktopRevision) then
      Invalidate('native desktop revision changed', False);
    if fSource.AcceptGeneration(Sample.SourceGeneration) then
    begin
      // A native restart can keep the same layout. Never reuse the damage or
      // video references of the previous producer. Keep the authorized one
      // running to avoid pause/reopen feedback loops.
      Invalidate('native source generation changed', False);
      Exit(lsAgain);
    end;
    if not fOptions.IncludeCursor and fSource.CursorEmbedded then
      Exit(lsUnsupported);
    OverlayCursor(Sample, Cursor, Painted);
    if ValidDisplayLayout(fSourceLayout) and
      not SameDisplayLayout(fSourceLayout, Sample.Layout) then
      Invalidate('source display layout changed', False);
    fSourceLayout := Sample.Layout;
    fSource.Remember(Sample);
    Reusable := Default(TLdSelection);
    if Painted.W = 0 then
      Reusable := CurrentSelection(Sample);
    Shared := False;
    if Due[ccPreview] then
    begin
      Preview := SelectPreview(Sample, Reusable, Shared);
      PublishPreview(Sample, Preview, Cursor);
      fSource.AnchorDeadline(ccPreview, Demand);
    end;
    if not Due[ccVideo] then
      Exit(lsOk);
    SelectionAt := GetTickCount64;
    if Shared and Preview.Valid then
      Video := Preview
    else if Reusable.Valid then
      Video := Reusable
    else
    begin
      Video := Default(TLdSelection);
      Video.Valid := SelectFrame(Sample, fOptions.Monitor, fOptions.MaxWidth,
        fOptions.MaxHeight, Video.Frame, Video.Area, Video.Layout) = lsOk;
    end;
    ObserveTiming(fMetrics.SelectionTime, GetTickCount64 - SelectionAt);
    if not Video.Valid then
    begin
      Invalidate('selection unavailable');
      fSource.DelayDeadline(ccVideo, NowMs + 250);
      Exit(lsAgain);
    end;
    PublishVideo(Sample, Video, Cursor, Painted, NowMs);
    // An invalidation during this acquisition also reset the cadence.
    fSource.AnchorDeadline(ccVideo, Demand);
    Result := lsOk;
  finally
    ObserveTiming(fMetrics.AcquireTime, GetTickCount64 - Started);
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
  fNetwork.Tick(MetricStarted);
  for P in fPeers do P.Network.Tick(MetricStarted);
  if fHasStep then ObserveTiming(fMetrics.StepInterval, MetricStarted - fLastStepAt);
  fLastStepAt := MetricStarted;
  fHasStep := True;
  try
    fBusy := True;
    try
      try
        GuardResult := fSource.BeginStep;
        case GuardResult of
          lsAgain:
            begin
              Inc(fMetrics.GuardPending);
              // Transport feedback is not a desktop privilege. Defer input,
              // auth and clipboard messages in FIFO order until the guard
              // publishes a current decision; never publish pixels here.
              for P in fPeers do
              begin
                ReadPeer(P,False);
                ProbePeer(P);
              end;
              for I := High(fPeers) downto 0 do
                if fPeers[I].Dead then RemoveAt(I,'connection failure');
              Exit(lsAgain);
            end;
          lsSuspended: SuspendDesktop;
          lsOk:
            if Status = lssSuspended then
            begin
              if fReleasePending and (fSource.Input <> nil) then
              begin
                fSource.Input.ReleaseAll;
                if Supports(fSource.Input, ILdInputRecovery, Recovery) then
                  Require(Recovery.RetryRelease, 'Resume input cleanup');
              end;
              fReleasePending := False;
              if fWasPaused then SetStatus(lssPaused) else SetStatus(lssRunning);
              fSource.SyncRevision;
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
        if (Status <> lssSuspended) and fSource.SyncRevision then
          Invalidate('native revision changed');
        if fSeparateWasActive <> SeparateCursorActive then
        begin
          fSeparateWasActive := SeparateCursorActive;
          Inc(fMetrics.CursorModeChanges);
          // DXGI can change pointer ownership as the cursor crosses outputs.
          // Refresh cursor and pixel history without clearing the authorized
          // desktop or revoking control. Real desktop changes still invalidate.
          fCursorSerial := 0;
          fCursor := Default(TLdCursor);
          fLastDamageBase := 0; // compare all tiles on the next sample
          for P in fPeers do
          begin
            P.CursorSerial := 0;
            P.LastCursor := Default(TLdCursor);
          end;
        end;
        for P in fPeers do ReadPeer(P);
        for I := High(fPeers) downto 0 do
          if fPeers[I].Dead then RemoveAt(I,'connection or policy failure');
        NeedVideo := False;
        for P in fPeers do
          if P.CanSchedule(PeerWindow(P)) and
            (not P.SubscribedDisplays or (P.SubscriptionMask<>0)) then
          begin
            NeedVideo := True;
            Break;
          end;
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
        if (Result = lsDenied) and fSource.DecisionPending then
          Result := lsAgain; // consume the worker's published decision next Step
        if fSource.Tolerates(Result, NowMs) then
          Result := lsAgain;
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
        for P in fPeers do FlushPeer(P);
        if AccessAllowed then PlanVideo(GetTickCount64);
        for P in fPeers do
        begin
          FlushPeer(P);
          ProbePeer(P);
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
          if fLastPlanSeq <> 0 then CancelPlan;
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
      fSource.EndStep;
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

function TLdSharing.NetworkMetrics: TLdNetworkMetrics;
var
  P: TLdSharePeer;
  Pending: QWord;
begin
  CheckOwnerOperation;
  Pending := 0;
  for P in fPeers do
    if P.Probe.Pending then Inc(Pending);
  Result := fNetwork.Snapshot(GetTickCount64, Pending,
    Status in [lssRunning, lssPaused, lssSuspended]);
end;

procedure TLdSharing.ResetMetrics;
var
  P: TLdSharePeer;
  NowMs: QWord;
begin
  CheckOwnerOperation;
  fMetrics := Default(TLdSharingMetrics);
  if fPlanWorker<>nil then fPlanWorker.ResetStatistics;
  NowMs := GetTickCount64;
  fNetwork.Reset(NowMs);
  for P in fPeers do
  begin
    P.Metrics := Default(TLdPeerMetrics);
    P.Network.Reset(NowMs);
    P.Probe.Cancel;
  end;
  fHasStep := False;
  fSource.ResetRequestStatistics;
  fHasVideoCapture := False;
end;

function TLdSharing.CaptureBackend: string;
begin
  CheckOwnerOperation;
  Result := fSource.Backend;
end;

function TLdSharing.JpegBackend: string;
begin
  CheckOwnerOperation;
  Result := fJpegBackend;
end;

end.

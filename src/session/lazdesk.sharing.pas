unit lazdesk.sharing;

{$mode objfpc}{$H+}{$B-}

interface

uses
  SysUtils,
  lazdesk.core,
  lazdesk.options,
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
  /// Explicit host attestation only when the OS guard cannot verify access.
  // Never overrides a denial. Default nil fails closed.
  TLdVerifyDesktop = function: Boolean of object;

  /// Read-only peer summary; IDs are never reused by a sharing instance.
  TLdPeerInfo = record
    ID: QWord;
    Identity, AuditFile: string;
    Authenticated, ControlRequested, ControlEnabled: Boolean;
    Permissions: TLdPermissions;
  end;
  /// Snapshot of the attached clients.
  TLdPeers = array of TLdPeerInfo;

  { Internal session state. No public factory or independent lifecycle. }
  TLdSharePeer = class
    ID, Base, Cancelled, Epoch, LayoutEpoch, LastSeen, LastPing, Started, LastFull, TransferAt: QWord;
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
  // Start, configuration and Step run on the owner thread. AddPeer is the
  // host's explicit consent to viewing by the supplied authenticated identity.
  TLdSharing = class
  private
    fOptions: TLdOptions;
    fServices: TLdDesktopServices;
    fSource: ILdCapture;
    fGuard: ILdDesktopGuard;
    fRevision: ILdDesktopRevision;
    fRevocation: ILdDesktopRevocation;
    fStatus: TLdSharingStatus;
    fTrustedSource, fStarted, fClosed, fBusy, fPaused, fClipboardEnabled: Boolean;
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
    fArea: TLdRect;
    fSourceW, fSourceH: Integer;
    fPreview: ILdFrameSink;
    fPreviewIndependent: Boolean;
    fPreviewMonitor, fPreviewW, fPreviewH, fPreviewFPS: Integer;
    fAuditDirectory, fLastError: string;
    procedure CheckOwnerOperation;
    function AccessAllowed: Boolean;
    function IndexOf(ID: QWord): Integer;
    function Log(P: TLdSharePeer; const EventName, Actor, Detail, Outcome: string): Boolean;
    function Send(P: TLdSharePeer; Kind: TLdMessageKind; const Data: RawByteString): TLdStatus;
    procedure ReleaseControl(const Reason: string);
    procedure ResetPeerInput(P: TLdSharePeer);
    procedure RemoveAt(Index: Integer; const Reason: string);
    procedure StopInternal(const Reason: string);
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
    /// Terminal stop. Create a new context after revocation or closure.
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
    /// Suspend remote publication and revoke control; local preview may continue.
    procedure Pause;
    /// Resume with an independent frame; control must be granted again.
    procedure Resume;
    /// Signal loss from any thread; Step performs coordinated teardown.
    property Revocation: ILdDesktopRevocation read fRevocation;
    /// Optional host attestation for a platform with an incomplete native guard.
    property VerifyDesktop: TLdVerifyDesktop read fVerifyDesktop write fVerifyDesktop;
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
    /// Latest local failure message (never contains authentication payloads).
    property LastError: string read fLastError;
  end;

implementation

uses
  Math,
  lazdesk.source,
  lazdesk.codec.jpeg,
  lazdesk.cursor,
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
  fServices.Input := Input;
  fServices.Clipboard := Clipboard;
end;

destructor TLdSharing.Destroy;
begin
  StopInternal('destroyed');
  inherited Destroy;
end;

procedure TLdSharing.CheckOwnerOperation;
begin
  if fBusy then
    raise ELazDesk.Create('Sharing callbacks must not mutate the active sharing');
end;

procedure TLdSharing.SetAuditDirectory(const Value: string);
begin
  CheckOwnerOperation;
  if fStarted or (Value = '') then
    raise ELazDesk.Create('Audit directory must be set before Start');
  fAuditDirectory := Value;
end;

procedure TLdSharing.EnableClipboard;
begin
  CheckOwnerOperation;
  if fStarted then
    raise ELazDesk.Create('Enable clipboard before Start');
  fClipboardEnabled := True;
end;

procedure TLdSharing.Start;
var
  O: TLdCaptureOptions;
begin
  CheckOwnerOperation;
  if fClosed or fStarted then
    raise ELazDesk.Create('Sharing already started or closed');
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
  Supports(fSource, ILdDesktopRevision, fRevision);
  if not AccessAllowed then
  begin
    StopInternal('desktop authorization unavailable');
    raise ELazDesk.Create('Desktop authorization unavailable');
  end;
  if fRevision <> nil then
    fNativeRevision := fRevision.Revision;
  fEncoder := CreateJpegEncoder(fOptions.Quality, 1);
  fCache := TLdTileCache.Create(fOptions.TileSize);
  fStarted := True;
end;

function TLdSharing.AccessAllowed: Boolean;
var
  S: TLdStatus;
  Reason: string;
begin
  Result := False;
  if fClosed or (fRevocation = nil) or fRevocation.Revoked(Reason) then
    Exit;
  if fGuard = nil then
    Exit(fTrustedSource);
  S := fGuard.CheckAccess;
  if S = lsOk then
    Exit(True);
  if (S = lsUnsupported) and Assigned(fVerifyDesktop) then
    Result := fVerifyDesktop();
end;

function TLdSharing.IndexOf(ID: QWord): Integer;
begin
  for Result := 0 to High(fPeers) do
    if fPeers[Result].ID = ID then
      Exit;
  Result := -1;
end;

function TLdSharing.Log(P: TLdSharePeer; const EventName, Actor, Detail, Outcome: string): Boolean;
begin
  Result := (P.Audit <> nil) and P.Audit.Append(EventName, Actor, Detail, Outcome);
  if not Result then
  begin
    fLastError := 'Local audit write failed';
    P.Dead := True;
    if P.Transport <> nil then
      AbortTransport(P.Transport);
  end;
end;

function TLdSharing.Send(P: TLdSharePeer; Kind: TLdMessageKind; const Data: RawByteString): TLdStatus;
var
  Wire: RawByteString;
begin
  if P.Dead then
    Exit(lsClosed);
  Wire := fProtocol.Pack(Kind, Data);
  if (Wire = '') or (Length(Wire) > P.Transport.MaxMessage) then
    Exit(lsInvalid);
  Result := P.Transport.Send(Wire);
end;

procedure TLdSharing.ReleaseControl(const Reason: string);
var
  I: Integer;
begin
  I := IndexOf(fControlID);
  fControlID := 0;
  if I >= 0 then
  begin
    Log(fPeers[I], 'control.released', 'local', Reason, 'revoked');
    fPeers[I].Permissions := fPeers[I].Permissions - [lpMouse,lpKeyboard];
    fPeers[I].Requested := False;
    if fServices.Input <> nil then
      try
        fServices.Input.ReleaseAll;
      except
        fLastError := 'Native input release failed';
        fPeers[I].Dead := True;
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
  AbortTransport(P.Transport);
  if fControlID = P.ID then
    ReleaseControl(Reason);
  Log(P, 'session.end', 'local', Reason, 'closed');
  try
    P.Connection.Close;
  finally
    for I := Index to High(fPeers) - 1 do
      fPeers[I] := fPeers[I + 1];
    SetLength(fPeers, Length(fPeers) - 1);
    P.Free;
  end;
end;

procedure TLdSharing.StopInternal(const Reason: string);
var
  I: Integer;
begin
  if fClosed then
    Exit;
  fClosed := True;
  if fRevocation <> nil then
    fRevocation.Revoke(Reason);
  for I := 0 to High(fPeers) do
    fPeers[I].Dead := True;
  // Abort buffered transports before any joining close or renderer callback.
  for I := 0 to High(fPeers) do
    AbortTransport(fPeers[I].Transport);
  try
    ReleaseControl(Reason);
    while Length(fPeers) <> 0 do
      try
        RemoveAt(High(fPeers), Reason);
      except
        fLastError := 'Peer shutdown failed';
      end;
  finally
    ClearFrameSink(fPreview);
    fPreview := nil;
    fFrame := Default(TLdFrame);
    fTiles := Default(TLdTileSnapshot);
    fFull := '';
    FreeAndNil(fCache);
    fEncoder := nil;
    fServices.Input := nil;
    fServices.Cursor := nil;
    fServices.Clipboard := nil;
    fGuard := nil;
    fRevision := nil;
    if fSource <> nil then
      fSource.Close
    else if fServices.Capture <> nil then
      fServices.Capture.Close;
    fSource := nil;
    fServices.Capture := nil;
  end;
end;

procedure TLdSharing.Stop;
begin
  CheckOwnerOperation;
  StopInternal('local stop');
end;

procedure TLdSharing.Invalidate(const Reason: string);
var
  P: TLdSharePeer;
begin
  Inc(fEpoch);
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
    P.Requested := False;
    P.LastFull := 0;
    Log(P, 'desktop.change', 'local', Reason + '; monitor=' + IntToStr(fOptions.Monitor), 'invalidated');
  end;
end;

procedure TLdSharing.Configure(const Options: TLdOptions);
var
  Changed: Boolean;
begin
  CheckOwnerOperation;
  if fClosed or not ValidOptions(Options) then
    raise ELazDesk.Create('Invalid options or closed context');
  if fStarted and ((Options.Backend <> fOptions.Backend) or
    (Options.IncludeCursor <> fOptions.IncludeCursor) or
    (Options.AllowControl <> fOptions.AllowControl) or
    (Options.AllowUnprotected <> fOptions.AllowUnprotected) or
    (Options.TileSize <> fOptions.TileSize)) then
    raise ELazDesk.Create('Backend, cursor, native control, transport policy and tile size are initial-only');
  Changed := (Options.Monitor <> fOptions.Monitor) or
    (Options.MaxWidth <> fOptions.MaxWidth) or (Options.MaxHeight <> fOptions.MaxHeight) or
    (Options.Quality <> fOptions.Quality) or (Options.EnableDelta <> fOptions.EnableDelta);
  if fStarted and (Options.Quality <> fOptions.Quality) then
    fEncoder := CreateJpegEncoder(Options.Quality, 1);
  fOptions := Options;
  if Changed and fStarted then
    Invalidate('local video configuration changed');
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
  CheckOwnerOperation;
  if (Sink <> nil) and not Supports(Sink, ILdFrameClearSink, Clearable) then
    raise ELazDesk.Create('Preview sink must support clearing');
  ClearFrameSink(fPreview);
  fPreview := Sink;
  fPreviewIndependent := False;
  fNextPreview := 0;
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
  if not fStarted or fClosed or not AccessAllowed or (Length(fPeers) >= MaxPeers) then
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
end;

procedure TLdSharing.RemovePeer(ID: QWord);
var I: Integer;
begin
  CheckOwnerOperation;
  I := IndexOf(ID);
  if I >= 0 then
    RemoveAt(I, 'local disconnect');
end;

procedure TLdSharing.SetPermissions(ID: QWord; Permissions: TLdPermissions);
var
  I: Integer;
  P: TLdSharePeer;
begin
  CheckOwnerOperation;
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
end;

procedure TLdSharing.GrantControl(ID: QWord; Enable: Boolean);
var
  I: Integer;
  P: TLdSharePeer;
begin
  CheckOwnerOperation;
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
  if P.Dead or not P.Accepted or not P.Requested or (P.Base = 0) or (P.Epoch <> fEpoch) or fPaused or not fOptions.AllowControl or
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
end;

function TLdSharing.Peers: TLdPeers;
var I: Integer;
begin
  SetLength(Result, Length(fPeers));
  for I := 0 to High(fPeers) do
  begin
    Result[I].ID := fPeers[I].ID;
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
  if not fPaused then
  begin
    fPaused := True;
    Invalidate('local pause');
  end;
end;

procedure TLdSharing.Resume;
begin
  CheckOwnerOperation;
  if fPaused then
  begin
    fPaused := False;
    Invalidate('local resume');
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
    Result := not P.Dead and not fPaused and (fControlID = P.ID) and (fServices.Input <> nil) and
      (P.Epoch = fEpoch) and (P.Base <> 0) and (Length(Msg.Data) >= 8) and
      (Get64(Msg.Data, 1) = P.Base) and AccessAllowed and
      ((fRevision = nil) or (fRevision.Revision = fNativeRevision));
  end;
  function InjectOne(const Value: TLdInputEvent): Boolean;
  var V: TLdInputEvent;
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
      S := fServices.Input.Inject(V);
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
        else if fOptions.AllowControl and (fServices.Input <> nil) and not fPaused then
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
        if not fPaused and (fServices.Clipboard <> nil) and AccessAllowed and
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
  I: Integer;
  Wire: RawByteString;
  Msg: TLdMessage;
  S: TLdStatus;
  NowMs: QWord;
begin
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
end;

procedure TLdSharing.FlushPeer(P: TLdSharePeer);
var
  Body: RawByteString;
  Offset, I: Integer;
  S: TLdStatus;
begin
  if P.Dead or not P.Accepted or not AccessAllowed then Exit;
  if P.Epoch <> fEpoch then
  begin
    S := Send(P, mkDesktopEpoch, PackAck(fEpoch));
    if S in [lsAgain, lsFull] then Exit;
    if S <> lsOk then begin P.Dead := True; Exit; end;
    P.Epoch := fEpoch;
  end;
  if fPaused then Exit;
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
end;

procedure TLdSharing.SchedulePeer(P: TLdSharePeer; NowMs: QWord);
var
  D: TLdEncodedUpdate;
  E: TLdEncoded;
  Data: RawByteString;
  S: TLdStatus;
  Kind: TLdMessageKind;
begin
  if P.Dead or not P.Accepted or fPaused or (P.Epoch <> fEpoch) or (P.LayoutEpoch <> fEpoch) or P.WaitingAck or
    (NowMs-fCaptureAt > 1000) or not ValidFrame(fFrame) or (P.Base = fFrame.Info.Sequence) then Exit;
  S := lsFull;
  if fOptions.EnableDelta and (P.Base <> 0) and (NowMs-P.LastFull < fOptions.KeyFrameInterval) then
    S := TileDelta(fTiles, P.Base, LDMaxPayload-8, D);
  if S = lsAgain then Exit;
  if S = lsOk then
  begin
    Data := PackDelta(D);
    Kind := mkDelta;
  end
  else
  begin
    Kind := mkFrame;
    if fFull = '' then
    begin
      Require(fEncoder.Encode(fFrame,E), 'JPEG encoding');
      fFull := PackEncoded(E);
    end;
    Data := fFull;
  end;
  if (Data = '') or (Length(Data) > LDMaxVideoBody) then
    raise ELazDesk.Create('Encoded video exceeds bounded transfer size');
  if BeginVideoTransfer(Kind, fFrame.Info.Sequence, Data, P.Transport.MaxMessage, P.Transfer) <> lsOk then
  begin
    P.Dead := True;
    Exit;
  end;
  if Kind = mkFrame then P.LastFull := NowMs;
  P.WaitingAck := True;
  P.TransferAt := NowMs;
end;

function TLdSharing.Acquire(NowMs: QWord; NeedVideo: Boolean): TLdStatus;
var
  Sample: TLdCaptureSample;
  F, Patch, PreviewFrame: TLdFrame;
  A, PreviewArea, CursorRect: TLdRect;
  Layout: TLdDisplayLayout;
  C: TLdCursor;
  S: TLdStatus;
  Period, PreviewMonitor, W, H, PreviewRate: Integer;
  PreviewDue, VideoDue: Boolean;
begin
  PreviewRate := fOptions.FPS;
  if fPreviewIndependent then PreviewRate := fPreviewFPS;
  PreviewDue := (fPreview <> nil) and (NowMs >= fNextPreview);
  VideoDue := NeedVideo and (NowMs >= fNextCapture);
  if not (PreviewDue or VideoDue) then Exit(lsAgain);
  Result := AcquireSample(fSource, Sample, Assigned(fVerifyDesktop));
  if Result <> lsOk then Exit;
  if not AccessAllowed then Exit(lsDenied);
  if (Length(Sample.Layout.Items) = 0) and (fOptions.Monitor = 0) and
    ((fSource.Backend = 'gdi') or (fSource.Backend = 'dxgi') or (fSource.Backend = 'x11')) then Exit(lsUnsupported);
  if (fRevision <> nil) and (Sample.DesktopRevision <> fNativeRevision) then
  begin
    fNativeRevision := Sample.DesktopRevision;
    Invalidate('native desktop revision changed');
  end;
  if not fOptions.IncludeCursor and (capCursorEmbedded in fSource.Capabilities) then
    Exit(lsUnsupported);
  if fOptions.IncludeCursor and not (capCursorEmbedded in fSource.Capabilities) and
    (fServices.Cursor <> nil) and (fServices.Cursor.ReadCursor(C) = lsOk) then
  begin
    S := CursorPatch(Sample.Frame,C,CursorRect,Patch);
    if S = lsOk then Require(ApplyPatch(Sample.Frame,CursorRect,Patch),'cursor overlay');
  end;
  if ValidDisplayLayout(fSourceLayout) and
     not SameDisplayLayout(fSourceLayout, Sample.Layout) then
    Invalidate('source display layout changed');
  fSourceLayout := Sample.Layout;
  if PreviewDue then
  begin
    PreviewMonitor := fOptions.Monitor; W := fOptions.MaxWidth; H := fOptions.MaxHeight;
    if fPreviewIndependent then begin PreviewMonitor := fPreviewMonitor; W := fPreviewW; H := fPreviewH; end;
    S := SelectFrame(Sample,PreviewMonitor,W,H,PreviewFrame,PreviewArea);
    if (S = lsOk) and AccessAllowed then
      S := fPreview.Consume(PreviewFrame);
    if S <> lsOk then ClearFrameSink(fPreview);
    fNextPreview := NowMs + QWord(Max(1,1000 div PreviewRate));
  end;
  if not VideoDue then Exit(lsOk);
  S := SelectFrame(Sample, fOptions.Monitor, fOptions.MaxWidth,
    fOptions.MaxHeight, F, A, Layout);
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
  Inc(fSeq);
  F.Info.Sequence := fSeq;
  fFrame := F;
  fCaptureAt := NowMs;
  fFull := '';
  fArea := A;
  fSourceW := Sample.Frame.Info.Width;
  fSourceH := Sample.Frame.Info.Height;
  fLayout := Layout;
  if fOptions.EnableDelta then
    Require(fCache.Update(F,fEncoder,fTiles),'tile cache');
  Period := Max(1,1000 div fOptions.FPS);
  fNextCapture := NowMs + QWord(Period);
  Result := lsOk;
end;

function TLdSharing.Step: TLdStatus;
var
  I: Integer;
  P: TLdSharePeer;
  NeedVideo: Boolean;
  NowMs: QWord;
begin
  CheckOwnerOperation;
  if not fStarted or fClosed then Exit(lsClosed);
  fBusy := True;
  try
    try
      if not AccessAllowed then begin StopInternal('desktop access revoked'); Exit(lsDenied); end;
      if (fRevision <> nil) and (fRevision.Revision <> fNativeRevision) then
      begin
        fNativeRevision := fRevision.Revision;
        Invalidate('native revision changed');
      end;
      for P in fPeers do ReadPeer(P);
      for I := High(fPeers) downto 0 do
        if fPeers[I].Dead then RemoveAt(I,'connection or policy failure');
      NeedVideo := False;
      for P in fPeers do
        if P.Accepted and not P.WaitingAck then NeedVideo := True;
      NeedVideo := NeedVideo and not fPaused;
      NowMs := GetTickCount64;
      Result := Acquire(NowMs,NeedVideo);
      if not (Result in [lsOk,lsAgain]) then begin StopInternal('capture unavailable'); Exit; end;
      for P in fPeers do
      begin
        FlushPeer(P);
        if AccessAllowed then SchedulePeer(P,NowMs);
        FlushPeer(P);
      end;
      if not AccessAllowed then begin StopInternal('desktop access revoked'); Exit(lsDenied); end;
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
        StopInternal('internal error');
        Result := lsFailed;
      end;
    end;
  finally
    fBusy := False;
  end;
end;

end.

program LazDeskServer;

{$mode objfpc}
{$H+}
{$B-}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils,
  Classes,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.desktop.worker,
  lazdesk.platform.native,
  lazdesk.codec,
  lazdesk.codec.jpeg,
  lazdesk.codec.h264,
  lazdesk.input,
  lazdesk.clipboard,
  lazdesk.transport,
  lazdesk.transport.websocket,
  lazdesk.tunnel.websocket,
  mormot.core.base,
  mormot.crypt.factory,
  mormot.net.tunnel,
  lazdesk.security,
  lazdesk.security.mormot,
  lazdesk.session.types,
  lazdesk.desktop,
  lazdesk.cursor,
  lazdesk.recording,
  lazdesk.recording.session,
  lazdesk.metrics,
  lazdesk.sharing, lazdesk.settings, lazdesk.capture.selection;

type
  TStopThread = class(TThread)
  protected
    procedure Execute; override;
  end;

procedure TStopThread.Execute;
var
  S: string;
begin
  try
    ReadLn(S);
  except
  end;
end;

function Arg(const Name, DefaultValue: string): string;
var
  I: Integer;
  Prefix, S: string;
begin
  Prefix := '--' + Name + '=';
  for I := 1 to ParamCount do
  begin
    S := ParamStr(I);
    if Copy(S, 1, Length(Prefix)) = Prefix then
      Exit(Copy(S, Length(Prefix) + 1, MaxInt));
  end;
  Result := DefaultValue;
end;

function Flag(const Name: string): Boolean;
var
  I: Integer;
begin
  for I := 1 to ParamCount do
    if ParamStr(I) = '--' + Name then
      Exit(True);
  Result := False;
end;

procedure SessionDiagnostic(const Message: string);
begin
  WriteLn('Session: ', Message);
end;

procedure SyntheticWorkerFactory(const Options: TLdCaptureOptions;
  NeedClipboard: Boolean; out Services: TLdDesktopServices);
begin
  Services := Default(TLdDesktopServices);
  Services.Capture := CreateCapture(Options);
end;

procedure RunServer;
var
  Sharing: TLdSharing;
  SDKOptions: TLdSharingOptions;
  Stop: TStopThread;
  O: TLdCaptureOptions;
  Capture: ILdCapture;
  Encoder: ILdEncoder;
  JpegInfo: ILdJpegEncoderInfo;
  Input: ILdInputInjector;
  Clip: ILdClipboard;
  Listener: ILdListener;
  P: TLdPermissions;
  Token: RawByteString;
  Answer, Cert, Key, Name, Bind: string;
  UseTLS, UseTunnel, AllowUnverifiedSession, ThreadedNative, Synthetic: Boolean;
  Invite: ILdOpenDirectInvite;
  Admission: TLdAdmissionInfo;
  AdmissionID: QWord;
  TunnelSecret, RelaySecret: RawUtf8;
  SignCert, VerifyCert: ICryptCert;
  SessionID: TTunnelSession;
  Deadline, PeerID: QWord;
  PeerLimit, BudgetMiB: Integer;
  Budget: ILdQueueBudget;
  BudgetStats: TLdQueueBudgetStats;
  S: TLdStatus;
  C: TLdCodec;
  Displays: ILdDisplayProvider;
  Items: TLdDisplays;
  I: Integer;
  DesktopGuard: ILdDesktopGuard;
  Services: TLdDesktopServices;
  CursorProvider: ILdCursorProvider;
  GuardInfo: ILdDesktopGuardDiagnostics;
  Recorder: ILdSessionRecorder;
  Tracks: TLdRecordTracks;
  RecordName: string;
  RecorderAttached: Boolean;
  NextStats: QWord;
  Stats: TLdServerStats;
  WorkerMetrics: ILdDesktopWorkerMetrics;
  WorkerStats: TLdDesktopWorkerStats;
  QueueMetrics: ILdRecorderQueue;
  QueueStats: TLdRecorderQueueStats;
begin
  Sharing := nil;
  Stop := nil;
  AdmissionID := 0;
  RecorderAttached := False;
  NextStats := 0;
  try
    if Flag('help') then
    begin
      WriteLn('LazDeskServer --cert=server.crt --key=server.key [--bind=127.0.0.1] [--port=8443]');
      WriteLn('  --relay=HOST [--relay-port=8444]: outgoing mORMot2 OpenDirect tunnel, no local listener');
      WriteLn('  LAZDESK_RELAY_SECRET and LAZDESK_TUNNEL_SECRET: distinct 64-character random hex values');
      WriteLn('  --no-tls : explicit cleartext test mode (any bind address)');
      WriteLn('  --allow-unverified-session : accept unavailable OS session verification (any transport)');
      WriteLn('  --no-session-guard : Linux only; explicitly disable logind lock/session checks');
      WriteLn('  --backend=auto|gdi|dxgi|x11|wayland|sck|synthetic|synthetic-dual --monitor=0 --fps=10 --codec=jpeg|h264|raw|rle');
      WriteLn('  --min-fps=3 [--min-quality=45] : optional shared adaptive rate');
      WriteLn('  --full-frames (disable deltas), --sync-video (encode on owner thread)');
      WriteLn('  --async-capture (synthetic, Windows GDI/DXGI or X11; guard/input RPC may wait)');
      WriteLn('  --no-tile-cache --tile-size=256 --jpeg-threads=3 (1 = sequential)');
      WriteLn('  --jpeg-backend=auto|turbojpeg|pascal (auto falls back to FCL)');
      WriteLn('  --h264-encoder=auto --h264-device=DEVICE --h264-kbps=4000');
      WriteLn('  --control (explicitly grant input), --shared-control, --clipboard, --list-monitors');
      WriteLn('  --record=FILE.ldrec (JPEG Pascal), --record-mouse, --record-keys, --record-text');
      WriteLn('  --record-reuse-video (optional: reuse independent network JPEG frames)');
      WriteLn('  --max-peers=4 : listener/session limit (1..32; CLI tunnel mode one invitation)');
      WriteLn('  --resource-budget-mib=0 : shared retained-payload budget (0 = disabled; 1..4096 MiB)');
      WriteLn('  --stats : report media, ACK timings and retained payloads every five seconds');
      Exit;
    end;
    if Flag('list-monitors') then
    begin
      Displays := CreateNativeDisplays;
      Require(Displays.Displays(Items), 'Displays');
      for I := 0 to High(Items) do
        WriteLn(I, ': ', Items[I].Name, ' ', Items[I].PixelWidth, 'x', Items[I].PixelHeight);
      Exit;
    end;

    Cert := Arg('cert', '');
    Key := Arg('key', '');
    UseTLS := not Flag('no-tls');
    Bind := Arg('bind', '127.0.0.1');
    UseTunnel := Arg('relay', '') <> '';
    AllowUnverifiedSession := Flag('allow-unverified-session');
    if UseTunnel then
    begin
      if Flag('no-tls') then
        raise ELazDesk.Create('Tunnel mode does not accept --no-tls');
      RelaySecret := RawUtf8(GetEnvironmentVariable('LAZDESK_RELAY_SECRET'));
      TunnelSecret := RawUtf8(GetEnvironmentVariable('LAZDESK_TUNNEL_SECRET'));
      RequireHexSecret(RelaySecret, 'LAZDESK_RELAY_SECRET');
      RequireHexSecret(TunnelSecret, 'LAZDESK_TUNNEL_SECRET');
      if SameText(string(RelaySecret), string(TunnelSecret)) then
        raise ELazDesk.Create('Use independent relay and end-to-end secrets');
      LoadTunnelCertificatesFromEnvironment(SignCert, VerifyCert);
    end
    else if UseTLS then
    begin
      if not FileExists(Cert) or not FileExists(Key) then
        raise
          ELazDesk.Create('TLS certificate and private key required. Use --no-tls for cleartext testing.');
    end
    else
    begin
      WriteLn(StdErr, 'WARNING: cleartext WebSocket. Token, pixels, input and clipboard are not encrypted.');
      WriteLn(StdErr, 'Use only on an isolated, trusted test network.');
    end;

    PeerLimit := StrToInt(Arg('max-peers', '4'));
    if (PeerLimit < 1) or (PeerLimit > LDMaxPeers) then
      raise ELazDesk.Create('Invalid peer limit');
    BudgetMiB := StrToInt(Arg('resource-budget-mib', '0'));
    if (BudgetMiB < 0) or (BudgetMiB > 4096) then
      raise ELazDesk.Create('Invalid resource budget');
    if BudgetMiB > 0 then
      Budget := CreateQueueBudget(QWord(BudgetMiB) * 1024 * 1024);
    O := DefaultCaptureOptions;
    O.Backend := Arg('backend', 'auto');
    O.Monitor := StrToInt(Arg('monitor', '0'));
    O.FPS := StrToInt(Arg('fps', '10'));
    O.AllowInput := Flag('control');
    O.SeparateCursor := True;
    O.DisableSessionGuard := Flag('no-session-guard');
    if O.DisableSessionGuard then
    begin
      {$IFNDEF LINUX}
      raise ELazDesk.Create('--no-session-guard is supported only on Linux');
      {$ENDIF}
      if AllowUnverifiedSession then
        raise ELazDesk.Create('Choose either --no-session-guard or --allow-unverified-session');
    end;

    P := [lpView];
    if O.AllowInput then
      P := P + [lpKeyboard, lpMouse];
    if Flag('clipboard') then
      P := P + [lpClipboardRead, lpClipboardWrite];

    if O.DisableSessionGuard then
    begin
      WriteLn(StdErr, 'WARNING: Linux logind session guard disabled for this share.');
      WriteLn(StdErr, 'Locking the desktop, changing user or disconnecting RDP may not stop sharing.');
      WriteLn(StdErr, 'Press Enter in this terminal to revoke sharing before leaving the session.');
    end;
    if AllowUnverifiedSession then
    begin
      WriteLn(StdErr, 'WARNING: sharing may start without OS session/lock verification.');
      WriteLn(StdErr, 'A detected lock, revocation or loss of a verified session will still stop sharing.');
      WriteLn(StdErr, 'If verification is unavailable, locking or disconnecting may not stop sharing.');
      WriteLn(StdErr, 'Press Enter in this terminal to revoke sharing before leaving the session.');
    end;
    WriteLn('Sharing desktop from ', O.Backend, ', permissions mask ', PermissionBits(P), '.');
    WriteLn('Local operator: type SHARE to authorize this foreground server, then Enter to stop it.');
    ReadLn(Answer);
    if Answer <> 'SHARE' then
      Exit;

    Synthetic := SameText(O.Backend, 'synthetic') or SameText(O.Backend, 'synthetic-dual');
    ThreadedNative := Flag('async-capture') and not Synthetic;
    if Synthetic then
    begin
      if O.AllowInput or Flag('clipboard') then
        raise ELazDesk.Create('Synthetic sharing is view-only; use memory_session for mock input');
      if Flag('async-capture') then
        Capture := CreateDesktopWorker(O, @SyntheticWorkerFactory, False, False, False)
      else
        Capture := CreateCapture(O);
    end
    else
    begin
      Services := CreateNativeDesktopServices(O, Flag('clipboard'), ThreadedNative,
        AllowUnverifiedSession);
      Capture := Services.Capture;
      Input := Services.Input;
      Clip := Services.Clipboard;
      CursorProvider := Services.Cursor;
    end;

    if Supports(Capture, ILdDesktopGuard, DesktopGuard) then
    begin
      S := DesktopGuard.CheckAccess;
      if Supports(Capture, ILdDesktopGuardDiagnostics, GuardInfo) and
        (GuardInfo.GuardDiagnostic <> '') then
        WriteLn(StdErr, 'Session guard: ', GuardInfo.GuardDiagnostic);
      if S = lsUnsupported then
      begin
        if not AllowUnverifiedSession then
          raise ELazDesk.Create('OS lock/session check unavailable. Use --allow-unverified-session to accept incomplete verification, or --backend=synthetic');
        WriteLn(StdErr, 'WARNING: operating system lock/session status cannot be verified.');
      end
      else
        Require(S, 'Desktop access');
    end
    else if UseTunnel and not SameText(O.Backend, 'synthetic') and
      not SameText(O.Backend, 'synthetic-dual') then
      raise ELazDesk.Create('Tunnel mode requires a native desktop guard');

    Name := Arg('codec', 'jpeg');
    if Name = 'jpeg' then
      C := lcJpeg
    else if Name = 'h264' then
      C := lcH264
    else if Name = 'raw' then
      C := lcRaw
    else if Name = 'rle' then
      C := lcRle
    else
      raise ELazDesk.Create('Unknown codec');
    if C = lcH264 then
      Encoder := CreateH264Encoder(Arg('h264-encoder', 'auto'), Arg('h264-device', ''),
        O.FPS, StrToInt(Arg('h264-kbps', '4000')))
    else if C = lcJpeg then
      Encoder := CreateJpegEncoder(StrToInt(Arg('quality', '80')),
        StrToInt(Arg('jpeg-threads', '3')), ParseJpegBackend(Arg('jpeg-backend', 'auto')))
    else
      Encoder := CreateEncoder(C, StrToInt(Arg('quality', '80')));

    if Supports(Encoder, ILdJpegEncoderInfo, JpegInfo) then
      WriteLn('JPEG encoder: ', JpegInfo.ImplementationName);
    JpegInfo := nil;

    Token := RandomToken;
    if not UseTunnel then
      Listener := ListenWebSocket(Bind, Arg('port', '8443'), Cert, Key,
        RawByteString(GetEnvironmentVariable('LAZDESK_TLS_PASSWORD')), PeerLimit, UseTLS, Budget);

    SDKOptions := DefaultSharingOptions;
    SDKOptions.Capture := O;
    SDKOptions.Selection := Default(TLdShareOptions);  // preserve requested native resolution
    SDKOptions.Codec := C;
    SDKOptions.CaptureMaxFPS := O.FPS;
    SDKOptions.Stream.FPS := O.FPS;
    SDKOptions.Stream.Quality := 0;  // keep the explicitly created encoder's quality
    SDKOptions.AsyncEncoding := (C <> lcH264) and not Flag('sync-video');
    SDKOptions.Stream.EnableDamage := (C <> lcH264) and not Flag('full-frames');
    SDKOptions.Stream.EnableTileCache := SDKOptions.AsyncEncoding and SDKOptions.Stream.EnableDamage and
      not Flag('no-tile-cache');
    SDKOptions.TileSize := StrToInt(Arg('tile-size', '256'));
    SDKOptions.AllowUnverified := AllowUnverifiedSession;
    SDKOptions.AllowUnprotected := not UseTunnel and not UseTLS;
    SDKOptions.SharedControl := Flag('shared-control');
    SDKOptions.ResourceBudget := Budget;
    SDKOptions.MaxPeers := PeerLimit;
    if Synthetic then
      Sharing := TLdSharing.Create(Capture, SDKOptions, False)
    else
      Sharing := TLdSharing.Create(Services, SDKOptions, False);
    Deadline := GetTickCount64 + 15000;
    repeat
      S := Sharing.Step;
      if not (S in [lsOk, lsAgain, lsFull]) then
        Require(S, 'Initial capture');
      S := Sharing.Prepare;
      if S = lsOk then
        Break;
      if not (S in [lsAgain, lsFull]) then
        Require(S, 'Initial selection');
      Sleep(5);
    until GetTickCount64 >= Deadline;
    Require(S, 'Initial authorized sample');
    Sharing.StartConfiguredSharing(Encoder, CreateTokenAuthenticator(Token, P),
      CreateFixedAuthorization(P), Input, Clip, CursorProvider);
    if SDKOptions.SharedControl then
      WriteLn('Control policy: shared')
    else if O.AllowInput then
      WriteLn('Control policy: exclusive');
    Sharing.SetDiagnostic(@SessionDiagnostic);
    RecordName := Arg('record', '');
    if Flag('record-reuse-video') and ((RecordName = '') or (C <> lcJpeg)) then
      raise ELazDesk.Create('--record-reuse-video requires --record and JPEG video');
    if RecordName <> '' then
    begin
      if FileExists(RecordName) or FileExists(RecordName + '.part') then
        raise ELazDesk.Create('Recording file or partial file already exists');
      Tracks := [];
      if Flag('record-mouse') then
        Include(Tracks, rtMouse);
      if Flag('record-keys') then
        Include(Tracks, rtKeyboard);
      if Flag('record-text') then
        Include(Tracks, rtText);
      Recorder := CreateAsyncSessionRecorder(CreateSessionRecordingWriter(RecordName + '.part', Tracks),
        CreateJpegEncoder(80, 1, jbPascal), Tracks, True, 256, 128 * 1024 * 1024,
        Flag('record-reuse-video'), Budget);
      Sharing.StartSessionRecording(Recorder);
      RecorderAttached := True;
      WriteLn('Recording authorized sessions (unencrypted): ', RecordName);
      if Tracks <> [] then
        WriteLn('WARNING: explicitly selected input tracks may contain sensitive data.');
    end
    else if Flag('record-mouse') or Flag('record-keys') or Flag('record-text') then
      raise ELazDesk.Create('Input recording options require --record');
    if Arg('min-fps', '') <> '' then
      Sharing.EnableAdaptive(StrToInt(Arg('min-fps', '')), StrToInt(Arg('min-quality', '0')))
    else if Arg('min-quality', '') <> '' then
      raise ELazDesk.Create('--min-quality requires --min-fps');

    if UseTunnel then
    begin
      Invite := StartOpenDirect(RawUtf8(Arg('relay', '')),
        RawUtf8(Arg('relay-port', LD_TUNNEL_PORT)), RelaySecret, TunnelSecret,
        True, 0, SignCert, VerifyCert, Budget);
      Require(Sharing.QueueConnection(Invite as ILdConnectionAttempt, AdmissionID), 'Queue invitation');
      Deadline := GetTickCount64 + 30000;
      repeat
        S := Sharing.Step;
        if not (S in [lsOk, lsAgain, lsFull]) then
          Require(S, 'Prepare invitation');
        SessionID := Invite.Session;
        if SessionID <> 0 then
          Break;
        if Sharing.GetAdmission(AdmissionID, Admission) and (Admission.Status <> lsAgain) then
          raise ELazDesk.Create('Invitation: ' + Admission.Diagnostic);
        Sleep(5);
      until GetTickCount64 >= Deadline;
      if SessionID = 0 then
        raise ELazDesk.Create('Invitation preparation timeout');
      WriteLn('Outgoing encrypted OpenDirect tunnel: no local listener.');
      WriteLn('Relay session ID (valid for 120 seconds): ', SessionID);
    end
    else
    begin
      Sharing.SetListener(Listener);
      WriteLn('WebSocket endpoint: ', Bind, ':', Arg('port', '8443'),
        '/ldnext (subprotocol lazdesk-9, codec ', Name, ')');
      if UseTLS then
        WriteLn('Active TLS sharing.')
      else
        WriteLn('Active CLEARTEXT WebSocket sharing.');
    end;
    WriteLn('Process token (give only to authorized viewer over a trusted channel):');
    WriteLn(Token);
    WriteLn('Press Enter to revoke all sessions and stop.');
    Flush(Output);

    Stop := TStopThread.Create(True);
    Stop.FreeOnTerminate := False;
    Stop.Start;
    if UseTunnel then
    begin
      Deadline := GetTickCount64 + LD_TUNNEL_WAIT_MS;
      while not Stop.Finished and (Sharing.State in [shSharing, shPaused]) and
        (GetTickCount64 < Deadline) do
      begin
        S := Sharing.Step;
        if Sharing.TakeAdmission(AdmissionID, Admission) then
        begin
          if Admission.Status = lsOk then
          begin
            PeerID := Admission.PeerID;
            WriteLn('Tunnel established, peer ', PeerID, ' (local and remote TCP forwarding ports: 0).');
          end
          else
            WriteLn('Tunnel admission failed: ', Admission.Diagnostic);
          Break;
        end;
        if not (S in [lsOk, lsAgain, lsFull]) then
          Break;
        Sleep(5);
      end;
      Invite := nil;
      if Sharing.ClientCount = 0 then
      begin
        WriteLn('No authorized tunnel established; sharing stopped.');
        Sharing.StopSharing;
      end;
    end;
    while not Stop.Finished and (Sharing.State in [shSharing, shPaused]) do
    begin
      if UseTunnel and (Sharing.ClientCount = 0) then
      begin
        Sharing.StopSharing;
        Break;
      end;
      S := Sharing.Step;
      if Flag('stats') and (GetTickCount64 >= NextStats) then
      begin
        NextStats := GetTickCount64 + 5000;
        Stats := Sharing.Stats;
        WriteLn('Media: peers=', Stats.ActivePeers, ' pending=', Stats.OutstandingFrames,
          ' captures=', Stats.Captures, ' full=', Stats.FullFrames, ' delta=', Stats.DeltaFrames,
          ' bytes=', Stats.VideoBytes, ' capture-ms=', MeanMs(Stats.CaptureTime): 0: 1,
          ' encode-ms=', MeanMs(Stats.EncodeTime): 0: 1, ' ack-ms=', MeanMs(Stats.AckTime): 0: 1);
        WriteLn('Latency upper bounds (ms): capture-p95=', PercentileUpperMs(Stats.CaptureTime, 95),
          ' encode-p95=', PercentileUpperMs(Stats.EncodeTime, 95),
          ' ack-p95=', PercentileUpperMs(Stats.AckTime, 95),
          ' ack-p99=', PercentileUpperMs(Stats.AckTime, 99));
        WriteLn('Tile cache: retained=', Stats.TileCacheBytes, ' peak=', Stats.TileCachePeakBytes,
          ' budget-drops=', Stats.TileCacheBudgetDrops);
        if Budget <> nil then
        begin
          BudgetStats := Budget.Stats;
          WriteLn('Shared budget: used=', BudgetStats.Used, ' peak=', BudgetStats.Peak,
            ' limit=', BudgetStats.Limit);
        end;
        if Supports(Capture, ILdDesktopWorkerMetrics, WorkerMetrics) then
        begin
          WorkerStats := WorkerMetrics.WorkerStats;
          WriteLn('Native worker: acquisitions=', WorkerStats.CaptureTime.Count,
            ' capture-ms=', MeanMs(WorkerStats.CaptureTime): 0: 1,
            ' commands=', WorkerStats.CommandTime.Count,
            ' command-ms=', MeanMs(WorkerStats.CommandTime): 0: 1,
            ' capture-errors=', WorkerStats.CaptureFailures,
            ' command-errors=', WorkerStats.CommandFailures);
          WorkerMetrics := nil;
        end;
        if Supports(Recorder, ILdRecorderQueue, QueueMetrics) then
        begin
          QueueStats := QueueMetrics.QueueStats;
          WriteLn('Recording: ', StatusText(Recorder.LastStatus), ' pending=', QueueStats.PendingJobs,
            ' peak=', QueueStats.PeakJobs, ' bytes=', QueueStats.PendingBytes,
            ' peak-bytes=', QueueStats.PeakBytes);
          QueueMetrics := nil;
        end;
      end;
      if not (S in [lsOk, lsAgain, lsFull]) then
      begin
        WriteLn('Media status: ', StatusText(S));
        Sleep(250);
      end;
      Sleep(5);
    end;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, 'Error: ', E.Message);
      ExitCode := 1;
    end;
  end;

  if (Sharing <> nil) and (Sharing.State = shRevoked) then
    WriteLn('Sharing revoked; restart and authorize again.');
  if Sharing <> nil then
    Sharing.StopSharing;
  if Recorder <> nil then
  begin
    if RecorderAttached and (Sharing <> nil) then
      S := Sharing.SessionRecordingStatus
    else
      S := lsFailed;
    Recorder := nil;
    if (S = lsOk) and not FileExists(RecordName) and
       RenameFile(RecordName + '.part', RecordName) then
      WriteLn('Recording finalized: ', RecordName)
    else
    begin
      WriteLn(StdErr, 'Recording not published; partial file retained: ', StatusText(S));
      ExitCode := 1;
    end;
  end;
  Sharing.Free;
  if Invite <> nil then
    Invite.Cancel;
  Invite := nil;
  if Listener <> nil then
    Listener.Close;
  Listener := nil;
  Input := nil;
  Clip := nil;
  CursorProvider := nil;
  GuardInfo := nil;
  Services := Default(TLdDesktopServices);
  DesktopGuard := nil;
  if Capture <> nil then
    Capture.Close;
  Capture := nil;
  Encoder := nil;
  if Stop <> nil then
  begin
    if Stop.Finished then
      Stop.Free;
    {exception while ReadLn pending: process exits}
  end;
end;

begin
  RunServer;
end.

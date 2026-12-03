program LazDeskNextServer;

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
  lazdesk.capture.worker,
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
  mormot.net.tunnel,
  lazdesk.security,
  lazdesk.security.mormot,
  lazdesk.session,
  lazdesk.desktop,
  lazdesk.cursor;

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

procedure RunServer;
var
  Server: TLdRemoteServer;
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
  UseTLS, UseTunnel, AllowUnverifiedSession: Boolean;
  Tunnel: TLdWebSocketTunnel;
  TunnelSecret, RelaySecret: RawUtf8;
  SessionID: TTunnelSession;
  Deadline: QWord;
  S: TLdStatus;
  C: TLdCodec;
  Displays: ILdDisplayProvider;
  Items: TLdDisplays;
  I: Integer;
  DesktopGuard: ILdDesktopGuard;
  DesktopContext: ILdDesktopContext;
  CursorProvider: ILdCursorProvider;
  GuardInfo: ILdDesktopGuardDiagnostics;
begin
  Server := nil;
  Stop := nil;
  Tunnel := nil;
  try
    if Flag('help') then
    begin
      WriteLn('LazDeskNextServer --cert=server.crt --key=server.key [--bind=127.0.0.1] [--port=8443]');
      WriteLn('  --relay=HOST [--relay-port=8444]: outgoing mORMot2 OpenDirect tunnel, no local listener');
      WriteLn('  LAZDESK_RELAY_SECRET and LAZDESK_TUNNEL_SECRET: distinct 64-character random hex values');
      WriteLn('  --no-tls : explicit cleartext test mode (any bind address)');
      WriteLn('  --allow-unverified-session : accept unavailable OS session verification (any transport)');
      WriteLn('  --no-session-guard : Linux only; explicitly disable logind lock/session checks');
      WriteLn('  --backend=auto|gdi|dxgi|x11|wayland|sck|synthetic|synthetic-dual --monitor=0 --fps=10 --codec=jpeg|h264|raw|rle');
      WriteLn('  --min-fps=3 [--min-quality=45] : optional shared adaptive rate');
      WriteLn('  --full-frames (disable deltas), --sync-video (encode on owner thread)');
      WriteLn('  --async-capture (synthetic backend only)');
      WriteLn('  --no-tile-cache --tile-size=256 --jpeg-threads=3 (1 = sequential)');
      WriteLn('  --jpeg-backend=auto|turbojpeg|pascal (auto falls back to FCL)');
      WriteLn('  --h264-encoder=auto --h264-device=DEVICE --h264-kbps=4000');
      WriteLn('  --control (explicitly grant input), --shared-control, --clipboard, --list-monitors');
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

    if Flag('async-capture') then
    begin
      if not SameText(O.Backend, 'synthetic') then
        raise ELazDesk.Create('Async capture in remote server currently requires synthetic backend');
      Capture := CreateThreadedCapture(O);
    end
    else
      Capture := CreateCapture(O);
    if Supports(Capture, ILdDesktopContext, DesktopContext) then
      CursorProvider := CreateNativeCursor(DesktopContext);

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

    if O.AllowInput then
      Input := CreateNativeInput(Capture);
    if Flag('clipboard') then
      Clip := CreateNativeClipboard;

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
        RawByteString(GetEnvironmentVariable('LAZDESK_TLS_PASSWORD')), 4, UseTLS);

    Server := TLdRemoteServer.Create(Capture, Encoder, CreateTokenAuthenticator(Token, P),
      CreateFixedAuthorization(P), O.FPS, Input, Clip, not UseTunnel and not UseTLS);
    if Flag('shared-control') then
    begin
      if not O.AllowInput then
        raise ELazDesk.Create('--shared-control requires --control');
      Server.EnableSharedControl;
      WriteLn('Control policy: shared');
    end
    else if O.AllowInput then
      WriteLn('Control policy: exclusive');
    Server.OnDiagnostic := @SessionDiagnostic;
    // Even with logind disabled, keep the native guard for backend/topology checks.
    Server.SetDesktopGuard(DesktopGuard, AllowUnverifiedSession);
    Server.SetCursorProvider(CursorProvider);
    Server.EnableDamage(not Flag('full-frames'));
    if (C <> lcH264) and not Flag('sync-video') then
    begin
      Server.EnableAsyncEncoding(StrToInt(Arg('tile-size', '256')));
      if not Flag('full-frames') and not Flag('no-tile-cache') then
        Server.EnableTileCache;
    end;
    if Arg('min-fps', '') <> '' then
      Server.EnableAdaptive(StrToInt(Arg('min-fps', '')), StrToInt(Arg('min-quality', '0')))
    else if Arg('min-quality', '') <> '' then
      raise ELazDesk.Create('--min-quality requires --min-fps');

    if UseTunnel then
    begin
      Tunnel := TLdWebSocketTunnel.Create(RawUtf8(Arg('relay', '')),
        RawUtf8(Arg('relay-port', LD_TUNNEL_PORT)), RelaySecret, True);
      SessionID := Tunnel.PrepareAgent;
      WriteLn('Outgoing encrypted OpenDirect tunnel: no local listener.');
      WriteLn('Relay session ID (valid for 120 seconds): ', SessionID);
    end
    else
    begin
      Server.SetListener(Listener);
      WriteLn('WebSocket endpoint: ', Bind, ':', Arg('port', '8443'),
        '/ldnext (subprotocol lazdesk-next-7, codec ', Name, ')');
      if UseTLS then
        WriteLn('Active TLS sharing.')
      else
        WriteLn('Active CLEARTEXT WebSocket sharing.');
    end;
    WriteLn('Process token (give only to authorized viewer):');
    WriteLn(Token);
    WriteLn('Press Enter to revoke all sessions and stop.');
    Flush(Output);

    Stop := TStopThread.Create(True);
    Stop.FreeOnTerminate := False;
    Stop.Start;
    if UseTunnel then
    begin
      Deadline := GetTickCount64 + LD_TUNNEL_WAIT_MS;
      while not Stop.Finished and Tunnel.Alive and (GetTickCount64 < Deadline) do
      begin
        // Keep checking native consent and session state during rendezvous.
        if not DesktopAccessAllowed(DesktopGuard, AllowUnverifiedSession) then
          Break;
        if Tunnel.WaitForPeer(200) then
        begin
          Tunnel.OpenAgent(TunnelSecret);
          if not Stop.Finished and DesktopAccessAllowed(DesktopGuard, AllowUnverifiedSession) then
          begin
            Server.AddPeer(Tunnel.Transport);
            WriteLn('Tunnel established (local and remote TCP forwarding ports: 0).');
          end;
          Break;
        end;
      end;
      if Server.ClientCount = 0 then
      begin
        WriteLn('No authorized tunnel established; sharing stopped.');
        Server.StopSharing;
      end;
    end;
    while not Stop.Finished and not Server.Stopped do
    begin
      if UseTunnel and (not Tunnel.Alive or (Server.ClientCount = 0)) then
      begin
        Server.StopSharing;
        Break;
      end;
      S := Server.Step;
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

  if (Server <> nil) and Server.Stopped then
    WriteLn('Sharing revoked; restart and authorize again.');
  Server.Free;
  Tunnel.Free;
  if Listener <> nil then
    Listener.Close;
  Listener := nil;
  Input := nil;
  Clip := nil;
  CursorProvider := nil;
  GuardInfo := nil;
  DesktopContext := nil;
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

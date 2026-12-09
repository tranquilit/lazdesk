program opendirect;

{$mode objfpc}{$H+}{$B-}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils,
  mormot.core.base,
  mormot.core.interfaces,
  mormot.crypt.factory,
  mormot.soa.core,
  mormot.rest.client,
  mormot.rest.http.client,
  mormot.net.tunnel,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.options,
  lazdesk.sharing,
  lazdesk.viewer,
  lazdesk.render,
  lazdesk.renderer.ppm,
  lazdesk.security,
  lazdesk.transport,
  lazdesk.tunnel.websocket,
  lazdesk.transport.embedded,
  ld_cli;

/// The host owns the authenticated WebSocket, resolves the existing SOA service,
// and hands only a logical OpenDirect channel to the SDK. No OS capture or input.
procedure Run;
var
  Agent: Boolean;
  Host, Port, RelaySecret, Secret, ErrorText: RawUtf8;
  KeyPassword: SpiUtf8;
  FirstOption, PortNumber: Integer;
  Token: RawByteString;
  SignCert, VerifyCert: ICryptCert;
  Rest: TRestHttpClientWebsockets;
  AgentService: ITunnelAgent;
  ConsoleService: ITunnelConsole;
  Relay: ITunnelOpen;
  Tunnel: TTunnelLocal;
  Callback: ITunnelTransmit;
  SessionID: TTunnelSession;
  ID, Deadline: QWord;
  Connection: ILdConnection;
  Sharing: TLdSharing;
  Viewer: TLdViewer;
  SO: TLdOptions;
  Latest: TLdLatestFrame;
  Sink: ILdFrameSink;
  Frame: TLdFrame;
  Budget: ILdQueueBudget;
  S: TLdStatus;
  OutName: string;
  Registered: Boolean;
begin
  if (ParamCount = 0) or (ParamStr(1) = '--help') then
  begin
    WriteLn('opendirect agent relay-host port [OPTIONS]');
    WriteLn('opendirect console relay-host port session-id output.ppm [OPTIONS]');
    WriteLn('  Required: --relay-secret=HEX --tunnel-secret=HEX --token=TOKEN');
    WriteLn('  Optional mutual certificates: --tunnel-cert-algo=ALGO');
    WriteLn('    --tunnel-sign-cert=FILE --tunnel-verify-cert=FILE [--tunnel-key-password=VALUE]');
    WriteLn('  OpenDirect uses mORMot2 encryption, not TLS; omit all certificate options for secret-only mode.');
    Exit;
  end;
  if (ParamCount < 3) or ((ParamStr(1) <> 'agent') and (ParamStr(1) <> 'console')) then
    raise ELazDesk.Create('Invalid role or relay address; see --help');
  Agent := ParamStr(1) = 'agent';
  Host := RawUtf8(ParamStr(2));
  Port := RawUtf8(ParamStr(3));
  if (Host = '') or not TryStrToInt(string(Port), PortNumber) or
    (PortNumber < 1) or (PortNumber > 65535) then
    raise ELazDesk.Create('Invalid relay host or port');
  SessionID := 0;
  FirstOption := 4;
  if not Agent then
  begin
    if (ParamCount < 5) or not TryStrToQWord(ParamStr(4), ID) or
      (ID = 0) or (ID > High(TTunnelSession)) then
      raise ELazDesk.Create('Missing or invalid console session ID');
    SessionID := TTunnelSession(ID);
    OutName := ParamStr(5);
    if (OutName = '') or (Pos('--', OutName) = 1) or FileExists(OutName) or DirectoryExists(OutName) then
      raise ELazDesk.Create('Choose a new PPM output file');
    FirstOption := 6;
  end;
  CheckArguments(['relay-secret','tunnel-secret','token','tunnel-cert-algo',
    'tunnel-sign-cert','tunnel-verify-cert','tunnel-key-password'], [], FirstOption);
  RelaySecret := RawUtf8(CliRequired('relay-secret', FirstOption));
  Secret := RawUtf8(CliRequired('tunnel-secret', FirstOption));
  Token := RawByteString(CliRequired('token', FirstOption));
  RequireHexSecret(RelaySecret, 'Relay secret');
  RequireHexSecret(Secret, 'Tunnel secret');
  if SameText(string(RelaySecret), string(Secret)) then
    raise ELazDesk.Create('Use independent secrets');
  if (Length(Token) < 32) or (Length(Token) > 256) then
    raise ELazDesk.Create('Invitation token must be 32-256 bytes');
  KeyPassword := SpiUtf8(CliValue('tunnel-key-password', '', FirstOption));
  try
    LoadTunnelCertificates(RawUtf8(CliValue('tunnel-cert-algo', '', FirstOption)),
      CliValue('tunnel-sign-cert', '', FirstOption),
      CliValue('tunnel-verify-cert', '', FirstOption), KeyPassword, SignCert, VerifyCert);
  finally
    FillZero(RawByteString(KeyPassword));
  end;
  Rest := nil;
  Tunnel := nil;
  Sharing := nil;
  Viewer := nil;
  Registered := False;
  Budget := CreateQueueBudget(64 * 1024 * 1024);
  try
    // This block represents the host's existing network bootstrap, not the SDK.
    Rest := TRestHttpClientWebsockets.CreateWithOwnModel(Host, Port, LD_TUNNEL_ROOT,
      False, '', '', 10000, 10000, 10000);
    Rest.Settings^.ClientAutoUpgrade := False;
    Rest.Settings^.ClientRestoreCallbacks := False;
    ErrorText := Rest.WebSocketsUpgrade(RelayWebSocketKey(RelaySecret), False, []);
    if ErrorText <> '' then
      raise ELazDesk.Create('Host WebSocket upgrade failed');
    if not Rest.SetUser('User', RelaySecret) then
      raise ELazDesk.Create('Host authentication failed');
    if Agent then
    begin
      Rest.ServiceDefine(ITunnelAgent, sicShared);
      if not Rest.Resolve(ITunnelAgent, AgentService) then
        raise ELazDesk.Create('Agent service not available');
      Relay := AgentService;
      Tunnel := TTunnelLocalClient.Create(nil);
    end
    else
    begin
      Rest.ServiceDefine(ITunnelConsole, sicPerSession);
      if not Rest.Resolve(ITunnelConsole, ConsoleService) then
        raise ELazDesk.Create('Console service not available');
      Relay := ConsoleService;
      Tunnel := TTunnelLocalServer.Create(nil);
    end;
    Callback := Tunnel;
    if Agent then
    begin
      SessionID := Relay.TunnelPrepare(Callback);
      if SessionID = 0 then
        raise ELazDesk.Create('Prepare rejected');
      Registered := True;
      WriteLn('Relay session ID: ', SessionID);
      Flush(Output);
      if not Tunnel.WaitForHandshake(SessionID, LD_TUNNEL_WAIT_MS) then
        raise ELazDesk.Create('No console handshake before deadline');
    end
    else
    begin
      if not Relay.TunnelAccept(SessionID, Callback) then
        raise ELazDesk.Create('Accept rejected');
      Registered := True;
    end;
    // The host delegates the channel, not the WebSocket. Synchronous handshake
    // is intentional here; use a host network worker for interactive applications.
    Connection := OpenEmbeddedConnection(Tunnel, SessionID, Relay, Secret,
      SignCert, VerifyCert, Budget);
    Registered := False;
    // Callback and Relay remain retained by the connection, and by this host.
    if Agent then
    begin
      SO := DefaultOptions;
      SO.Backend := 'synthetic';
      Sharing := TLdSharing.Create(CreateSyntheticCapture(320,180),SO);
      Sharing.Start;
      Sharing.AddPeer(Connection,Token,'locally approved demo helper');
      Connection := nil;
      Deadline := GetTickCount64 + 30000;
      repeat
        S := Sharing.Step;
        if not (S in [lsOk, lsAgain, lsFull]) then
          Require(S, 'Share');
        if Sharing.ClientCount = 0 then
          Break;
        Sleep(5);
      until GetTickCount64 >= Deadline;
      Sharing.Stop;
    end
    else
    begin
      Latest := TLdLatestFrame.Create;
      Sink := Latest;
      Viewer := TLdViewer.Create(Sink);
      Viewer.Connect(Connection, Token);
      Connection := nil;
      Deadline := GetTickCount64 + 10000;
      repeat
        S := Viewer.Step;
        if not (S in [lsOk, lsAgain]) then
          Require(S, Viewer.LastError);
        if Latest.Snapshot(Frame) then
          Break;
        if GetTickCount64 >= Deadline then
          raise ELazDesk.Create('Frame timeout');
        Sleep(5);
      until False;
      SavePpm(OutName, Frame);
      Viewer.Disconnect;
    end;
    if not Rest.WebSocketsConnected then
      raise ELazDesk.Create('Host WebSocket is no longer connected');
    // Perform an actual SOA call after the LazDesk channel closed.
    Relay.TunnelInfo;
    WriteLn('LazDesk channel closed; host WebSocket remains usable.');
  finally
    Viewer.Free;
    Sharing.Free;
    if Connection <> nil then
      Connection.Close;
    Connection := nil;
    if Registered and (Relay <> nil) then
      try
        Relay.TunnelRollback(SessionID);
      except
      end;
    if Tunnel <> nil then
      try
        Tunnel.ClosePort;
      except
      end;
    Tunnel := nil;
    Relay := nil;
    AgentService := nil;
    ConsoleService := nil;
    try
      Rest.Free;
    finally
      Callback := nil;
    end;
  end;
end;

begin
  try
    Run;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      ExitCode := 1;
    end;
  end;
end.

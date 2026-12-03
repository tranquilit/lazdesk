program synthetic_share;

{$mode objfpc}
{$H+}
{$B-}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils,
  mormot.core.base,
  mormot.net.tunnel,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.codec,
  lazdesk.codec.jpeg,
  lazdesk.security,
  lazdesk.security.mormot,
  lazdesk.transport,
  lazdesk.transport.websocket,
  lazdesk.tunnel.websocket,
  lazdesk.session;

// Minimal network source: only synthetic pixels, never the real desktop.
// Both transport choices use exactly the same server and encoder.
procedure Run;
var
  Mode, Address, Port, Cert, KeyFile: string;
  RelaySecret, TunnelSecret: RawUtf8;
  Token: RawByteString;
  Options: TLdCaptureOptions;
  Capture: ILdCapture;
  Listener: ILdListener;
  Tunnel: TLdWebSocketTunnel;
  Server: TLdRemoteServer;
  SessionID: TTunnelSession;
  Deadline: QWord;
  Status: TLdStatus;
  Cleartext, TunnelMode: Boolean;
begin
  Mode := ParamStr(1);
  if ((Mode <> 'ws') and (Mode <> 'wss') and (Mode <> 'tunnel')) or
     (ParamCount < 3) then
  begin
    WriteLn('synthetic_share ws bind port');
    WriteLn('synthetic_share wss bind port certificate.pem key.pem');
    WriteLn('synthetic_share tunnel relay-host relay-port');
    WriteLn('JPEG Pascal, view-only synthetic dual-screen, bounded 120 s demo.');
    Exit;
  end;
  Address := ParamStr(2);
  Port := ParamStr(3);
  Cleartext := Mode = 'ws';
  TunnelMode := Mode = 'tunnel';
  if Mode = 'wss' then
  begin
    Cert := ParamStr(4);
    KeyFile := ParamStr(5);
    if not FileExists(Cert) or not FileExists(KeyFile) then
      raise ELazDesk.Create('TLS requires the certificate and private key');
  end;
  if Cleartext then
    WriteLn('WARNING: unencrypted test transport, including the token.');
  if TunnelMode then
  begin
    RelaySecret := RawUtf8(GetEnvironmentVariable('LAZDESK_RELAY_SECRET'));
    TunnelSecret := RawUtf8(GetEnvironmentVariable('LAZDESK_TUNNEL_SECRET'));
    RequireHexSecret(RelaySecret, 'LAZDESK_RELAY_SECRET');
    RequireHexSecret(TunnelSecret, 'LAZDESK_TUNNEL_SECRET');
    if SameText(string(RelaySecret), string(TunnelSecret)) then
      raise ELazDesk.Create('Use independent relay and tunnel secrets');
  end;

  Tunnel := nil;
  Server := nil;
  Options := DefaultCaptureOptions;
  Options.Backend := 'synthetic-dual';
  Capture := CreateCapture(Options);
  try
    Token := RandomToken;
    Server := TLdRemoteServer.Create(Capture,
      CreateJpegEncoder(80, 1, jbPascal),
      CreateTokenAuthenticator(Token, [lpView]),
      CreateFixedAuthorization([lpView]), 10, nil, nil, Cleartext);
    Server.EnableAsyncEncoding;
    Server.EnableTileCache;
    if TunnelMode then
    begin
      // No listener or port forwarding on this process.
      Tunnel := TLdWebSocketTunnel.Create(RawUtf8(Address), RawUtf8(Port),
        RelaySecret, True);
      SessionID := Tunnel.PrepareAgent;
      WriteLn('Relay session ID: ', SessionID);
    end
    else
    begin
      Listener := ListenWebSocket(Address, Port, Cert, KeyFile, '', 4,
        not Cleartext);
      Server.SetListener(Listener);
      WriteLn('Synthetic source listening on ', Address, ':', Port);
    end;
    WriteLn('Demo token (authorized viewer only): ', Token);
    WriteLn('Codec: JPEG. The example stops after 120 seconds of sharing.');
    Flush(Output);

    if TunnelMode then
    begin
      if not Tunnel.WaitForPeer(LD_TUNNEL_WAIT_MS) then
        raise ELazDesk.Create('Tunnel rendezvous timeout');
      Tunnel.OpenAgent(TunnelSecret);
      if not Tunnel.IsDirect then
        raise ELazDesk.Create('Expected OpenDirect without TCP forwarding');
      Server.AddPeer(Tunnel.Transport);
    end;

    Deadline := GetTickCount64 + 120000;
    while not Server.Stopped and (GetTickCount64 < Deadline) do
    begin
      if TunnelMode and (not Tunnel.Alive or (Server.ClientCount = 0)) then
        Break;
      Status := Server.Step;
      if not (Status in [lsOk, lsAgain, lsFull]) then
        Require(Status, 'server step');
      Sleep(5);
    end;
    WriteLn('Sharing finished.');
  finally
    // Destroy the session BEFORE its external transport owner.
    Server.Free;
    Listener := nil;
    Tunnel.Free;
    Capture.Close;
  end;
end;

begin
  try
    Run;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.Message);
      ExitCode := 1;
    end;
  end;
end.

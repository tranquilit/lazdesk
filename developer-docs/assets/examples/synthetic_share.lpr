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
  mormot.crypt.factory,
  mormot.net.tunnel,
  lazdesk.core,
  lazdesk.capture, lazdesk.capture.selection,
  lazdesk.codec,
  lazdesk.codec.jpeg,
  lazdesk.security,
  lazdesk.security.mormot,
  lazdesk.transport,
  lazdesk.transport.websocket,
  lazdesk.tunnel.websocket,
  lazdesk.session, lazdesk.sharing, lazdesk.settings;

// Minimal network source: only synthetic pixels, never the real desktop.
// Both transport choices use exactly the same server and encoder.
procedure Run;
var
  Mode, Address, Port, Cert, KeyFile: string;
  RelaySecret, TunnelSecret: RawUtf8;
  SignCert, VerifyCert: ICryptCert;
  Token: RawByteString;
  Options: TLdSharingOptions;
  Listener: ILdListener;
  Invite: ILdOpenDirectInvite;
  Sharing: TLdSharing;
  Admission: TLdAdmissionInfo;
  AdmissionID: QWord;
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
    WriteLn('Optional mutual certificates: see developer-docs/guides/tunnel-certificates.md.');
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
    LoadTunnelCertificatesFromEnvironment(SignCert, VerifyCert);
  end;

  Sharing := nil;
  Options := DefaultSharingOptions;
  Options.Capture.Backend := 'synthetic-dual';
  Options.CaptureMaxFPS := 10;
  Options.Stream.FPS := 10;
  Options.Selection := Default(TLdShareOptions);
  Options.AllowUnprotected := Cleartext;
  try
    Token := RandomToken;
    Sharing := TLdSharing.Create(Options);
    Deadline := GetTickCount64 + 5000;
    repeat
      Status := Sharing.Step;
      if not (Status in [lsOk, lsAgain, lsFull]) then
        Require(Status, 'Initial capture');
      Status := Sharing.Prepare;
      if Status = lsOk then
        Break;
      if Status <> lsAgain then
        Require(Status, 'Prepare');
      if GetTickCount64 >= Deadline then
        raise ELazDesk.Create('Capture timeout');
      Sleep(5);
    until False;
    Sharing.StartConfiguredSharing(CreateJpegEncoder(80, 1, jbPascal),
      CreateTokenAuthenticator(Token, [lpView]),
      CreateFixedAuthorization([lpView]));
    if TunnelMode then
    begin
      // No listener or port forwarding on this process.
      Invite := StartOpenDirect(RawUtf8(Address), RawUtf8(Port), RelaySecret, TunnelSecret,
        True, 0, SignCert, VerifyCert);
      Require(Sharing.QueueConnection(Invite as ILdConnectionAttempt, AdmissionID), 'Queue invitation');
      Deadline := GetTickCount64 + 30000;
      repeat
        Status := Sharing.Step;
        if not (Status in [lsOk, lsAgain, lsFull]) then
          Require(Status, 'Server step');
        SessionID := Invite.Session;
        if SessionID <> 0 then
          Break;
        if not Invite.Pending then
          raise ELazDesk.Create(Invite.LastError);
        Sleep(5);
      until GetTickCount64 >= Deadline;
      if SessionID = 0 then
      begin
        Invite.Cancel;
        raise ELazDesk.Create('Invitation timeout');
      end;
      WriteLn('Relay session ID: ', SessionID);
    end
    else
    begin
      Listener := ListenWebSocket(Address, Port, Cert, KeyFile, '', 4,
        not Cleartext);
      Sharing.SetListener(Listener);
      WriteLn('Synthetic source listening on ', Address, ':', Port);
    end;
    WriteLn('Demo token (authorized viewer only): ', Token);
    WriteLn('Codec: JPEG. The example stops after 120 seconds of sharing.');
    Flush(Output);

    if TunnelMode then
    begin
      Deadline := GetTickCount64 + LD_TUNNEL_WAIT_MS + 30000;
      repeat
        Status := Sharing.Step;
        if not (Status in [lsOk, lsAgain, lsFull]) then
          Require(Status, 'Server step');
        if Sharing.TakeAdmission(AdmissionID, Admission) then
          Break;
        if GetTickCount64 >= Deadline then
        begin
          Sharing.CancelAdmission(AdmissionID);
          raise ELazDesk.Create('Rendezvous timeout');
        end;
        Sleep(5);
      until False;
      Require(Admission.Status, Admission.Diagnostic);
      Invite := nil;
    end;

    Deadline := GetTickCount64 + 120000;
    while (Sharing.State in [shSharing, shPaused]) and (GetTickCount64 < Deadline) do
    begin
      if TunnelMode and (Sharing.ClientCount = 0) then
        Break;
      Status := Sharing.Step;
      if not (Status in [lsOk, lsAgain, lsFull]) then
        Require(Status, 'server step');
      Sleep(5);
    end;
    WriteLn('Sharing finished.');
  finally
    // Destroy the session BEFORE its external transport owner.
    Sharing.Free;
    Listener := nil;
    if Invite <> nil then
      Invite.Cancel;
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

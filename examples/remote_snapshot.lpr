program remote_snapshot;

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
  lazdesk.codec.jpeg,
  lazdesk.pipeline,
  lazdesk.protocol,
  lazdesk.transport, lazdesk.transport.buffered,
  lazdesk.transport.websocket,
  lazdesk.tunnel.websocket,
  lazdesk.session,
  lazdesk.renderer.ppm, lazdesk.viewer, lazdesk.settings;

function ParseCodec(const AName: string): TLdCodec;
begin
  if (AName = '') or SameText(AName, 'jpeg') then
    Exit(lcJpeg);
  if SameText(AName, 'raw') then
    Exit(lcRaw);
  if SameText(AName, 'rle') then
    Exit(lcRle);
  raise ELazDesk.Create('Choose raw, rle or jpeg');
end;

// This is the entire media/session side of a headless client. A host may
// pass any already connected transport, including OpenDirect or memory.
procedure ReceiveSnapshot(const Attempt: ILdConnectionAttempt;
  const Token: RawByteString; Codec: TLdCodec; AllowCleartext: Boolean);
var
  Client: TLdViewer;
  Options: TLdViewerOptions;
  Latest: TLdLatestFrame;
  Sink: ILdFrameSink;
  Frame: TLdFrame;
  Layout: TLdDisplayLayout;
  Item: TLdDisplay;
  Deadline: QWord;
  S: TLdStatus;
begin
  Latest := TLdLatestFrame.Create;
  Sink := Latest;
  Options := DefaultViewerOptions;
  Options.Codec := Codec;
  Options.AllowUnprotected := AllowCleartext;
  Client := TLdViewer.Create(Sink, Options);
  try
    Require(Client.BeginConnect(Attempt, Token), 'Connect viewer');
    Deadline := GetTickCount64 + 30000;
    repeat
      S := Client.Step;
      if not (S in [lsOk, lsAgain]) then
        raise ELazDesk.Create('Client: ' + Client.LastError.Message);
      if Latest.Snapshot(Frame) then
      begin
        SavePpm('remote.ppm', Frame);
        WriteLn('Received ', Frame.Info.Width, ' x ', Frame.Info.Height,
          ' -> ', ExpandFileName('remote.ppm'));
        if Client.DisplayLayout(Layout) then
        begin
          WriteLn('Desktop origin: ', Layout.Bounds.X, ', ', Layout.Bounds.Y);
          for Item in Layout.Items do
            WriteLn('Display ', Item.Id, ': ', Item.Name, ' ',
              Item.PixelWidth, ' x ', Item.PixelHeight);
        end;
        Exit;
      end;
      Sleep(5);
    until GetTickCount64 >= Deadline;
    raise ELazDesk.Create('No decoded frame before deadline');
  finally
    Client.Free;
  end;
end;

procedure Run;
var
  Mode, Host, Port: string;
  Token: RawByteString;
  Transport: ILdTransport;
  Attempt: ILdConnectionAttempt;
  Invite: ILdOpenDirectInvite;
  RelaySecret, TunnelSecret: RawUtf8;
  SignCert, VerifyCert: ICryptCert;
  SessionID: QWord;
  Codec: TLdCodec;
begin
  Mode := ParamStr(1);
  if ((Mode <> 'ws') and (Mode <> 'wss') and (Mode <> 'tunnel')) or
     (ParamCount < 3) then
  begin
    WriteLn('remote_snapshot ws host port [jpeg|raw|rle]');
    WriteLn('remote_snapshot wss host port CA.pem [jpeg|raw|rle]');
    WriteLn('remote_snapshot tunnel relay-host relay-port session-id [jpeg|raw|rle]');
    WriteLn('Optional mutual certificates: see developer-docs/guides/tunnel-certificates.md.');
    WriteLn('Set LAZDESK_DEMO_TOKEN to the current authorized source token.');
    Exit;
  end;
  Host := ParamStr(2);
  Port := ParamStr(3);
  Token := RawByteString(GetEnvironmentVariable('LAZDESK_DEMO_TOKEN'));
  if (Length(Token) < 32) or (Length(Token) > 256) then
    raise ELazDesk.Create('Set LAZDESK_DEMO_TOKEN');
  try
    if Mode = 'tunnel' then
    begin
      RelaySecret := RawUtf8(GetEnvironmentVariable('LAZDESK_RELAY_SECRET'));
      TunnelSecret := RawUtf8(GetEnvironmentVariable('LAZDESK_TUNNEL_SECRET'));
      RequireHexSecret(RelaySecret, 'LAZDESK_RELAY_SECRET');
      RequireHexSecret(TunnelSecret, 'LAZDESK_TUNNEL_SECRET');
      if SameText(string(RelaySecret), string(TunnelSecret)) then
        raise ELazDesk.Create('Use independent relay and tunnel secrets');
      LoadTunnelCertificatesFromEnvironment(SignCert, VerifyCert);
      if not TryStrToQWord(ParamStr(4), SessionID) or (SessionID = 0) or
         (SessionID > QWord(High(TTunnelSession))) then
        raise ELazDesk.Create('Invalid relay session ID');
      Codec := ParseCodec(ParamStr(5));
      Invite := StartOpenDirect(RawUtf8(Host), RawUtf8(Port), RelaySecret,
        TunnelSecret, False, TTunnelSession(SessionID), SignCert, VerifyCert);
      Attempt := Invite as ILdConnectionAttempt;
      Invite := nil;
    end
    else if Mode = 'wss' then
    begin
      if ParamCount < 4 then
        raise ELazDesk.Create('Provide the trusted CA file');
      Codec := ParseCodec(ParamStr(5));
      Transport := ConnectWebSocket(Host, Port, ParamStr(4), True);
    end
    else
    begin
      WriteLn('WARNING: explicit cleartext test connection.');
      Codec := ParseCodec(ParamStr(4));
      Transport := ConnectWebSocket(Host, Port, '', False);
    end;

    if Attempt = nil then
    begin
      Attempt := OwnConnectionAttempt(OwnTransport(Transport));
      Transport := nil;
    end;
    ReceiveSnapshot(Attempt, Token, Codec, Mode = 'ws');
  finally
    if Attempt <> nil then
      Attempt.Cancel;
    if Transport <> nil then
      Transport.Close;
    Attempt := nil;
    Transport := nil;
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

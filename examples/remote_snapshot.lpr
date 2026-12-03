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
  mormot.net.tunnel,
  lazdesk.core,
  lazdesk.codec.jpeg,
  lazdesk.pipeline,
  lazdesk.protocol,
  lazdesk.transport,
  lazdesk.transport.websocket,
  lazdesk.tunnel.websocket,
  lazdesk.session,
  lazdesk.renderer.ppm;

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
procedure ReceiveSnapshot(const Transport: ILdTransport;
  const Token: RawByteString; Codec: TLdCodec; AllowCleartext: Boolean);
var
  Client: TLdRemoteClient;
  Latest: TLdLatestFrame;
  Sink: ILdFrameSink;
  Frame: TLdFrame;
  Layout: TLdDisplayLayout;
  Item: TLdDisplay;
  Deadline: QWord;
begin
  Latest := TLdLatestFrame.Create;
  Sink := Latest;
  Client := TLdRemoteClient.Create(Transport, CreateProtocol, Sink,
    Token, Codec, [lpView], AllowCleartext);
  try
    Client.EnableAsyncDecoding;
    Deadline := GetTickCount64 + 15000;
    repeat
      if Client.Poll <> lsOk then
        raise ELazDesk.Create('Client: ' + Client.LastError);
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
  Tunnel: TLdWebSocketTunnel;
  RelaySecret, TunnelSecret: RawUtf8;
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
    WriteLn('Set LAZDESK_DEMO_TOKEN to the current authorized source token.');
    Exit;
  end;
  Host := ParamStr(2);
  Port := ParamStr(3);
  Token := RawByteString(GetEnvironmentVariable('LAZDESK_DEMO_TOKEN'));
  if (Length(Token) < 32) or (Length(Token) > 256) then
    raise ELazDesk.Create('Set LAZDESK_DEMO_TOKEN');
  Tunnel := nil;
  try
    if Mode = 'tunnel' then
    begin
      RelaySecret := RawUtf8(GetEnvironmentVariable('LAZDESK_RELAY_SECRET'));
      TunnelSecret := RawUtf8(GetEnvironmentVariable('LAZDESK_TUNNEL_SECRET'));
      RequireHexSecret(RelaySecret, 'LAZDESK_RELAY_SECRET');
      RequireHexSecret(TunnelSecret, 'LAZDESK_TUNNEL_SECRET');
      if SameText(string(RelaySecret), string(TunnelSecret)) then
        raise ELazDesk.Create('Use independent relay and tunnel secrets');
      if not TryStrToQWord(ParamStr(4), SessionID) or (SessionID = 0) or
         (SessionID > QWord(High(TTunnelSession))) then
        raise ELazDesk.Create('Invalid relay session ID');
      Codec := ParseCodec(ParamStr(5));
      Tunnel := TLdWebSocketTunnel.Create(RawUtf8(Host), RawUtf8(Port),
        RelaySecret, False);
      Tunnel.OpenConsole(TTunnelSession(SessionID), TunnelSecret);
      if not Tunnel.IsDirect then
        raise ELazDesk.Create('Expected OpenDirect without TCP forwarding');
      Transport := Tunnel.Transport;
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

    ReceiveSnapshot(Transport, Token, Codec, Mode = 'ws');
  finally
    if Transport <> nil then
      Transport.Close;
    Transport := nil;
    Tunnel.Free;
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

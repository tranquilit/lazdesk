program tutorial_session;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.capture, lazdesk.codec, lazdesk.codec.jpeg,
  lazdesk.input, lazdesk.clipboard, lazdesk.pipeline, lazdesk.protocol,
  lazdesk.security, lazdesk.transport, lazdesk.transport.memory,
  lazdesk.session.types, lazdesk.renderer.ppm, lazdesk.settings, lazdesk.sharing, lazdesk.viewer;

// A private, in-process demonstration. No sockets or native input injection.
const
  DemoToken = 'tutorial-private-memory-token-0001';
  DemoPermissions: TLdPermissions = [lpView, lpKeyboard, lpMouse,
    lpClipboardRead, lpClipboardWrite];

type
  TDemoInput = class(TInterfacedObject, ILdInputInjector)
  public
    function Inject(const Event: TLdInputEvent): TLdStatus;
    procedure ReleaseAll;
  end;

function TDemoInput.Inject(const Event: TLdInputEvent): TLdStatus;
begin
  WriteLn('Mock input: kind=', Ord(Event.Kind), ' code=', Event.Code,
    ' down=', Event.Down);
  Result := lsOk;
end;

procedure TDemoInput.ReleaseAll;
begin
  WriteLn('Mock release');
end;

procedure Diagnostic(const Message: string);
begin
  WriteLn('Session: ', Message);
end;

procedure Pump(Server: TLdSharing; Client: TLdViewer);
var
  S: TLdStatus;
begin
  S := Server.Step;
  if not (S in [lsOk, lsAgain, lsFull]) then
    Require(S, 'server step');
  S := Client.Poll;
  if S <> lsOk then
    raise ELazDesk.Create('Client: ' + Client.LastError.Message);
  S := Client.Present;
  if not (S in [lsOk, lsAgain, lsFull]) then
    Require(S, 'presentation');
  Sleep(5);
end;

procedure Run;
var
  Source: ILdCapture;
  Options: TLdCaptureOptions;
  Encoder: ILdEncoder;
  Input: ILdInputInjector;
  Clip: ILdClipboard;
  A, B: ILdTransport;
  Latest: TLdLatestFrame;
  Sink: ILdFrameSink;
  Server: TLdSharing;
  Client: TLdViewer;
  Frame: TLdFrame;
  Layout: TLdDisplayLayout;
  Receipt: TLdTextReceipt;
  Reply: RawByteString;
  Status: TLdStatus;
  Deadline: QWord;
  Stats: TLdServerStats;
  I: Integer;
  Shared, SyncVideo, FullFrames: Boolean;
  Codec: TLdCodec;
  SDK: TLdSharingOptions;
  VO: TLdViewerOptions;
  PeerID: QWord;
begin
  Shared := False;
  SyncVideo := False;
  FullFrames := False;
  Codec := lcJpeg;
  for I := 1 to ParamCount do
    if ParamStr(I) = '--shared-control' then
      Shared := True
    else if ParamStr(I) = '--sync-video' then
      SyncVideo := True
    else if ParamStr(I) = '--full-frames' then
      FullFrames := True
    else if ParamStr(I) = '--codec=raw' then
      Codec := lcRaw
    else if ParamStr(I) = '--codec=rle' then
      Codec := lcRle
    else if ParamStr(I) = '--codec=jpeg' then
      Codec := lcJpeg
    else
      raise ELazDesk.Create('Unknown tutorial argument: ' + ParamStr(I));

  // 1. Capture and encode. Link codec.jpeg to register JPEG decoding.
  Options := DefaultCaptureOptions;
  Options.Backend := 'synthetic-dual';
  Options.FPS := 10;
  Source := CreateCapture(Options);
  Server := nil;
  Client := nil;
  try
    if Codec = lcJpeg then
      Encoder := CreateJpegEncoder(80, 1, jbPascal)
    else
      Encoder := CreateEncoder(Codec);
    // 2. Grant explicit capabilities, with a mock backend.
    Input := TDemoInput.Create;
    Clip := CreateMemoryClipboard;
    Require(Clip.WriteText('Tutorial clipboard'), 'seed clipboard');
    SDK := DefaultSharingOptions;
    SDK.Capture := Options;
    SDK.Capture.AllowInput := True;
    SDK.Codec := Codec;
    SDK.Stream.Quality := 0;
    SDK.CaptureMaxFPS := Options.FPS;
    SDK.Stream.FPS := Options.FPS;
    SDK.SharedControl := Shared;
    SDK.AsyncEncoding := not SyncVideo;
    SDK.Stream.EnableDamage := not FullFrames;
    SDK.Stream.EnableTileCache := not SyncVideo and not FullFrames;
    Server := TLdSharing.Create(Source, SDK, False);
    Deadline := GetTickCount64 + 5000;
    repeat
      Status := Server.Step;
      if not (Status in [lsOk, lsAgain, lsFull]) then
        Require(Status, 'Prepare capture');
      if Server.Prepare = lsOk then
        Break;
      if GetTickCount64 >= Deadline then
        raise ELazDesk.Create('Capture timeout');
      Sleep(5);
    until False;
    Server.StartConfiguredSharing(Encoder,
      CreateTokenAuthenticator(DemoToken, DemoPermissions),
      CreateFixedAuthorization(DemoPermissions), Input, Clip);
    Server.SetDiagnostic(@Diagnostic);
    if Codec = lcJpeg then
      Server.EnableAdaptive(3, 45)
    else
      Server.EnableAdaptive(3);

    // 3. Connect an ordered, in-process transport and retain the frame sink.
    CreateMemoryPair(A, B, 32);
    Require(Server.TryAddConnection(OwnTransport(A), PeerID), 'Admit peer');
    Latest := TLdLatestFrame.Create;
    Sink := Latest;
    VO := DefaultViewerOptions;
    VO.Codec := Codec;
    VO.Requested := DemoPermissions;
    VO.StartControl := False;
    VO.AsyncDecoding := not SyncVideo;
    Client := TLdViewer.Create(Sink, VO);
    Client.Connect(OwnTransport(B), DemoToken);

    // 4. Pump both endpoints. Wait for a presented image and layout.
    Deadline := GetTickCount64 + 15000;
    repeat
      Pump(Server, Client);
      if (Client.State = ssActive) and Latest.Snapshot(Frame) and
         Client.DisplayLayout(Layout) then
        Break;
      if GetTickCount64 >= Deadline then
        raise ELazDesk.Create('Image/layout timeout');
    until False;
    SavePpm('tutorial-desktop.ppm', Frame);
    WriteLn('Displays: ', Length(Layout.Items));

    // 5. Acquire control and wait for the state reply, then commit text.
    Require(Client.RequestControl(True), 'request control');
    Deadline := GetTickCount64 + 10000;
    repeat
      Pump(Server, Client);
      if Client.ControlEnabled and not Client.DesktopPaused then
        Break;
      if GetTickCount64 >= Deadline then
        raise ELazDesk.Create('Control timeout');
    until False;
    Require(Client.SendText('.,/@' + #$C3#$A9), 'queue text');
    Deadline := GetTickCount64 + 10000;
    repeat
      Pump(Server, Client);
      if Client.TakeTextReceipt(Receipt) then
        Break;
      if GetTickCount64 >= Deadline then
        raise ELazDesk.Create('Receipt timeout');
    until False;
    Require(Receipt.Status, 'text result');
    WriteLn('Confirmed prefix: ', Receipt.Injected, '/', Receipt.Requested);

    // 6. Clipboard is a separate permission and transaction.
    Require(Client.RequestClipboardRead, 'clipboard request');
    Deadline := GetTickCount64 + 10000;
    repeat
      Pump(Server, Client);
      if Client.ClipboardReply(Status, Reply) then
        Break;
      if GetTickCount64 >= Deadline then
        raise ELazDesk.Create('Clipboard timeout');
    until False;
    Require(Status, 'clipboard response');
    if Reply <> 'Tutorial clipboard' then
      raise ELazDesk.Create('Unexpected clipboard reply');
    Require(Client.RequestControl(False), 'release control');
    Deadline := GetTickCount64 + 10000;
    repeat
      Pump(Server, Client);
      if not Client.ControlPending and not Client.ControlEnabled then
        Break;
      if GetTickCount64 >= Deadline then
        raise ELazDesk.Create('Release timeout');
    until False;
    Stats := Server.Stats;
    WriteLn('Captures=', Stats.Captures, ' full=', Stats.FullFrames,
      ' deltas=', Stats.DeltaFrames, ' FPS=', Stats.FPS);
  finally
    // 7. Destroy the client before releasing its sink/transport; stop server
    // before closing its source. Keep every native context on its owner thread.
    Client.Free;
    Server.Free;
    A := nil;
    B := nil;
    Sink := nil;
    Source.Close;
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

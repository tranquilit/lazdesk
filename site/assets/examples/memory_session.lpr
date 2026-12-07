program memory_session;

{$mode objfpc}
{$H+}
{$B-}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.codec,
  lazdesk.input,
  lazdesk.clipboard,
  lazdesk.pipeline,
  lazdesk.protocol,
  lazdesk.security,
  lazdesk.transport,
  lazdesk.transport.memory,
  lazdesk.session.types,
  lazdesk.settings,
  lazdesk.sharing,
  lazdesk.viewer,
  lazdesk.renderer.ppm;

const
  // A deliberately fixed token for a private in-process demo ONLY.
  DemoToken = 'in-process-demo-no-network-credential';
  DemoPermissions = [lpView, lpKeyboard, lpMouse, lpClipboardRead, lpClipboardWrite];

type
  // Replace this interface with a native injector only in an authorized host.
  // The example never sends a key or click to the operating system.
  TLogInput = class(TInterfacedObject, ILdInputInjector)
  public
    function Inject(const Event: TLdInputEvent): TLdStatus;
    procedure ReleaseAll;
  end;

function TLogInput.Inject(const Event: TLdInputEvent): TLdStatus;
begin
  WriteLn('Simulated input: kind=', Ord(Event.Kind), ' code=', Event.Code,
    ' down=', Event.Down, ' x=', Event.X, ' y=', Event.Y);
  Result := lsOk;
end;

procedure TLogInput.ReleaseAll;
begin
  WriteLn('Simulated release of held input');
end;

procedure Pump(Server: TLdSharing; First, Second: TLdViewer);
var
  Status: TLdStatus;
begin
  Status := Server.Step;
  if not (Status in [lsOk, lsAgain, lsFull]) then
    Require(Status, 'server step');
  if First <> nil then
    if First.Poll <> lsOk then
      raise ELazDesk.Create('First client: ' + First.LastError.Message);
  if Second <> nil then
    if Second.Poll <> lsOk then
      raise ELazDesk.Create('Second client: ' + Second.LastError.Message);
  Sleep(5);
end;

procedure WaitForImage(Server: TLdSharing; First, Second: TLdViewer;
  Latest: TLdLatestFrame; out Frame: TLdFrame);
var
  Deadline: QWord;
begin
  Deadline := GetTickCount64 + 5000;
  repeat
    Pump(Server, First, Second);
    if Latest.Snapshot(Frame) then
    begin
      Pump(Server, First, Second);  // process the video acknowledgement
      Exit;
    end;
  until GetTickCount64 >= Deadline;
  raise ELazDesk.Create('No image received before deadline');
end;

procedure Run;
var
  Server: TLdSharing;
  Controller, Observer: TLdViewer;
  ServerA, ClientA, ServerB, ClientB: ILdTransport;
  Capture: ILdCapture;
  Input: ILdInputInjector;
  Clipboard: ILdClipboard;
  ControllerLatest, ObserverLatest: TLdLatestFrame;
  ControllerSink, ObserverSink: ILdFrameSink;
  Frame: TLdFrame;
  Event: TLdInputEvent;
  Receipt: TLdTextReceipt;
  ReplyStatus: TLdStatus;
  ReplyText: RawByteString;
  Deadline, PeerID: QWord;
  Options: TLdSharingOptions;
  VO: TLdViewerOptions;
begin
  Server := nil;
  Controller := nil;
  Observer := nil;
  Capture := CreateSyntheticCapture(320, 200);
  try
    Input := TLogInput.Create;
    Clipboard := CreateMemoryClipboard;
    Require(Clipboard.WriteText('Clipboard inside this process'), 'clipboard seed');
    ControllerLatest := TLdLatestFrame.Create;
    ControllerSink := ControllerLatest;  // keeps the object alive
    ObserverLatest := TLdLatestFrame.Create;
    ObserverSink := ObserverLatest;

    Options := DefaultSharingOptions;
    Options.Capture.Backend := 'synthetic';
    Options.Capture.AllowInput := True;
    Options.Codec := lcRaw;
    Options.Stream.Quality := 0;
    Options.Stream.FPS := 20;
    Options.CaptureMaxFPS := 20;
    Options.TileSize := 64;
    Server := TLdSharing.Create(Capture, Options, False);
    Deadline := GetTickCount64 + 5000;
    repeat
      Pump(Server, nil, nil);
      if Server.Prepare = lsOk then
        Break;
      if GetTickCount64 >= Deadline then
        raise ELazDesk.Create('Capture timeout');
    until False;
    Server.StartSharing(CreateTokenAuthenticator(DemoToken, DemoPermissions),
      CreateFixedAuthorization(DemoPermissions), Input, Clipboard);
    VO := DefaultViewerOptions;
    VO.Codec := lcRaw;
    VO.Requested := DemoPermissions;
    VO.StartControl := True;
    VO.PresentMaxFPS := 0;

    CreateMemoryPair(ServerA, ClientA, 32);
    Require(Server.TryAddConnection(OwnTransport(ServerA), PeerID), 'Admit controller');
    Controller := TLdViewer.Create(ControllerSink, VO);
    Controller.Connect(OwnTransport(ClientA), DemoToken);
    WaitForImage(Server, Controller, nil, ControllerLatest, Frame);
    SavePpm('memory-controller.ppm', Frame);
    if not (lpKeyboard in Controller.Permissions) then
      raise ELazDesk.Create('Controller did not obtain keyboard permission');

    CreateMemoryPair(ServerB, ClientB, 32);
    Require(Server.TryAddConnection(OwnTransport(ServerB), PeerID), 'Admit observer');
    Observer := TLdViewer.Create(ObserverSink, VO);
    Observer.Connect(OwnTransport(ClientB), DemoToken);
    WaitForImage(Server, Controller, Observer, ObserverLatest, Frame);
    SavePpm('memory-observer.ppm', Frame);
    if lpKeyboard in Observer.Permissions then
      raise ELazDesk.Create('Second client should not obtain control');

    Event := Default(TLdInputEvent);
    Event.Kind := ikKey;
    Event.Code := 65;
    Event.Down := True;
    if Observer.SendInput(Event) <> lsDenied then
      raise ELazDesk.Create('Observer input was not denied');
    WriteLn('Second client is view-only for input.');

    // UTF-8 bytes for e-acute, following punctuation.
    Require(Controller.SendText('.,/@' + #$C3#$A9), 'Unicode request');
    Deadline := GetTickCount64 + 5000;
    repeat
      Pump(Server, Controller, Observer);
      if Controller.TakeTextReceipt(Receipt) then
        Break;
      if GetTickCount64 >= Deadline then
        raise ELazDesk.Create('Text receipt timeout');
    until False;
    Require(Receipt.Status, 'text receipt');
    if (Receipt.Requested <> 5) or (Receipt.Injected <> 5) then
      raise ELazDesk.Create('Unexpected receipt count');
    WriteLn('Text receipt: ', Receipt.Injected, '/', Receipt.Requested);

    Require(Controller.RequestClipboardRead, 'clipboard request');
    Deadline := GetTickCount64 + 5000;
    repeat
      Pump(Server, Controller, Observer);
      if Controller.ClipboardReply(ReplyStatus, ReplyText) then
        Break;
      if GetTickCount64 >= Deadline then
        raise ELazDesk.Create('Clipboard reply timeout');
    until False;
    Require(ReplyStatus, 'clipboard reply');
    if ReplyText <> 'Clipboard inside this process' then
      raise ELazDesk.Create('Unexpected clipboard reply');
    WriteLn('Clipboard: ', ReplyText);
    WriteLn('PASS: shared capture, two clients, permissions and Unicode, no sockets.');
  finally
    Observer.Free;
    Controller.Free;
    Server.Free;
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

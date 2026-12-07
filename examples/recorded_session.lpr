program recorded_session;

{$mode objfpc}{$H+}{$B-}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.capture, lazdesk.codec, lazdesk.pipeline,
  lazdesk.transport, lazdesk.transport.memory, lazdesk.protocol, lazdesk.security,
  lazdesk.input, lazdesk.clipboard, lazdesk.clipboard.sync, lazdesk.session.types, lazdesk.sharing, lazdesk.viewer, lazdesk.settings,
  lazdesk.recording, lazdesk.recording.session, lazdesk.metrics;

const
  DemoToken = 'recording-memory-demo-token-0001';
  Rights: TLdPermissions = [lpView, lpKeyboard, lpMouse, lpClipboardRead, lpClipboardWrite];
  ServerName = 'server-demo.ldrec';
  ViewerName = 'viewer-demo.ldrec';

type
  TDemoInput = class(TInterfacedObject, ILdInputInjector)
  public
    function Inject(const E: TLdInputEvent): TLdStatus;
    procedure ReleaseAll;
  end;

function TDemoInput.Inject(const E: TLdInputEvent): TLdStatus;
begin
  Result := lsOk;  // deliberately no native injection
end;

procedure TDemoInput.ReleaseAll;
begin
end;

procedure Run;
var
  Server: TLdSharing;
  Client: TLdViewer;
  A, B: ILdTransport;
  Local, Remote: ILdClipboard;
  Input: ILdInputInjector;
  Latest: TLdLatestFrame;
  Sink: ILdFrameSink;
  RO: TLdRecordingOptions;
  Options: TLdSharingOptions;
  VO: TLdViewerOptions;
  PeerID: QWord;
  F: TLdFrame;
  Receipt: TLdTextReceipt;
  Shortcut: TLdShortcutReceipt;
  Stats: TLdServerStats;
  SyncStats: TLdClipboardSyncStats;
  Text: RawByteString;
  E: TLdInputEvent;
  Deadline: QWord;
  S: TLdStatus;

  procedure Pump(Ms: Cardinal);
  var
    UntilMs: QWord;
  begin
    UntilMs := GetTickCount64 + Ms;
    repeat
      S := Server.Step;
      if not (S in [lsOk, lsAgain, lsFull]) then
        Require(S, 'server');
      Require(Client.Poll, 'viewer');
      Sleep(5);
    until GetTickCount64 >= UntilMs;
  end;

begin
  if FileExists(ServerName) or FileExists(ViewerName) or
     FileExists(ServerName + '.part') or FileExists(ViewerName + '.part') then
    raise ELazDesk.Create('Use an empty working directory');
  Server := nil;
  Client := nil;
  // These are fictional events; select only the tracks actually needed.
  RO := DefaultRecordingOptions;
  RO.Codec := lcRle;
  RO.Quality := 0;
  RO.Tracks := [rtMouse, rtKeyboard, rtText];
  try
    Local := CreateMemoryClipboard;
    Remote := CreateMemoryClipboard;
    Input := TDemoInput.Create;
    Latest := TLdLatestFrame.Create;
    Sink := Latest;
    CreateMemoryPair(A, B);
    Options := DefaultSharingOptions;
    Options.Capture.Backend := 'synthetic';
    Options.Capture.AllowInput := True;
    Options.Codec := lcRle;
    Options.Stream.Quality := 0;
    Options.CaptureMaxFPS := 10;
    Options.Stream.FPS := 10;
    Options.AsyncEncoding := False;
    Options.Stream.EnableTileCache := False;
    Server := TLdSharing.Create(CreateSyntheticCapture(320, 180), Options, True);
    Deadline := GetTickCount64 + 5000;
    repeat
      S := Server.Step;
      if not (S in [lsOk, lsAgain, lsFull]) then
        Require(S, 'Prepare capture');
      if Server.Prepare = lsOk then
        Break;
      if GetTickCount64 >= Deadline then
        raise ELazDesk.Create('Capture timeout');
      Sleep(5);
    until False;
    Server.StartSharing(CreateTokenAuthenticator(DemoToken, Rights),
      CreateFixedAuthorization(Rights), Input, Remote);
    Require(Server.TryAddConnection(OwnTransport(A), PeerID), 'Admit viewer');
    VO := DefaultViewerOptions;
    VO.Codec := lcRle;
    VO.Requested := Rights;
    VO.StartControl := True;
    VO.PresentMaxFPS := 0;
    Client := TLdViewer.Create(Sink, VO);
    Client.Connect(OwnTransport(B), DemoToken);
    Client.EnableClipboardSync(Local, [csToRemote, csFromRemote], 250);
    Deadline := GetTickCount64 + 5000;
    repeat
      Pump(25);
      SyncStats := Client.ClipboardSyncStats;
      if Latest.Snapshot(F) and (SyncStats.Reads > 0) then
        Break;
      if GetTickCount64 >= Deadline then
        raise ELazDesk.Create('Baseline timeout');
    until False;
    Server.StartSessionRecordingFile(ServerName + '.part', RO);
    Client.StartRecordingFile(ViewerName + '.part', RO);
    E := Default(TLdInputEvent);
    E.Kind := ikMove;
    E.X := 32768;
    E.Y := 32768;
    Require(Client.SendInput(E), 'move request');
    E.Kind := ikButton;
    E.Code := 1;
    E.Down := True;
    Require(Client.SendInput(E), 'button down');
    E.Down := False;
    Require(Client.SendInput(E), 'button up');
    Require(Client.SendText('Demo @'), 'text request');
    Deadline := GetTickCount64 + 5000;
    repeat
      Pump(25);
      if Client.TakeTextReceipt(Receipt) then
        Break;
      if GetTickCount64 >= Deadline then
        raise ELazDesk.Create('Receipt timeout');
    until False;
    Require(Receipt.Status, 'text result');
    Require(Client.SendShortcut([$11, $43]), 'grouped shortcut request');
    Deadline := GetTickCount64 + 5000;
    repeat
      Pump(25);
      if Client.TakeShortcutReceipt(Shortcut) then
        Break;
      if GetTickCount64 >= Deadline then
        raise ELazDesk.Create('Shortcut receipt timeout');
    until False;
    Require(Shortcut.Status, 'shortcut result');
    if Shortcut.Applied <> 4 then
      raise ELazDesk.Create('Incomplete shortcut');
    Require(Local.WriteText('Local demo text'), 'local clipboard change');
    Pump(1200);
    Require(Remote.ReadText(Text), 'remote clipboard read');
    if Text <> 'Local demo text' then
      raise ELazDesk.Create('Clipboard sync failed');
    Require(Remote.WriteText('Remote demo text'), 'remote clipboard change');
    Pump(1200);
    Require(Local.ReadText(Text), 'local clipboard read');
    if Text <> 'Remote demo text' then
      raise ELazDesk.Create('Reverse clipboard sync failed');
    Stats := Server.Stats;
    WriteLn('ACK samples: ', Stats.AckTime.Count, ', mean ms: ', MeanMs(Stats.AckTime): 0: 1);
    Require(Server.StopSessionRecording, 'server finish');
    Require(Client.StopRecording, 'viewer finish');
    Pump(100);  // session remains usable after stopping recording
    FreeAndNil(Client);
    FreeAndNil(Server);
    if not RenameFile(ServerName + '.part', ServerName) or
       not RenameFile(ViewerName + '.part', ViewerName) then
      raise ELazDesk.Create('Cannot publish recordings');
    WriteLn('Open ', ServerName, ' and ', ViewerName, ' with recording_viewer.lpi');
  finally
    Client.Free;
    Server.Free;
    // On exceptions, incomplete files remain .part; never claim completion.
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

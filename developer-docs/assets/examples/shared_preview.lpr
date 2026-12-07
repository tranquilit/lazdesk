program shared_preview;
{$mode objfpc}{$H+}{$B-}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.capture, lazdesk.capture.selection,
  lazdesk.sharing, lazdesk.settings, lazdesk.codec, lazdesk.pipeline, lazdesk.security,
  lazdesk.transport, lazdesk.transport.memory, lazdesk.session, lazdesk.viewer;

const
  Token = '01234567890123456789012345678901';  // local test fixture only

procedure Check(Value: Boolean; const Msg: string);
begin
  if not Value then
    raise ELazDesk.Create(Msg);
end;

procedure Run;
var
  Preview: ILdCapture;
  Selection: ILdCaptureSelection;
  SharingOptions: TLdSharingOptions;
  ViewerOptions: TLdViewerOptions;
  Options: TLdShareOptions;
  Live: TLdLiveSharingOptions;
  Sharing: TLdSharing;
  A, B, Rejected, RA, RB, RC: ILdTransport;
  ConnectionA, ConnectionB, Extra: ILdConnection;
  SinkA, SinkB: ILdFrameSink;
  ClientA, ClientB: TLdViewer;
  Layout: TLdDisplayLayout;
  Sample: TLdCaptureSample;
  Info: TLdPeerInfo;
  IDA, IDB, IDC, EpochA, EpochB, Deadline: QWord;

  procedure Pump;
  var
    S: TLdStatus;
  begin
    S := Sharing.Step;
    Check(S in [lsOk, lsAgain, lsFull], 'Sharing step: ' + StatusText(S));
    if ClientA <> nil then
      Require(ClientA.Step, 'Client A poll');
    if ClientB <> nil then
      Require(ClientB.Step, 'Client B poll');
    Sleep(2);
  end;

  function Showing(Client: TLdViewer; DisplayID: QWord): Boolean;
  var
    L: TLdDisplayLayout;
  begin
    Result := Client.DisplayLayout(L) and (Length(L.Items) = 1) and
      (L.Items[0].Id = DisplayID);
  end;

  procedure WaitForDisplay(DisplayID: QWord);
  begin
    Deadline := GetTickCount64 + 10000;
    repeat
      Pump;
      if Showing(ClientA, DisplayID) and
        ((ClientB = nil) or Showing(ClientB, DisplayID)) then
          Exit;
    until GetTickCount64 >= Deadline;
    raise ELazDesk.Create('Display transition timed out');
  end;

begin
  Sharing := nil;
  ClientA := nil;
  ClientB := nil;
  SharingOptions := DefaultSharingOptions(ppFluid);
  SharingOptions.Capture.Backend := 'synthetic-dual';
  SharingOptions.Codec := lcRaw;
  SharingOptions.Stream.Quality := 0;
  SharingOptions.AsyncEncoding := False;
  SharingOptions.Stream.EnableTileCache := False;
  SharingOptions.MaxPeers := 2;
  try
    Sharing := TLdSharing.Create(SharingOptions);
    Preview := Sharing.NewPreview;
    Selection := Preview as ILdCaptureSelection;
    Deadline := GetTickCount64 + 5000;
    repeat
      Pump;
      if Sharing.Layout(Layout) = lsOk then
        Break;
      Check(GetTickCount64 < Deadline, 'Capture timeout');
    until False;
    Check(Length(Layout.Items) = 2, 'Expected two synthetic displays');
    Options := Default(TLdShareOptions);
    Options.Kind := skDisplay;
    Options.DisplayID := Layout.Items[0].Id;
    Require(Selection.ApplyOptions(Options), 'Select preview');
    Live := Sharing.LiveOptions;
    Live.Selection := Options;
    Require(Sharing.ConfigureLive(Live), 'Apply initial share');
    Sharing.StartSharing(CreateTokenAuthenticator(Token, [lpView]),
      CreateFixedAuthorization([lpView]));
    CreateMemoryPair(A, RA, 32);
    CreateMemoryPair(B, RB, 32);
    ConnectionA := OwnTransport(A);
    ConnectionB := OwnTransport(B);
    Require(Sharing.TryAddConnection(ConnectionA, IDA), 'Add A');
    Require(Sharing.TryAddConnection(ConnectionB, IDB), 'Add B');
    Check((IDA <> 0) and (IDB <> IDA), 'Unique IDs');
    Check(Sharing.TryAddConnection(ConnectionA, IDC) = lsInvalid, 'Duplicate connection rejected');
    CreateMemoryPair(Rejected, RC, 32);
    Extra := OwnTransport(Rejected);
    Check(Sharing.TryAddConnection(Extra, IDC) = lsFull, 'Peer limit');
    Extra.Close;
    Extra := nil;
    ConnectionA := nil;
    ConnectionB := nil;
    Check(IDC = 0, 'Rejected peer ID');
    SinkA := TLdLatestFrame.Create;
    SinkB := TLdLatestFrame.Create;
    ViewerOptions := DefaultViewerOptions;
    ViewerOptions.Codec := lcRaw;
    ViewerOptions.AsyncDecoding := False;
    ViewerOptions.PresentMaxFPS := 0;
    ClientA := TLdViewer.Create(SinkA, ViewerOptions);
    ClientB := TLdViewer.Create(SinkB, ViewerOptions);
    ClientA.Connect(OwnTransport(RA), Token);
    ClientB.Connect(OwnTransport(RB), Token);
    WaitForDisplay(Options.DisplayID);
    EpochA := ClientA.DesktopEpoch;
    EpochB := ClientB.DesktopEpoch;
    Check(Sharing.GetPeerInfo(IDA, Info) and (Info.State = ssActive), 'Authenticated peer A');

    // Pending preview selection must not affect either remote client.
    Options.DisplayID := Layout.Items[1].Id;
    Require(Selection.ApplyOptions(Options), 'Pending preview');
    Require(AcquireSample(Preview, Sample), 'Preview sample');
    Check(Sample.Layout.Items[0].Id = Options.DisplayID, 'Preview on second display');
    Deadline := GetTickCount64 + 200;
    repeat
      Pump
    until GetTickCount64 >= Deadline;
    Check(Showing(ClientA, Layout.Items[0].Id) and Showing(ClientB, Layout.Items[0].Id),
      'Pending selection leaked to remote clients');
    Live := Sharing.LiveOptions;
    Live.Selection := Options;
    Require(Sharing.ConfigureLive(Live), 'Apply second display');
    WaitForDisplay(Options.DisplayID);
    Check((ClientA.DesktopEpoch > EpochA) and (ClientB.DesktopEpoch > EpochB), 'Both clients changed epoch');

    Sharing.PauseSharing;
    Deadline := GetTickCount64 + 5000;
    repeat
      Pump;
      if ClientA.DesktopPaused and ClientB.DesktopPaused then
        Break;
      Check(GetTickCount64 < Deadline, 'Pause timeout');
    until False;
    Check((ClientA.State = ssActive) and (ClientB.State = ssActive), 'Pause keeps sessions');
    Live := Sharing.LiveOptions;
    Live.Stream.FPS := 15;
    Live.Stream.EnableDamage := False;
    Live.CaptureMaxFPS := 15;
    Require(Sharing.ConfigureLive(Live), 'Change FPS and delta');
    Sharing.ResumeSharing;
    WaitForDisplay(Options.DisplayID);

    Require(Sharing.RemovePeer(IDA), 'Disconnect A');
    FreeAndNil(ClientA);
    Check(not Sharing.GetPeerInfo(IDA, Info), 'Peer A removed');
    Check(Sharing.GetPeerInfo(IDB, Info) and (Info.State = ssActive), 'Peer B remains active');
    Pump;
    Check(Showing(ClientB, Options.DisplayID), 'Peer B still receiving');
    FreeAndNil(ClientB);
    Sharing.StopSharing;
    Require(Sharing.Snapshot(Sample), 'Preview survives stopping share');
    WriteLn('PASS: independent preview, two peers, apply, pause/resume, reconfigure and remove');
  finally
    ClientB.Free;
    ClientA.Free;
    Sharing.Free;
    Selection := nil;
    Preview := nil;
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

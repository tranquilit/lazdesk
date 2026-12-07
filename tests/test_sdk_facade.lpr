program test_sdk_facade;
{$mode objfpc}{$H+}{$B-}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.capture, lazdesk.capture.selection,
  lazdesk.desktop.worker, lazdesk.clipboard, lazdesk.clipboard.sync,
  lazdesk.pipeline, lazdesk.settings, lazdesk.sharing, lazdesk.viewer,
  lazdesk.session.types, lazdesk.security, lazdesk.transport,
  lazdesk.transport.memory, lazdesk.transport.buffered, lazdesk.recording,
  lazdesk.recording.session;
const
  Token = '01234567890123456789012345678901';

type
  TDelayedAttempt = class(TInterfacedObject, ILdConnectionAttempt)
  private
    FConnection: ILdConnection;
    FDelay: Integer;
  public
    constructor Create(const Connection: ILdConnection; Delay: Integer);
    destructor Destroy; override;
    function TakeConnection(out Value: ILdConnection): TLdStatus;
    function LastError: string;
    procedure Cancel;
  end;
constructor TDelayedAttempt.Create(const Connection: ILdConnection; Delay: Integer);
begin
  inherited Create;
  FConnection := Connection;
  FDelay := Delay;
end;

destructor TDelayedAttempt.Destroy;
begin
  Cancel;
  inherited Destroy;
end;

function TDelayedAttempt.TakeConnection(out Value: ILdConnection): TLdStatus;
begin
  Value := nil;
  if FConnection = nil then
    Exit(lsClosed);
  if FDelay > 0 then
  begin
    Dec(FDelay);
    Exit(lsAgain);
  end;
  Value := FConnection;
  FConnection := nil;
  Result := lsOk;
end;

function TDelayedAttempt.LastError: string;
begin
  Result := '';
end;

procedure TDelayedAttempt.Cancel;
begin
  if FConnection <> nil then
    FConnection.Close;
  FConnection := nil;
end;

procedure Check(Condition: Boolean; const Msg: string);
begin
  if not Condition then
    raise ELazDesk.Create(Msg);
end;

procedure CheckRecording(const Name: string);
var
  Reader: ILdSessionRecordingReader;
  E: TLdRecordEvent;
  S: TLdStatus;
  N: Integer;
begin
  Reader := OpenSessionRecording(Name);
  Require(Reader.BuildIndex, 'Build index');
  Reader.Rewind;
  N := 0;
  repeat
    S := Reader.NextEvent(E);
    if S = lsClosed then
      Break;
    Require(S, 'Read SDK recording');
    if E.Kind = rkFrame then
      Inc(N);
    if E.Kind = rkEnd then
      Break;
  until False;
  Check(N > 0, 'Recording contains frames');
end;

procedure TestAttempt;
var
  A, B: ILdTransport;
  C, Extra: ILdConnection;
  Attempt: ILdConnectionAttempt;
begin
  CreateMemoryPair(A, B, 32);
  Attempt := OwnConnectionAttempt(OwnTransport(A));
  Require(Attempt.TakeConnection(C), 'Claim');
  Attempt.Cancel;
  Check(C.Connected, 'Claim survives cancellation');
  Check(Attempt.TakeConnection(Extra) = lsClosed, 'Single-use claim');
  C.Close;
end;

procedure TestFacade;
const
  Rights = [lpView, lpClipboardRead, lpClipboardWrite];
var
  Services: TLdDesktopServices;
  SO: TLdSharingOptions;
  VO: TLdViewerOptions;
  RO: TLdRecordingOptions;
  Sharing: TLdSharing;
  Viewer: TLdViewer;
  Preview: ILdCapture;
  PreviewSink, RemoteSink: ILdFrameSink;
  LocalImage, RemoteImage: TLdLatestFrame;
  Frame: TLdFrame;
  A, B, C, D: ILdTransport;
  Admission, Consumed: TLdAdmissionInfo;
  Peer: TLdPeerInfo;
  ID, Second, Deadline: QWord;
  Status: TLdStatus;
  LocalFile, SessionFile, ViewerFile: string;
  procedure Pump;
  begin
    Status := Sharing.Step;
    Check(Status in [lsOk, lsAgain, lsFull], 'Sharing step: ' + StatusText(Status));
    Status := Viewer.Step;
    Check(Status in [lsOk, lsAgain], 'Viewer step: ' + StatusText(Status));
    Sleep(2);
  end;
  function NewFile: string;
  begin
    Result := GetTempFileName(GetTempDir(False), 'lds');
    if FileExists(Result) then
      Check(DeleteFile(Result), 'Remove temporary placeholder');
  end;
begin
  Sharing := nil;
  Viewer := nil;
  LocalFile := '';
  SessionFile := '';
  ViewerFile := '';
  Services := Default(TLdDesktopServices);
  Services.Capture := CreateSyntheticCapture(64, 48);
  Services.Clipboard := CreateMemoryClipboard;
  SO := DefaultSharingOptions;
  SO.Capture.Backend := 'synthetic';
  SO.CaptureMaxFPS := 30;
  SO.Stream.FPS := 30;
  SO.PreviewMaxFPS := 30;
  SO.Selection := Default(TLdShareOptions);
  SO.Preview := SO.Selection;
  SO.Codec := lcRaw;
  SO.Stream.Quality := 0;
  SO.AsyncEncoding := False;
  SO.Stream.EnableTileCache := False;
  SO.MaxPeers := 1;
  try
    Sharing := TLdSharing.Create(Services, SO, True);
    LocalImage := TLdLatestFrame.Create;
    PreviewSink := LocalImage;
    Preview := Sharing.CreatePreview(PreviewSink);
    Require(Sharing.Step, 'Initial capture');
    Require(Sharing.Prepare, 'SDK ready');
    Check(LocalImage.Snapshot(Frame), 'Managed preview');
    Require(Sharing.EnablePreview(Preview, False), 'Disable preview');
    Check(not LocalImage.Snapshot(Frame), 'Preview cleared');
    Require(Sharing.SetPreviewFPS(Preview, 30), 'Preview cadence');
    Require(Sharing.EnablePreview(Preview, True), 'Enable preview');
    Require(Sharing.ConfigurePreview(Preview, SO.Preview), 'Preview selection');
    Require(Sharing.RefreshPreview(Preview), 'Preview refresh');
    Sharing.StartDesktopSharing(CreateTokenAuthenticator(Token, Rights), CreateFixedAuthorization(Rights));
    RemoteImage := TLdLatestFrame.Create;
    RemoteSink := RemoteImage;
    VO := DefaultViewerOptions;
    VO.Codec := lcRaw;
    VO.Requested := Rights;
    VO.AsyncDecoding := False;
    VO.PresentMaxFPS := 0;
    Viewer := TLdViewer.Create(RemoteSink, VO);
    CreateMemoryPair(A, B, 32);
    Require(Sharing.QueueConnection(TDelayedAttempt.Create(OwnTransport(A), 3), ID), 'Queue');
    Check(Sharing.GetAdmission(ID, Admission) and (Admission.Status = lsAgain), 'Pending admission');
    Check(not Sharing.TakeAdmission(ID, Admission), 'Pending result cannot be taken');
    Require(Viewer.BeginConnect(TDelayedAttempt.Create(OwnTransport(B), 3), Token), 'Begin connect');
    Check(Viewer.ConnectionState = vsConnecting, 'Opening state');
    Check(Viewer.Present = lsAgain, 'Presentation while connecting');
    Deadline := GetTickCount64 + 5000;
    repeat
      Pump;
      if (Viewer.ConnectionState = vsConnected) and RemoteImage.Snapshot(Frame) then
        Break;
      Check(GetTickCount64 < Deadline, 'Authentication and frame timeout');
    until False;
    Check(Sharing.TakeAdmission(ID, Admission), 'Completed admission');
    Require(Admission.Status, 'Admission result');
    Check(not Sharing.TakeAdmission(ID, Consumed), 'Result consumed');
    Check(Sharing.GetPeerInfo(Admission.PeerID, Peer) and (Peer.State = ssActive), 'Authenticated peer');
    Check(Viewer.Permissions = Rights, 'Granted rights');
    Viewer.EnableClipboardSync(CreateMemoryClipboard, [csToRemote], 250);
    Check(Viewer.RequestClipboardRead = lsDenied, 'Clipboard API exclusive');
    CreateMemoryPair(C, D, 32);
    Require(Sharing.QueueConnection(TDelayedAttempt.Create(OwnTransport(C), 100), Second), 'Queue cancellation');
    Require(Sharing.CancelAdmission(Second), 'Cancel admission');
    Check(Sharing.TakeAdmission(Second, Admission) and (Admission.Status = lsClosed), 'Cancellation result');
    Check(not C.Connected, 'Cancelled connection closed');
    CreateMemoryPair(C, D, 32);
    Require(Sharing.QueueConnection(OwnConnectionAttempt(OwnTransport(C)), Second), 'Queue over limit');
    Pump;
    Check(Sharing.TakeAdmission(Second, Admission) and (Admission.Status = lsFull), 'Peer limit result');
    Check(not C.Connected, 'Rejected connection closed');
    RO := DefaultRecordingOptions;
    RO.Codec := lcRaw;
    RO.Quality := 0;
    RO.Async := False;
    RO.Differential := False;
    LocalFile := NewFile;
    SessionFile := NewFile;
    ViewerFile := NewFile;
    Sharing.StartRecordingFile(LocalFile, RO, 30, SO.Selection);
    Sharing.StartSessionRecordingFile(SessionFile, RO);
    Viewer.StartRecordingFile(ViewerFile, RO);
    Deadline := GetTickCount64 + 800;
    repeat
      Pump
    until GetTickCount64 >= Deadline;
    Require(Viewer.StopRecording, 'Viewer recording');
    Sharing.StopSharing;
    Check(not Sharing.SessionRecording, 'Session recorder detached');
    Require(Sharing.SessionRecordingStatus, 'Session recording finalized');
    Check(Sharing.Recording, 'Independent recording survives stop');
    Require(Sharing.StopRecording, 'Independent recording finalized');
    CheckRecording(LocalFile);
    CheckRecording(SessionFile);
    CheckRecording(ViewerFile);
    Sharing.RemovePreview(Preview);
    Check(Sharing.EnablePreview(Preview, True) = lsInvalid, 'Removed preview');
    Viewer.Disconnect;
    Check(Viewer.ConnectionState = vsDisconnected, 'Disconnected state');
  finally
    Viewer.Free;
    Sharing.Free;
    if LocalFile <> '' then
      DeleteFile(LocalFile);
    if SessionFile <> '' then
      DeleteFile(SessionFile);
    if ViewerFile <> '' then
      DeleteFile(ViewerFile);
  end;
end;
begin
  try
    TestAttempt;
    TestFacade;
    WriteLn('PASS: SDK lifecycle, admission, preview, recording and clipboard');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      ExitCode := 1;
    end;
  end;
end.

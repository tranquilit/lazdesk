program sdk_admissions;

{$mode objfpc}{$H+}{$B-}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils,
  lazdesk.core,
  lazdesk.capture,
  lazdesk.settings,
  lazdesk.sharing,
  lazdesk.viewer,
  lazdesk.pipeline,
  lazdesk.security,
  lazdesk.transport,
  lazdesk.transport.memory,
  lazdesk.session.types;

const
  /// Private in-process fixture, never a network credential.
  DemoToken = 'sdk-admissions-private-fixture-001';

type
  /// Owner-thread mock rendezvous. A real host would poll its own authenticated
  // invitation service instead of a monotonic clock. The connection is taken once.
  TDelayedAttempt = class(TInterfacedObject, ILdConnectionAttempt)
  private
    FConnection: ILdConnection;
    FReadyAt: QWord;
    FError: string;
  public
    constructor Create(const Value: ILdConnection; DelayMS: Cardinal);
    destructor Destroy; override;
    function TakeConnection(out Value: ILdConnection): TLdStatus;
    function LastError: string;
    procedure Cancel;
  end;

constructor TDelayedAttempt.Create(const Value: ILdConnection; DelayMS: Cardinal);
begin
  inherited Create;
  FConnection := Value;
  FReadyAt := GetTickCount64 + DelayMS;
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
  if GetTickCount64 < FReadyAt then
    Exit(lsAgain);
  Value := FConnection;
  FConnection := nil;
  Result := lsOk;
end;

function TDelayedAttempt.LastError: string;
begin
  Result := FError;
end;

procedure TDelayedAttempt.Cancel;
begin
  if FConnection = nil then
    Exit;
  FError := 'Cancelled by host';
  FConnection.Close;
  FConnection := nil;
end;

procedure Check(Value: Boolean; const Diagnostic: string);
begin
  if not Value then
    raise ELazDesk.Create(Diagnostic);
end;

procedure Run;
var
  Sharing: TLdSharing;
  Viewer: TLdViewer;
  SO: TLdSharingOptions;
  VO: TLdViewerOptions;
  Sink: ILdFrameSink;
  Latest: TLdLatestFrame;
  A, B, C, D: ILdTransport;
  Incoming, Outgoing, Cancelled, Rejected: ILdConnectionAttempt;
  AdmissionID, CancelID, RejectID, PeerID, Deadline: QWord;
  Info: TLdAdmissionInfo;
  Peer: TLdPeerInfo;
  Frame: TLdFrame;
  S: TLdStatus;

  procedure Pump;
  begin
    S := Sharing.Step;
    Check(S in [lsOk, lsAgain, lsFull], 'Sharing: ' + StatusText(S));
    if Viewer <> nil then
    begin
      S := Viewer.Step;
      Check(S in [lsOk, lsAgain], 'Viewer: ' + Viewer.LastError.Message);
    end;
    Sleep(5);
  end;

begin
  Sharing := nil;
  Viewer := nil;
  PeerID := 0;
  SO := DefaultSharingOptions(ppEconomy);
  SO.Capture.Backend := 'synthetic';
  SO.Codec := lcRle;
  SO.Stream.Quality := 0;
  SO.MaxPeers := 1;
  SO.ResourceBudget := CreateQueueBudget(32 * 1024 * 1024);
  try
    Sharing := TLdSharing.Create(CreateSyntheticCapture(320, 180), SO, True);
    Deadline := GetTickCount64 + 5000;
    repeat
      Pump;
      if Sharing.Prepare = lsOk then
        Break;
      Check(GetTickCount64 < Deadline, 'Capture timeout');
    until False;
    Sharing.StartSharing(CreateTokenAuthenticator(DemoToken, [lpView]),
      CreateFixedAuthorization([lpView]));

    CreateMemoryPair(A, B, 32);
    Incoming := TDelayedAttempt.Create(OwnTransport(A), 100);
    Outgoing := TDelayedAttempt.Create(OwnTransport(B), 200);
    Require(Sharing.QueueConnection(Incoming, AdmissionID), 'Queue incoming');
    VO := DefaultViewerOptions;
    VO.Codec := lcRle;
    VO.PresentMaxFPS := 0;
    Latest := TLdLatestFrame.Create;
    Sink := Latest;
    Viewer := TLdViewer.Create(Sink, VO);
    Require(Viewer.BeginConnect(Outgoing, DemoToken), 'Queue outgoing');

    CreateMemoryPair(C, D, 8);
    Cancelled := TDelayedAttempt.Create(OwnTransport(C), 1000);
    Require(Sharing.QueueConnection(Cancelled, CancelID), 'Queue cancellation');
    Require(Sharing.CancelAdmission(CancelID), 'Cancel admission');
    Check(Sharing.TakeAdmission(CancelID, Info) and (Info.Status = lsClosed),
      'Expected cancelled result');
    Check(not D.Connected, 'Cancelled channel was not closed');
    C := nil;
    D := nil;

    Deadline := GetTickCount64 + 10000;
    repeat
      Pump;
      if Sharing.TakeAdmission(AdmissionID, Info) then
      begin
        Require(Info.Status, 'Admission');
        PeerID := Info.PeerID;
        Break;
      end;
      Check(GetTickCount64 < Deadline, 'Admission timeout');
    until False;
    Incoming.Cancel;  // already transferred: must not close the live peer
    Outgoing := nil;
    Deadline := GetTickCount64 + 10000;
    repeat
      Pump;
      if (Viewer.ConnectionState = vsConnected) and Latest.Snapshot(Frame) and
        Sharing.GetPeerInfo(PeerID, Peer) and (Peer.State = ssActive) then
          Break;
      Check(GetTickCount64 < Deadline, 'Authentication or video timeout');
    until False;

    CreateMemoryPair(C, D, 8);
    Rejected := TDelayedAttempt.Create(OwnTransport(C), 0);
    Require(Sharing.QueueConnection(Rejected, RejectID), 'Queue extra peer');
    Deadline := GetTickCount64 + 5000;
    repeat
      Pump;
      if Sharing.TakeAdmission(RejectID, Info) then
        Break;
      Check(GetTickCount64 < Deadline, 'Rejection timeout');
    until False;
    Check(Info.Status = lsFull, 'Expected peer limit');
    Check(Sharing.GetPeerInfo(PeerID, Peer) and (Peer.State = ssActive),
      'Existing peer must survive rejection');
    Require(Sharing.RemovePeer(PeerID), 'Remove peer');
    Check(Sharing.ClientCount = 0, 'Peer still admitted');
    Viewer.Disconnect;
    WriteLn('PASS: custom rendezvous, cancellation, peer limit, ownership and authentication');
  finally
    Viewer.Free;
    Sharing.Free;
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

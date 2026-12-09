program test_sharing_status;

{$mode objfpc}{$H+}{$B-}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Classes, SysUtils, lazdesk.core, lazdesk.options, lazdesk.capture,
  lazdesk.desktop, lazdesk.render, lazdesk.sharing;

type
  TStatusReader = class(TThread)
  private
    fSharing: TLdSharing;
  protected
    procedure Execute; override;
  public
    Seen: TLdSharingStatus;
    constructor Create(Sharing: TLdSharing);
  end;

  TProbeCapture = class(TInterfacedObject, ILdCapture, ILdDesktopGuard)
  public
    Sharing: TLdSharing;
    GuardResult, NextResult: TLdStatus;
    StartSeen, StopSeen: TLdSharingStatus;
    CloseCount: Integer;
    RaiseOnGuard, RaiseOnClose, ReentryRejected: Boolean;
    function CheckAccess: TLdStatus;
    function Next(out Frame: TLdFrame): TLdStatus;
    function Backend: string;
    function Capabilities: TLdCapabilities;
    procedure Close;
  end;

procedure Check(Value: Boolean; const Why: string);
begin
  if not Value then raise Exception.Create(Why);
end;

constructor TStatusReader.Create(Sharing: TLdSharing);
begin
  inherited Create(True);
  fSharing := Sharing;
end;

procedure TStatusReader.Execute;
begin
  Seen := fSharing.Status;
end;

function ReadOnWorker(Sharing: TLdSharing): TLdSharingStatus;
var
  Reader: TStatusReader;
begin
  Reader := TStatusReader.Create(Sharing);
  try
    Reader.Start;
    Reader.WaitFor;
    Result := Reader.Seen;
  finally
    Reader.Free;
  end;
end;

function TProbeCapture.CheckAccess: TLdStatus;
begin
  if Sharing.Status = lssStarting then
  begin
    StartSeen := ReadOnWorker(Sharing);
    try
      Sharing.Stop;
    except
      on ELazDesk do ReentryRejected := True;
    end;
  end;
  if RaiseOnGuard then
    raise Exception.Create('test guard exception');
  Result := GuardResult;
end;

function TProbeCapture.Next(out Frame: TLdFrame): TLdStatus;
begin
  Frame := Default(TLdFrame);
  Result := NextResult;
end;

function TProbeCapture.Backend: string;
begin
  Result := 'test';
end;

function TProbeCapture.Capabilities: TLdCapabilities;
begin
  Result := [];
end;

procedure TProbeCapture.Close;
begin
  Inc(CloseCount);
  StopSeen := ReadOnWorker(Sharing);
  if RaiseOnClose then
    raise Exception.Create('test close exception');
end;

procedure ExpectRejected(const Action: TThreadMethod; const Why: string);
begin
  try
    Action();
  except
    on ELazDesk do Exit;
  end;
  raise Exception.Create(Why);
end;

procedure TestLifecycle;
var
  Sharing: TLdSharing;
  Latest: TLdLatestFrame;
  Sink: ILdFrameSink;
  Frame: TLdFrame;
begin
  Sharing := TLdSharing.Create(CreateSyntheticCapture(320,180), DefaultOptions);
  Latest := TLdLatestFrame.Create;
  Sink := Latest;
  try
    Check(Sharing.Status = lssCreated, 'Initial status');
    Check(Sharing.Step = lsClosed, 'Step before Start');
    ExpectRejected(@Sharing.Pause, 'Pause before Start');
    ExpectRejected(@Sharing.Resume, 'Resume before Start');
    Sharing.SetPreview(Sink);
    Sharing.Start;
    Check((Sharing.Status = lssRunning) and (Sharing.ClientCount = 0), 'Running without peers');
    ExpectRejected(@Sharing.Start, 'Repeated Start');
    Sharing.Resume; // idempotent while already running
    Sharing.Pause;
    Sharing.Pause;
    Check(Sharing.Status = lssPaused, 'Paused status');
    Require(Sharing.Step, 'Paused preview step');
    Check(Latest.Snapshot(Frame), 'Paused local preview unavailable');
    Sharing.Resume;
    Sharing.Resume;
    Check(Sharing.Status = lssRunning, 'Resumed status');
    Sharing.Stop;
    Sharing.Stop;
    Check(Sharing.Status = lssStopped, 'Normal terminal state');
    Check(not Latest.Snapshot(Frame), 'Preview not cleared on stop');
    Check(Sharing.Step = lsClosed, 'Step after Stop');
    ExpectRejected(@Sharing.Start, 'Restart after Stop');
    ExpectRejected(@Sharing.Pause, 'Pause after Stop');
    ExpectRejected(@Sharing.Resume, 'Resume after Stop');
    ExpectRejected(@Sharing.EnableClipboard, 'Clipboard enabled after Stop');
  finally
    Sharing.Free;
  end;
end;

procedure TestProbe(Mode: Integer);
var
  Sharing: TLdSharing;
  Probe: TProbeCapture;
  Capture: ILdCapture;
  Sink: ILdFrameSink;
begin
  Probe := TProbeCapture.Create;
  Capture := Probe;
  Probe.GuardResult := lsOk;
  Probe.NextResult := lsAgain;
  Sharing := TLdSharing.Create(Capture, DefaultOptions);
  Probe.Sharing := Sharing;
  try
    case Mode of
      1: Probe.GuardResult := lsDenied;
      2: Probe.RaiseOnGuard := True;
      3: Probe.RaiseOnClose := True;
      4: Probe.NextResult := lsFailed;
    end;
    if Mode = 5 then
      Sharing.Stop // close a host-owned source even if Start was never called
    else
    begin
      if Mode in [1,2] then
      begin
        try
          Sharing.Start;
          raise ELazDesk.Create('Expected startup failure was not observed');
        except
          on E: Exception do
            Check(Sharing.Status = lssFailed, 'Start exception did not leave Failed');
        end;
      end
      else
      begin
        Sharing.Start;
        Check(Sharing.Status = lssRunning, 'Probe did not start');
        case Mode of
          0,3: Sharing.Stop;
          4:
            begin
              Sink := TLdLatestFrame.Create;
              Sharing.SetPreview(Sink);
              Check(Sharing.Step = lsFailed, 'Capture failure result');
            end;
          6:
            begin
              Sharing.Pause;
              Sharing.Revocation.Revoke('test lock');
              Check(Sharing.Status = lssPaused, 'Latch is not coordinated teardown');
              Check(Sharing.Step = lsDenied, 'Revocation while paused');
            end;
        end;
      end;
      Check(Probe.StartSeen = lssStarting, 'Starting was not visible to reader');
      Check(Probe.ReentryRejected, 'Reentrant Stop during Start was accepted');
    end;
    case Mode of
      0,5: Check(Sharing.Status = lssStopped, 'Expected Stopped');
      1,2,3,4:
        begin
          Check(Sharing.Status = lssFailed, 'Expected Failed');
          Check(Sharing.LastError <> '', 'Missing failure diagnostic');
        end;
      6: Check(Sharing.Status = lssRevoked, 'Expected Revoked');
    end;
    Check(Probe.StopSeen = lssStopping, 'Stopping was not visible to reader');
    Check(Probe.CloseCount = 1, 'Capture must close once');
    Sharing.Stop;
    Check(Probe.CloseCount = 1, 'Repeated Stop closed capture again');
    if Mode in [1,2,3,4] then
      Check(Sharing.Status = lssFailed, 'Stop erased Failed')
    else if Mode = 6 then
      Check(Sharing.Status = lssRevoked, 'Stop erased Revoked');
    Check(Sharing.Step = lsClosed, 'Terminal Step');
    ExpectRejected(@Sharing.Start, 'Terminal restart');
  finally
    Sharing.Free;
    Check(Probe.CloseCount = 1, 'Destructor closed capture again');
  end;
end;

var
  Mode: Integer;
begin
  TestLifecycle;
  for Mode := 0 to 6 do
    TestProbe(Mode);
  WriteLn('PASS: sharing lifecycle, pause, failure, revocation, terminal cleanup and atomic status');
end.

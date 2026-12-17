program test_minimal;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.options, lazdesk.capture, lazdesk.render,
  lazdesk.input, lazdesk.clipboard, lazdesk.transport, lazdesk.transport.memory,
  lazdesk.sharing, lazdesk.viewer;

type
  TInput = class(TInterfacedObject,ILdInputInjector)
  public
    Count, Releases: Integer;
    function Inject(const E: TLdInputEvent): TLdStatus;
    procedure ReleaseAll;
  end;

function TInput.Inject(const E: TLdInputEvent): TLdStatus;
begin
  Inc(Count);
  Result := lsOk;
end;

procedure TInput.ReleaseAll;
begin
  Inc(Releases);
end;

procedure Check(Value: Boolean; const Why: string);
begin
  if not Value then raise ELazDesk.Create(Why);
end;

const
  Token = 'test-only-credential-0123456789-abcdefgh';
var
  Sharing: TLdSharing;
  Viewer: TLdViewer;
  Sink: ILdFrameSink;
  Latest: TLdLatestFrame;
  Native: TInput;
  Injector: ILdInputInjector;
  Clip: ILdClipboard;
  A,B: ILdTransport;
  O: TLdOptions;
  E: TLdInputEvent;
  F: TLdFrame;
  ID,Deadline: QWord;
  P: TLdPeers;
  S: TLdStatus;
  Text: RawByteString;
  SM: TLdSharingMetrics;
  VM: TLdViewerMetrics;

procedure Pump;
begin
  Require(Sharing.Step,'sharing step');
  Require(Viewer.Step,'viewer step');
  Sleep(5);
end;

begin
  Check(ParamCount=1,'Pass private audit directory');
  O := DefaultOptions;
  O.AllowControl := True;
  Native := TInput.Create;
  Injector := Native;
  Clip := CreateMemoryClipboard;
  Latest := TLdLatestFrame.Create;
  Sink := Latest;
  Sharing := TLdSharing.Create(CreateSyntheticCapture(320,180),O,Injector,Clip);
  Viewer := TLdViewer.Create(Sink);
  try
    Sharing.AuditDirectory := ParamStr(1);
    Sharing.Start;
    CreateMemoryPair(A,B);
    ID := Sharing.AddPeer(A,Token,'test helper');
    try
      Sharing.AddPeer(A,Token,'duplicate');
      raise Exception.Create('Duplicate was accepted');
    except
      on ELazDesk do ;
    end;
    Check(A.Connected,'Duplicate closed existing transport');
    Viewer.Connect(B,Token);
    Deadline := GetTickCount64+10000;
    repeat
      Pump;
      if Latest.Snapshot(F) then Break;
    until GetTickCount64>=Deadline;
    Check(Latest.Snapshot(F),'Initial image missing');
    Pump;
    SM := Sharing.Metrics;
    VM := Viewer.Metrics;
    P := Sharing.Peers;
    Check((SM.StepTime.Count > 0) and (SM.CapturedFrames > 0) and
      (SM.AckedFrames > 0) and (SM.SentBytes > 0), 'Sharing metrics');
    Check((VM.PresentedFrames > 0) and (VM.DecodeTime.Count > 0) and
      (VM.ReceivedBytes > 0), 'Viewer metrics');
    Check((Length(P) = 1) and (P[0].Metrics.AckedFrames > 0), 'Peer metrics');
    Sharing.ResetMetrics;
    Viewer.ResetMetrics;
    SM := Sharing.Metrics;
    VM := Viewer.Metrics;
    P := Sharing.Peers;
    Check((SM.StepTime.Count = 0) and (VM.PresentedFrames = 0) and
      (P[0].Metrics.AckedFrames = 0), 'Metrics reset');
    E := Default(TLdInputEvent);
    E.Kind := ikButton;
    E.Code := 1;
    E.Down := True;
    Check(Viewer.SendInput(E)=lsDenied,'Input without consent');
    Check(Native.Count=0,'Unauthorized native injection');
    Require(Viewer.RequestControl,'Control request');
    Pump;
    P := Sharing.Peers;
    Check((Length(P)=1) and P[0].ControlRequested,'Request not exposed');
    Sharing.GrantControl(ID,True);
    Pump;
    Check(Viewer.ControlEnabled,'Grant not delivered');
    Require(Viewer.SendInput(E),'Mouse button');
    Pump;
    Check(Native.Count=1,'Authorized input not injected');
    Viewer.ResetInput;
    Pump;
    P := Sharing.Peers;
    Check((Native.Releases > 0) and Viewer.ControlEnabled and
      (Length(P) = 1) and P[0].ControlEnabled, 'Reset must release inputs, not consent');
    Require(Viewer.SendText('private-test-text'),'Text');
    Pump;
    Check(Native.Count>1,'Text not injected');
    Sharing.SetPermissions(ID,[lpView,lpMouse,lpKeyboard,lpClipboardRead,lpClipboardWrite]);
    Pump;
    Require(Viewer.RequestClipboardWrite('private-clipboard'),'Clipboard write');
    Pump;
    Check(Viewer.TakeClipboardReply(S,Text) and (S=lsOk),'Clipboard result');
    Sharing.Quality := 70;
    Pump;
    Check(not Viewer.ControlEnabled,'Geometry epoch must revoke control');
    Sharing.Revocation.Revoke('test lock');
    Check(Sharing.Step=lsDenied,'Revocation not applied');
    Check(Sharing.Status=lssRevoked,'Revoked lifecycle status missing');
    Viewer.Step;
    Check(not Latest.Snapshot(F),'Old frame remained visible');
    Check(Native.Releases>0,'Input release missing');
    WriteLn('PASS: consent, input, clipboard, duplicate transport, epoch, revocation');
  finally
    Viewer.Free;
    Sharing.Free;
    Sink := nil;
    Injector := nil;
  end;
end.

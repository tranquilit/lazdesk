program test_session_loop;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Classes,SysUtils,lazdesk.core,lazdesk.options,lazdesk.session.loop,
  lazdesk.sharing,lazdesk.viewer,lazdesk.capture,lazdesk.render,lazdesk.presentation,
  lazdesk.transport,lazdesk.transport.memory,lazdesk.metrics;

const Token = 'session-loop-test-only-credential-0123456789-abcdefgh';

procedure Check(OK: Boolean; const Reason: string);
begin
  if not OK then raise Exception.Create(Reason);
end;

type
  TFixture = class
    A,B: ILdTransport;
    Peer: TLdPeerInfo;
    VM: TLdViewerMetrics;
    Net: TLdNetworkMetrics;
    Displayed: QWord;
    VState: TLdViewerState;
    MainID: TThreadID;
    procedure StartShare(S: TLdSharing);
    procedure StartViewer(V: TLdViewer);
    procedure ShareStats(S: TLdSharing);
    procedure ViewerStats(V: TLdViewer);
    procedure PauseShare(S: TLdSharing);
    procedure DenyUntilPresented(V: TLdViewer);
  end;

procedure TFixture.StartShare(S: TLdSharing);
begin
  Check(GetCurrentThreadID<>MainID,'Sharing on GUI thread');
  S.AuditDirectory := ParamStr(1);
  S.Start;
  S.AddPeer(A,Token,'background');
end;

procedure TFixture.StartViewer(V: TLdViewer);
begin
  Check(GetCurrentThreadID<>MainID,'Viewer on GUI thread');
  V.Connect(B,Token);
end;

procedure TFixture.ShareStats(S: TLdSharing);
begin
  Check(S.ClientCount=1,'Connection lost');
  Peer := S.Peers[0];
end;

procedure TFixture.ViewerStats(V: TLdViewer);
begin
  VM := V.Metrics;
  Net := V.NetworkMetrics;
  Displayed := V.DisplayedSequence;
  VState := V.State;
end;

procedure TFixture.PauseShare(S: TLdSharing);
begin
  S.Pause;
end;

procedure TFixture.DenyUntilPresented(V: TLdViewer);
begin
  Check(V.RequestControl=lsAgain,'Control allowed before GUI presentation');
end;

var
  F: TFixture;
  O: TLdOptions;
  SLoop,VLoop: TLdSessionLoop;
  Mail: TLdPresentationMailbox;
  Keep: ILdFrameSink;
  GUI: TLdLatestFrame;
  GUISink: ILdFrameSink;
  Image: TLdFrame;
  Deadline,Started: QWord;
begin
  F := TFixture.Create;
  SLoop := nil; VLoop := nil;
  try
    F.MainID := GetCurrentThreadID;
    CreateMemoryPair(F.A,F.B,64);
    O := DefaultOptions;
    O.FPS := 60;
    O.EnableDelta := False;
    O.MaxFramesInFlight := 8;
    O.VideoKbps := 128;
    O.AllowControl := True;
    Mail := TLdPresentationMailbox.Create;
    Keep := Mail;
    GUI := TLdLatestFrame.Create;
    GUISink := GUI;
    SLoop := TLdSessionLoop.Create(TLdSharing.Create(CreateSyntheticCapture(320,180),O));
    VLoop := TLdSessionLoop.Create(TLdViewer.Create(Keep));
    SLoop.Invoke(@F.StartShare);
    VLoop.Invoke(@F.StartViewer);
    Started := GetTickCount64;
    Sleep(1300); // deliberately no GUI presentation and no facade Step
    SLoop.Invoke(@F.ShareStats);
    VLoop.Invoke(@F.ViewerStats);
    Check((F.VState=vsConnected) and (F.VM.AppliedFrames>1) and
      (F.Peer.Metrics.AckedFrames>1) and (F.Peer.LastPresentedSequence=0) and
      (F.VM.PresentedFrames=0) and (F.Displayed=0),'ACK coupled to GUI or false presentation');
    Check((F.Peer.Metrics.RateLimited>0) and
      (F.Net.VideoReceivedBytes<=16384+(GetTickCount64-Started)*16+8192),
      'Video pacing missing');
    VLoop.Invoke(@F.DenyUntilPresented);
    Require(Mail.PresentTo(GUISink),'GUI mailbox');
    Check(GUI.Snapshot(Image),'GUI did not receive latest snapshot');
    Deadline := GetTickCount64+2000;
    repeat
      Sleep(5);
      SLoop.Invoke(@F.ShareStats);
      VLoop.Invoke(@F.ViewerStats);
    until (F.Peer.LastPresentedSequence=Image.Info.Sequence) or (GetTickCount64>=Deadline);
    Check((F.Peer.LastPresentedSequence=Image.Info.Sequence) and
      (F.Displayed=Image.Info.Sequence),'Actual presentation not acknowledged');
    SLoop.Invoke(@F.PauseShare);
    Deadline := GetTickCount64+2000;
    repeat
      Sleep(5);
      Mail.PresentTo(GUISink);
      VLoop.Invoke(@F.ViewerStats);
    until (not GUI.Snapshot(Image) and (F.Displayed=0)) or (GetTickCount64>=Deadline);
    Check(not GUI.Snapshot(Image) and (F.Displayed=0),'Epoch clear did not reach GUI');
    WriteLn('PASS: autonomous sessions, pacing, ACK before GUI, actual presentation and epoch clearing');
  finally
    VLoop.Free;
    SLoop.Free;
    GUISink := nil;
    Keep := nil;
    F.Free;
  end;
end.

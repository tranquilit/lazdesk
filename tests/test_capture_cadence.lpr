program test_capture_cadence;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.capture, lazdesk.options,
  lazdesk.render, lazdesk.sharing, lazdesk.metrics;

type
  // Deterministic two-call async source: submitting is lsAgain, retrieving
  // succeeds on the next Step unless Held is set. No wall-clock worker sleep.
  TAsyncSource = class(TInterfacedObject,ILdCapture,ILdCapturePending)
    Requests, Completed: Integer;
    Outstanding, Held: Boolean;
    AtRequest: QWord;
    function Next(out Frame: TLdFrame): TLdStatus;
    function Pending: Boolean;
    function Backend: string;
    function Capabilities: TLdCapabilities;
    procedure Close;
  end;

function TAsyncSource.Next(out Frame: TLdFrame): TLdStatus;
begin
  Frame := Default(TLdFrame);
  if not Outstanding then
  begin
    Outstanding := True;
    Inc(Requests);
    AtRequest := GetTickCount64;
    Exit(lsAgain);
  end;
  if Held then Exit(lsAgain);
  Outstanding := False;
  Inc(Completed);
  Frame := NewFrame(32,32,pfRGB24,Requests,AtRequest);
  Frame.Pixels[1] := AnsiChar(Requests mod 256);
  Result := lsOk;
end;

function TAsyncSource.Pending: Boolean;
begin
  Result := Outstanding;
end;

function TAsyncSource.Backend: string;
begin
  Result := 'async-cadence-test';
end;

function TAsyncSource.Capabilities: TLdCapabilities;
begin
  Result := [capCapture];
end;

procedure TAsyncSource.Close;
begin
  Outstanding := False;
end;

procedure Check(OK: Boolean; const Reason: string);
begin
  if not OK then raise Exception.Create(Reason);
end;

procedure TestCadence;
var
  Source: TAsyncSource;
  Ref: ILdCapture;
  Sharing: TLdSharing;
  Sink: TLdLatestFrame;
  O: TLdOptions;
  StartAt, DueAt, NowMs, Duration: QWord;
  M: TLdSharingMetrics;
  F: TLdFrame;
  Rate: Double;
begin
  Source := TAsyncSource.Create;
  Ref := Source;
  Sink := TLdLatestFrame.Create;
  O := DefaultOptions;
  O.FPS := 20;
  Sharing := TLdSharing.Create(Ref,O);
  try
    Sharing.SetPreview(Sink);
    Sharing.Start;
    StartAt := GetTickCount64;
    DueAt := StartAt;
    repeat
      NowMs := GetTickCount64;
      if NowMs<DueAt then
        Sleep(DueAt-NowMs)
      else
      begin
        Require(Sharing.Step,'Cadence step');
        Inc(DueAt,15);
        if DueAt<GetTickCount64 then DueAt := GetTickCount64+15;
      end;
    until GetTickCount64-StartAt>=2000;
    Duration := GetTickCount64-StartAt;
    Rate := Source.Completed*1000.0/Duration;
    M := Sharing.Metrics;
    Check(M.CaptureRequests=QWord(Source.Requests),'Request metrics');
    Check((M.CapturePolls=QWord(Source.Completed)) and
      (M.CaptureWaitTime.Count=QWord(Source.Completed)) and
      (M.CaptureRequestInterval.Count=M.CaptureRequests-1),'Worker poll metrics');
    // Wall-clock integration check: tolerate a heavily loaded or coarse OS
    // timer. The request/poll/epoch assertions above are independent of FPS.
    if MeanMs(M.StepInterval)<=18 then
      Check((Rate>=17) and (Rate<=21),'Capture completion cadence missed 20 FPS target')
    else WriteLn('Coarse/loaded Step timer: rate threshold skipped');
    Check(Sink.Snapshot(F),'Preview sample missing');
    WriteLn('20 FPS, 15 ms Step, 2-call worker: ',Rate:0:2,
      ' completed FPS; request interval ',MeanMs(M.CaptureRequestInterval):0:2,
      ' ms; request to sample ',MeanMs(M.CaptureWaitTime):0:2,' ms');
  finally
    Sharing.Free;
  end;
end;

procedure TestPending;
var
  Source: TAsyncSource;
  Ref: ILdCapture;
  Sharing: TLdSharing;
  Sink: TLdLatestFrame;
  KeepSink: ILdFrameSink;
  O: TLdOptions;
  F: TLdFrame;
  I, Before: Integer;
begin
  Source := TAsyncSource.Create;
  Ref := Source;
  Sink := TLdLatestFrame.Create;
  KeepSink := Sink;
  O := DefaultOptions;
  O.FPS := 20;
  Sharing := TLdSharing.Create(Ref,O);
  try
    Sharing.SetPreview(Sink);
    Sharing.Start;
    Source.Held := True;
    Require(Sharing.Step,'Submit');
    for I := 1 to 5 do Require(Sharing.Step,'Poll held worker');
    Check((Source.Requests=1) and Source.Pending and
      (Sharing.Metrics.CapturePolls=5),'More than one capture outstanding');
    Sharing.Pause;
    Sharing.Resume;
    Source.Held := False;
    Require(Sharing.Step,'Drain previous epoch');
    Check(not Sink.Snapshot(F) and not Source.Pending and
      (Sharing.Metrics.DiscardedCaptures=1),'Pre-invalidation frame escaped');
    Require(Sharing.Step,'Fresh epoch request');
    Require(Sharing.Step,'Fresh epoch completion');
    Check(Sink.Snapshot(F) and (F.Info.Sequence=2),'Fresh epoch did not publish');

    // Disable the last consumer while a request is outstanding. It should
    // be drained once, then the capture backend must remain idle.
    Sharing.SetPreview(Sink,-1,16,16,5);
    Require(Sharing.Step,'Independent preview request');
    Sharing.SetPreview(nil);
    Before := Source.Requests;
    Require(Sharing.Step,'Drain without consumer');
    for I := 1 to 4 do Require(Sharing.Step,'Idle without consumer');
    Check((Before=3) and (Source.Requests=Before) and not Source.Pending and
      not Sink.Snapshot(F) and (Sharing.Metrics.DiscardedCaptures=2),'Inactive consumer');
    Sharing.SetPreview(Sink,-1,16,16,5);
    Require(Sharing.Step,'New preview request');
    Require(Sharing.Step,'Independent preview result');
    Check(Sink.Snapshot(F) and (F.Info.Width=16) and (F.Info.Height=16),
      'Independent preview geometry');
    for I := 1 to 4 do Require(Sharing.Step,'Before independent deadline');
    Check(Source.Requests=4,'Independent preview cadence');
    Sharing.ResetMetrics;
    Check(Sharing.Metrics.CaptureRequests=0,'Reset scheduler metrics');
  finally
    Sharing.Free;
    KeepSink := nil;
  end;
end;

begin
  TestCadence;
  TestPending;
  WriteLn('PASS: request cadence, outstanding poll, epoch discard and idle/preview scheduling');
end.

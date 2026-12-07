program test_resource_limits;
{$mode objfpc}{$H+}{$B-}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.metrics, lazdesk.tiles, lazdesk.transport,
  lazdesk.codec, lazdesk.processing, lazdesk.video.worker;

procedure Check(Value: Boolean; const Msg: string);
begin
  if not Value then
    raise ELazDesk.Create(Msg);
end;

procedure TestTiming;
var
  T: TLdTiming;
  I: Integer;
begin
  T := Default(TLdTiming);
  Check(PercentileUpperMs(T, 95) = 0, 'Empty distribution');
  for I := 0 to 99 do
    ObserveTiming(T, I);
  Check((T.Count = 100) and (T.TotalMs = 4950) and (T.MaxMs = 99), 'Timing accumulation');
  Check(PercentileUpperMs(T, 1) = 0, 'First rank');
  Check(PercentileUpperMs(T, 50) = 63, 'Median upper bound');
  Check(PercentileUpperMs(T, 95) = 99, 'P95 upper bound capped by maximum');
  Check(PercentileUpperMs(T, 100) = 99, 'Maximum');
  ObserveTiming(T, 1000000);
  Check(PercentileUpperMs(T, 100) = 1000000, 'Overflow bucket');
end;

procedure TestTileBudget;
var
  F, G: TLdFrame;
  B: ILdQueueBudget;
  C: TLdTileCache;
  E: ILdEncoder;
  Snapshot: TLdTileSnapshot;
  Delta: TLdEncodedUpdate;
  Bytes: QWord;
begin
  F := NewFrame(64, 64, pfRGB24, 1, 1);
  Bytes := Length(F.Pixels);
  E := CreateEncoder(lcRaw);
  B := CreateQueueBudget(Bytes + 1);
  C := TLdTileCache.Create(64, B);
  try
    Require(C.Update(F, E, Snapshot), 'Initial baseline');
    Check(B.Stats.Used = Bytes, 'Raw cache base charged');
    G := F;
    UniqueString(G.Pixels);
    G.Pixels[1] := #1;
    G.Info.Sequence := 2;
    Require(C.Update(G, E, Snapshot), 'Budget-limited update');
    Check(C.Stats.BudgetDrops > 0, 'Encoded tile reservation refused');
    Check(TileDelta(Snapshot, 1, LDMaxEncodedBytes, Delta) = lsFull, 'Old base needs full image after eviction');
    Check((B.Stats.Used = Bytes) and (Snapshot.Baseline = 2), 'Only new base retained');
    C.Reset;
    Check(B.Stats.Used = 0, 'Reset releases cache charge');
  finally
    C.Free;
  end;
  B := CreateQueueBudget(1);
  C := TLdTileCache.Create(64, B);
  try
    Require(C.Update(F, E, Snapshot), 'No space for base');
    Check((C.Stats.BudgetDrops = 1) and (B.Stats.Used = 0), 'No cached pixels');
    Require(C.Update(G, E, Snapshot), 'New baseline without storage');
    Check(TileDelta(Snapshot, 1, LDMaxEncodedBytes, Delta) = lsFull, 'No false unchanged result');
  finally
    C.Free;
  end;
end;

procedure TestWorkerRelease;
var
  W: TLdEncodeWorker;
  B: ILdQueueBudget;
  Job: TLdEncodeJob;
  Video: TLdPreparedVideo;
  Status: TLdStatus;
  Deadline: QWord;
begin
  B := CreateQueueBudget(1024 * 1024);
  W := TLdEncodeWorker.Create(CreateEncoder(lcRaw), CreateDamageDetector, 64, B);
  try
    Job := Default(TLdEncodeJob);
    Job.Current := NewFrame(64, 64, pfRGB24, 1, 1);
    Job.ForceFull := True;
    Job.NeedFull := True;
    Job.UseTileCache := True;
    Job.MaxDeltaBytes := LDMaxEncodedBytes;
    SetLength(Job.Bases, 1);
    Job.Bases[0] := 0;
    Check(W.Submit(Job), 'Submit first job');
    Deadline := GetTickCount64 + 5000;
    repeat
      if W.Take(Status, Video) then
        Break;
      Check(GetTickCount64 < Deadline, 'Worker deadline');
      Sleep(1);
    until False;
    Require(Status, 'Prepare full video');
    Check(B.Stats.Used = QWord(Length(Job.Current.Pixels)), 'Worker cache accounted');
    W.ResetCache;
    Check(B.Stats.Used = 0, 'Idle reset releases base');
    Job.Current.Info.Sequence := 2;
    Check(W.Submit(Job), 'Submit second job');
    W.ResetCache;
    Deadline := GetTickCount64 + 5000;
    repeat
      if W.Take(Status, Video) then
        Break;
      Check(GetTickCount64 < Deadline, 'Worker deadline');
      Sleep(1);
    until False;
    Require(Status, 'Second job completed');
    Check((B.Stats.Used = 0) and (W.TileStats.RetainedBytes = 0), 'Deferred cache reset releases budget');
  finally
    W.Free;
  end;
  Check(B.Stats.Used = 0, 'Worker destruction releases budget');
end;

begin
  try
    TestTiming;
    TestTileBudget;
    TestWorkerRelease;
    WriteLn('Resource limit regression tests passed');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.

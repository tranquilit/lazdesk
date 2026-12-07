program bench_resources;
{$mode objfpc}{$H+}{$B-}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, lazdesk.core, lazdesk.capture, lazdesk.processing,
  lazdesk.sharing, lazdesk.pipeline, lazdesk.metrics;

procedure Report(const Name: string; W, H, N: Integer; Start, Bytes: QWord; const Timing: TLdTiming);
begin
  WriteLn(Name, ',', W, ',', H, ',', N, ',', GetTickCount64 - Start, ',', Bytes,
    ',', Timing.Count, ',', PercentileUpperMs(Timing, 50), ',', PercentileUpperMs(Timing, 95),
    ',', PercentileUpperMs(Timing, 99), ',', Timing.MaxMs);
end;

procedure TransformBenchmark(W, H: Integer);
const
  N = 20;
var
  F, C, R, D: TLdFrame;
  Area: TLdRect;
  Resize: ILdProcessor;
  I: Integer;
  T, Tick: QWord;
  Timing: TLdTiming;
begin
  F := NewFrame(W, H, pfRGB24, 1, 1);
  Area.X := 0;
  Area.Y := 0;
  Area.W := W div 2;
  Area.H := H;
  Resize := CreateResize(W div 4, H div 2);
  Timing := Default(TLdTiming);
  T := GetTickCount64;
  for I := 1 to N do
  begin
    Tick := GetTickCount64;
    Require(CropFrame(F, Area, C), 'Crop');
    Require(Resize.Process(C, R), 'Resize');
    Require(ConvertFrame(R, pfBGRX32, D), 'Convert');
    ObserveTiming(Timing, GetTickCount64 - Tick);
  end;
  Report('crop_resize_convert', W, H, N, T, QWord(N) * (Length(C.Pixels) + Length(R.Pixels) + Length(D.Pixels)), Timing);
  C := Default(TLdFrame);
  R := Default(TLdFrame);
  D := Default(TLdFrame);
  Timing := Default(TLdTiming);
  T := GetTickCount64;
  for I := 1 to N do
  begin
    Tick := GetTickCount64;
    Require(TransformFrame(F, Area, W div 4, H div 2, pfBGRX32, D), 'Transform');
    ObserveTiming(Timing, GetTickCount64 - Tick);
  end;
  Report('fused_transform', W, H, N, T, QWord(N) * Length(D.Pixels), Timing);
end;

procedure DemandBenchmark;
var
  Source, Preview: ILdCapture;
  Sharing: TLdSharing;
  Sample: TLdCaptureSample;
  Start, Before, Tick: QWord;
  I: Integer;
  Timing: TLdTiming;
begin
  Source := CreateSyntheticCapture(1920, 1080);
  Sharing := TLdSharing.Create(Source, 30);
  try
    Start := GetTickCount64;
    Timing := Default(TLdTiming);
    for I := 1 to 200 do
    begin
      Tick := GetTickCount64;
      Sharing.Step;
      ObserveTiming(Timing, GetTickCount64 - Tick);
      Sleep(5);
    end;
    Report('idle', 1920, 1080, Integer(Sharing.Acquisitions), Start, 0, Timing);
    Preview := Sharing.NewPreview(5);
    Start := GetTickCount64;
    Before := Sharing.Acquisitions;
    Timing := Default(TLdTiming);
    for I := 1 to 200 do
    begin
      Tick := GetTickCount64;
      Sharing.Step;
      AcquireSample(Preview, Sample);
      ObserveTiming(Timing, GetTickCount64 - Tick);
      Sleep(5);
    end;
    Report('preview_5fps', 1920, 1080, Integer(Sharing.Acquisitions - Before), Start, 0, Timing);
  finally
    Preview := nil;
    Sharing.Free;
    Source.Close;
  end;
end;

begin
  WriteLn('scenario,width,height,iterations_or_acquisitions,elapsed_ms,estimated_output_bytes,timing_count,p50_upper_ms,p95_upper_ms,p99_upper_ms,max_ms');
  try
    DemandBenchmark;
    TransformBenchmark(1920, 1080);
    TransformBenchmark(3840, 2160);
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      ExitCode := 1;
    end;
  end;
end.

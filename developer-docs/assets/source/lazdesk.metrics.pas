unit lazdesk.metrics;

{$mode objfpc}{$H+}{$B-}

interface

const
  /// 0 ms; 1 ms; 2..3; 4..7; ...; last bucket >= 65536 ms.
  LDTimingBucketCount = 18;

type
  /// Allocation-free elapsed-time accumulator with logarithmic millisecond buckets.
  TLdTiming = record
    Count, TotalMs, LastMs, MaxMs: QWord;
    Buckets: array[0..LDTimingBucketCount - 1] of QWord;
  end;

/// Add one elapsed-time observation and update its aggregate and histogram.
procedure ObserveTiming(var Timing: TLdTiming; ElapsedMs: QWord);
/// Return the arithmetic mean in milliseconds, or zero when no samples exist.
function MeanMs(const Timing: TLdTiming): Double;
/// Nearest-rank approximate percentile (1..100). Returns the upper bound of
// its bucket, capped by the observed maximum. No samples returns zero.
// This is an upper bound, not an exact quantile or a CPU-time measurement.
function PercentileUpperMs(const Timing: TLdTiming; Percentile: Integer): QWord;

implementation

uses
  lazdesk.core;

procedure ObserveTiming(var Timing: TLdTiming; ElapsedMs: QWord);
var
  I: Integer;
  V: QWord;
begin
  Inc(Timing.Count);
  Inc(Timing.TotalMs, ElapsedMs);
  Timing.LastMs := ElapsedMs;
  if ElapsedMs > Timing.MaxMs then
    Timing.MaxMs := ElapsedMs;
  V := ElapsedMs;
  I := 0;
  while (V <> 0) and (I < High(Timing.Buckets)) do
  begin
    Inc(I);
    V := V shr 1;
  end;
  Inc(Timing.Buckets[I]);
end;

function MeanMs(const Timing: TLdTiming): Double;
begin
  if Timing.Count = 0 then
    Result := 0
  else
    Result := Timing.TotalMs / Timing.Count;
end;

function PercentileUpperMs(const Timing: TLdTiming; Percentile: Integer): QWord;
var
  Rank, Count, Upper: QWord;
  I: Integer;
begin
  if (Percentile < 1) or (Percentile > 100) then
    raise ELazDesk.Create('Percentile must be 1..100');
  if Timing.Count = 0 then
    Exit(0);
  // Avoid overflow in Count * Percentile.
  Rank := (Timing.Count div 100) * QWord(Percentile) +
    ((Timing.Count mod 100) * QWord(Percentile) + 99) div 100;
  Count := 0;
  for I := Low(Timing.Buckets) to High(Timing.Buckets) do
  begin
    Inc(Count, Timing.Buckets[I]);
    if Count >= Rank then
    begin
      if I = High(Timing.Buckets) then
        Exit(Timing.MaxMs);
      Upper := (QWord(1) shl I) - 1;
      if Upper > Timing.MaxMs then
        Upper := Timing.MaxMs;
      Exit(Upper);
    end;
  end;
  Result := Timing.MaxMs;
end;

end.

unit lazdesk.metrics;

{$mode objfpc}
{$H+}

interface

type
  TLdTiming = record
    Count, TotalMs, LastMs, MaxMs: QWord;
  end;

procedure ObserveTiming(var Timing: TLdTiming; ElapsedMs: QWord);
function MeanMs(const Timing: TLdTiming): Double;

implementation

procedure ObserveTiming(var Timing: TLdTiming; ElapsedMs: QWord);
begin
  Inc(Timing.Count);
  Inc(Timing.TotalMs, ElapsedMs);
  Timing.LastMs := ElapsedMs;
  if ElapsedMs > Timing.MaxMs then
    Timing.MaxMs := ElapsedMs;
end;

function MeanMs(const Timing: TLdTiming): Double;
begin
  if Timing.Count = 0 then
    Result := 0
  else
    Result := Timing.TotalMs / Timing.Count;
end;

end.

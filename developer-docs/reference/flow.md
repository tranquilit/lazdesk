# Adaptive rate policy

`lazdesk.flow`

`TLdAdaptiveRate.Create(MinFPS, MaxFPS, MinQuality, MaxQuality)` starts at the maximums. FPS bounds: 1–60; quality bounds: 1–100 or both 0 (disabled). Invalid ranges raise `ELazDesk`.

`Observe(NowMs,Congested)` takes one observation per due capture opportunity. Returns True only when the target changes. Every >=1 s, congestion in at least 2/3 of observations reduces FPS to 75% and quality by 5; two windows with at most 1/5 congestion increase FPS by 2 and quality by 5. Values are clamped to limits. `ResetWindow` resets observations, not the current targets.

```pascal
Rate := TLdAdaptiveRate.Create(5, 15, 45, 80);
try
  if Rate.Observe(GetTickCount64, Congested) then
    TargetFPS := Rate.FPS;
finally
  Rate.Free;
end;
```

**Limit:** common rate for the capture, not individual client profiles. Owner-thread object.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.flow.pas) · interface ends before line 29.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core;

type
  // Pure rate policy: supply one observation per due capture opportunity.
  // A slow individual viewer does not count as congestion while others are ready.
  TLdAdaptiveRate = class
  // Private implementation members omitted.
  public
    constructor Create(MinFPS, MaxFPS, MinQuality, MaxQuality: Integer);
    function Observe(NowMs: QWord; Congested: Boolean): Boolean;
    procedure ResetWindow;
    property FPS: Integer read FFPS;
    property Quality: Integer read FQuality;
  end;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdAdaptiveRate.Create` | 31 | — | ELazDesk: Invalid adaptive limits |

<!-- END GENERATED API -->

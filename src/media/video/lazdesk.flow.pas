unit lazdesk.flow;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  lazdesk.core;

type
  /// Pure rate policy: supply one observation per due capture opportunity.
  // A slow individual viewer does not count as congestion while others are ready.
  TLdAdaptiveRate = class
  private
    FMinFPS, FMaxFPS, FFPS, FMinQuality, FMaxQuality, FQuality: Integer;
    FStart: QWord;
    FSeen, FBlocked, FGoodWindows: Integer;
    FStarted: Boolean;
  public
    /// Initialize the adaptive rate controller with its configured frame-rate and quality bounds.
    constructor Create(MinFPS, MaxFPS, MinQuality, MaxQuality: Integer);
    /// Feed the controller with recent congestion and timing observations.
    function Observe(NowMs: QWord; Congested: Boolean): Boolean;
    /// Clear the controller's current observation window.
    procedure ResetWindow;
    /// Return the current adaptive frame-rate target.
    property FPS: Integer read FFPS;
    /// Return the current adaptive encoder-quality target.
    property Quality: Integer read FQuality;
  end;

implementation

constructor TLdAdaptiveRate.Create(MinFPS, MaxFPS, MinQuality, MaxQuality: Integer);
begin
  inherited Create;
  if (MinFPS < 1) or (MaxFPS > 60) or (MinFPS > MaxFPS) or (MinQuality < 0) or (MaxQuality > 100)
    or (MinQuality > MaxQuality) or ((MinQuality = 0) <> (MaxQuality = 0)) then
    raise ELazDesk.Create('Invalid adaptive limits');
  FMinFPS := MinFPS;
  FMaxFPS := MaxFPS;
  FFPS := MaxFPS;
  FMinQuality := MinQuality;
  FMaxQuality := MaxQuality;
  FQuality := MaxQuality;
end;

procedure TLdAdaptiveRate.ResetWindow;
begin
  FStarted := False;
  FSeen := 0;
  FBlocked := 0;
  FGoodWindows := 0;
end;

function TLdAdaptiveRate.Observe(NowMs: QWord; Congested: Boolean): Boolean;
var
  OldFPS, OldQuality: Integer;
begin
  Result := False;
  if not FStarted or (NowMs < FStart) then
  begin
    FStart := NowMs;
    FStarted := True;
    FSeen := 0;
    FBlocked := 0;
  end;
  Inc(FSeen);
  if Congested then
    Inc(FBlocked);
  if NowMs - FStart < 1000 then
    Exit;
  OldFPS := FFPS;
  OldQuality := FQuality;
  if FBlocked * 3 >= FSeen * 2 then
  begin
    FGoodWindows := 0;
    FFPS := FFPS * 3 div 4;
    if FFPS < FMinFPS then
      FFPS := FMinFPS;
    if FQuality > FMinQuality then
    begin
      Dec(FQuality, 5);
      if FQuality < FMinQuality then
        FQuality := FMinQuality;
    end;
  end
  else if FBlocked * 5 <= FSeen then
  begin
    Inc(FGoodWindows);
    if FGoodWindows >= 2 then
    begin
      FGoodWindows := 0;
      Inc(FFPS, 2);
      if FFPS > FMaxFPS then
        FFPS := FMaxFPS;
      if FQuality < FMaxQuality then
      begin
        Inc(FQuality, 5);
        if FQuality > FMaxQuality then
          FQuality := FMaxQuality;
      end;
    end;
  end
  else
    FGoodWindows := 0;
  FStart := NowMs;
  FSeen := 0;
  FBlocked := 0;
  Result := (OldFPS <> FFPS) or (OldQuality <> FQuality);
end;

end.

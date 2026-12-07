unit lazdesk.scheduler;

{$mode objfpc}{$H+}{$B-}

interface

uses
  SysUtils,
  lazdesk.core,
  lazdesk.capture.displays;

type
  /// Owner-thread only. A preview owns a lease; releasing the last reference
  // unregisters demand. No reference from scheduler to the lease itself.
  ILdCaptureDemand = interface
    ['{C7849273-5CA0-4A56-A429-690D5523C8B2}']
    /// Enable or suspend the registered frame demand.
    procedure SetEnabled(Value: Boolean);
    /// Report whether this demand is active.
    function Enabled: Boolean;
    /// Update the maximum delivery cadence of the demand.
    procedure SetMaxFPS(Value: Integer);
    /// Return the configured maximum delivery cadence.
    function MaxFPS: Integer;
    /// Report whether the demand is due at the supplied monotonic time.
    function Due(NowMs: QWord): Boolean;
    /// Advance the demand deadline after delivering a sample.
    procedure Delivered(NowMs: QWord);
  end;

  /// Optional display routing metadata. ID=0 pins the entire approved desktop
  // (including regions expressed in that desktop's pixel coordinates).
  ILdDisplayDemand = interface
    ['{4E8B12F6-35C4-42AF-B679-29C24D7438E1}']
    /// Declare the physical display required by this demand; zero requests the complete catalogue.
    procedure SetDisplayID(ID: QWord);
    /// Check that a layout satisfies the requested display selection.
    function ValidateLayout(ID: QWord; const Layout: TLdDisplayLayout): TLdStatus;
  end;

  /// Planner combining authorized physical display demands.
  ILdDisplayDemandPlanner = interface
    ['{4E8B12F6-35C4-42AF-B679-29C24D7438E2}']
    /// Configure once, before routing. Catalogue order is preserved in all plans.
    function SetCatalogue(const IDs: TLdDisplayIDs): TLdStatus;
    /// Report whether an identifier belongs to the authorized display catalogue (zero means all).
    function Allowed(ID: QWord): Boolean;
    /// Combine active demands and additional requested IDs into the authorized source set.
    function Plan(const Additional: TLdDisplayIDs; out IDs: TLdDisplayIDs): TLdStatus;
    /// Check that a layout satisfies the requested display selection.
    function ValidateLayout(ID: QWord; const Layout: TLdDisplayLayout): TLdStatus;
  end;

  /// Capture cadence scheduler combining multiple independent consumer demands.
  ILdCaptureScheduler = interface
    ['{C7849273-5CA0-4A56-A429-690D5523C8B3}']
    /// Register an independent consumer demand with its own maximum cadence.
    function NewDemand(FPS: Integer): ILdCaptureDemand;
    /// Report whether a physical acquisition is due for the supplied time and demands.
    function Due(NowMs: QWord): Boolean;
    /// Advance the physical acquisition deadline after capture.
    procedure Captured(NowMs: QWord);
    /// Disable the scheduler and its registered demands.
    procedure Close;
  end;

/// Create a scheduler for owner-thread capture-demand management.
function CreateCaptureScheduler: ILdCaptureScheduler;

implementation

type
  TLdDemand = class;
  TLdCaptureScheduler = class(TInterfacedObject, ILdCaptureScheduler, ILdDisplayDemandPlanner)
  private
    FDemands: array of TLdDemand;
    FClosed: Boolean;
    FCatalogue: TLdDisplayIDs;
    procedure Remove(Value: TLdDemand);
  public
    function SetCatalogue(const IDs: TLdDisplayIDs): TLdStatus;
    function Allowed(ID: QWord): Boolean;
    function Plan(const Additional: TLdDisplayIDs; out IDs: TLdDisplayIDs): TLdStatus;
    function ValidateLayout(ID: QWord; const Layout: TLdDisplayLayout): TLdStatus;
    function NewDemand(FPS: Integer): ILdCaptureDemand;
    function Due(NowMs: QWord): Boolean;
    procedure Captured(NowMs: QWord);
    procedure Close;
  end;
  TLdDemand = class(TInterfacedObject, ILdCaptureDemand, ILdDisplayDemand)
  private
    FOwner: TLdCaptureScheduler;  // kept alive by FOwnerRef
    FOwnerRef: ILdCaptureScheduler;
    FEnabled: Boolean;
    FFPS: Integer;
    FNextCapture, FNextDelivery, FDisplayID: QWord;
  public
    constructor Create(Owner: TLdCaptureScheduler; FPS: Integer);
    destructor Destroy; override;
    procedure SetDisplayID(ID: QWord);
    function ValidateLayout(ID: QWord; const Layout: TLdDisplayLayout): TLdStatus;
    procedure SetEnabled(Value: Boolean);
    function Enabled: Boolean;
    procedure SetMaxFPS(Value: Integer);
    function MaxFPS: Integer;
    function Due(NowMs: QWord): Boolean;
    procedure Delivered(NowMs: QWord);
  end;

constructor TLdDemand.Create(Owner: TLdCaptureScheduler; FPS: Integer);
begin
  inherited Create;
  SetMaxFPS(FPS);
  FOwner := Owner;
  FOwnerRef := Owner;
  FEnabled := True;
end;

destructor TLdDemand.Destroy;
begin
  if FOwner <> nil then
    FOwner.Remove(Self);
  FOwner := nil;
  FOwnerRef := nil;
  inherited Destroy;
end;

procedure TLdDemand.SetDisplayID(ID: QWord);
begin
  FDisplayID := ID;
end;

function TLdDemand.ValidateLayout(ID: QWord; const Layout: TLdDisplayLayout): TLdStatus;
begin
  Result := FOwner.ValidateLayout(ID, Layout);
end;

function TLdCaptureScheduler.SetCatalogue(const IDs: TLdDisplayIDs): TLdStatus;
var
  I, J: Integer;
begin
  if FClosed then
    Exit(lsClosed);
  if Length(FCatalogue) <> 0 then
    Exit(lsInvalid);
  if (Length(IDs) < 1) or (Length(IDs) > LDMaxDisplays) then
    Exit(lsInvalid);
  for I := 0 to High(IDs) do
  begin
    if IDs[I] = 0 then
      Exit(lsInvalid);
    for J := 0 to I - 1 do
      if IDs[I] = IDs[J] then
        Exit(lsInvalid);
  end;
  // Check existing demands before committing an irreversible catalogue.
  for I := 0 to High(FDemands) do
    if FDemands[I].FDisplayID <> 0 then
    begin
      J := 0;
      while (J < Length(IDs)) and (IDs[J] <> FDemands[I].FDisplayID) do
        Inc(J);
      if J = Length(IDs) then
        Exit(lsInvalid);
    end;
  FCatalogue := Copy(IDs);
  Result := lsOk;
end;

function TLdCaptureScheduler.Allowed(ID: QWord): Boolean;
var
  I: Integer;
begin
  if FClosed then
    Exit(False);
  if ID = 0 then
    Exit(True);
  for I := 0 to High(FCatalogue) do
    if FCatalogue[I] = ID then
      Exit(True);
  Result := False;
end;

function TLdCaptureScheduler.Plan(const Additional: TLdDisplayIDs;
  out IDs: TLdDisplayIDs): TLdStatus;
var
  Needed: array[0..LDMaxDisplays - 1] of Boolean;
  I, N: Integer;
  function Add(ID: QWord): Boolean;
  var
    J: Integer;
  begin
    if ID = 0 then
    begin
      for J := 0 to High(FCatalogue) do
        Needed[J] := True;
      Exit(True);
    end;
    for J := 0 to High(FCatalogue) do
      if FCatalogue[J] = ID then
      begin
        Needed[J] := True;
        Exit(True);
      end;
    Result := False;
  end;
begin
  IDs := nil;
  if FClosed then
    Exit(lsClosed);
  if Length(FCatalogue) = 0 then
    Exit(lsUnsupported);
  FillChar(Needed, SizeOf(Needed), 0);
  for I := 0 to High(FDemands) do
    if FDemands[I].FEnabled and not Add(FDemands[I].FDisplayID) then
      Exit(lsInvalid);
  for I := 0 to High(Additional) do
    if not Add(Additional[I]) then
      Exit(lsInvalid);
  N := 0;
  SetLength(IDs, Length(FCatalogue));
  for I := 0 to High(FCatalogue) do
    if Needed[I] then
    begin
      IDs[N] := FCatalogue[I];
      Inc(N);
    end;
  SetLength(IDs, N);
  Result := lsOk;
end;

function TLdCaptureScheduler.ValidateLayout(ID: QWord;
  const Layout: TLdDisplayLayout): TLdStatus;
var
  I: Integer;
  Found: Boolean;
begin
  if FClosed then
    Exit(lsClosed);
  if Length(FCatalogue) = 0 then
    Exit(lsOk);  // ordinary non-routed capture
  if not Allowed(ID) then
    Exit(lsInvalid);
  Found := False;
  for I := 0 to High(Layout.Items) do
  begin
    if (Layout.Items[I].Id = 0) or not Allowed(Layout.Items[I].Id) then
      Exit(lsDenied);
    if Layout.Items[I].Id = ID then
      Found := True;
  end;
  if ID <> 0 then
  begin
    if Found then
      Exit(lsOk);
    Exit(lsAgain);
  end;
  // A whole desktop or region must never be validated against a partial set.
  if Length(Layout.Items) <> Length(FCatalogue) then
    Exit(lsAgain);
  for I := 0 to High(FCatalogue) do
    if Layout.Items[I].Id <> FCatalogue[I] then
      Exit(lsAgain);
  Result := lsOk;
end;

procedure TLdDemand.SetEnabled(Value: Boolean);
begin
  if Value = FEnabled then
    Exit;
  FEnabled := Value;
  FNextCapture := 0;
  FNextDelivery := 0;
end;

function TLdDemand.Enabled: Boolean;
begin
  Result := FEnabled and not FOwner.FClosed;
end;

procedure TLdDemand.SetMaxFPS(Value: Integer);
begin
  if (Value < 1) or (Value > 60) then
    raise ELazDesk.Create('Preview FPS must be 1..60');
  FFPS := Value;
  FNextCapture := 0;
  FNextDelivery := 0;
end;

function TLdDemand.MaxFPS: Integer;
begin
  Result := FFPS;
end;

function TLdDemand.Due(NowMs: QWord): Boolean;
begin
  Result := Enabled and (NowMs >= FNextDelivery);
end;

procedure TLdDemand.Delivered(NowMs: QWord);
begin
  FNextDelivery := NowMs + QWord((1000 + FFPS - 1) div FFPS);
end;

function TLdCaptureScheduler.NewDemand(FPS: Integer): ILdCaptureDemand;
var
  D: TLdDemand;
  N: Integer;
begin
  if FClosed then
    raise ELazDesk.Create('Capture scheduler closed');
  D := TLdDemand.Create(Self, FPS);
  Result := D;
  N := Length(FDemands);
  SetLength(FDemands, N + 1);
  FDemands[N] := D;
end;

procedure TLdCaptureScheduler.Remove(Value: TLdDemand);
var
  I, J: Integer;
begin
  for I := 0 to High(FDemands) do
    if FDemands[I] = Value then
    begin
      for J := I to High(FDemands) - 1 do
        FDemands[J] := FDemands[J + 1];
      SetLength(FDemands, Length(FDemands) - 1);
      Exit;
    end;
end;

function TLdCaptureScheduler.Due(NowMs: QWord): Boolean;
var
  I: Integer;
begin
  if not FClosed then
    for I := 0 to High(FDemands) do
      if FDemands[I].FEnabled and (NowMs >= FDemands[I].FNextCapture) then
        Exit(True);
  Result := False;
end;

procedure TLdCaptureScheduler.Captured(NowMs: QWord);
var
  I: Integer;
begin
  for I := 0 to High(FDemands) do
    if FDemands[I].FEnabled and (NowMs >= FDemands[I].FNextCapture) then
      FDemands[I].FNextCapture := NowMs + QWord((1000 + FDemands[I].FFPS - 1) div FDemands[I].FFPS);
end;

procedure TLdCaptureScheduler.Close;
begin
  FClosed := True;
end;

function CreateCaptureScheduler: ILdCaptureScheduler;
begin
  Result := TLdCaptureScheduler.Create;
end;

end.

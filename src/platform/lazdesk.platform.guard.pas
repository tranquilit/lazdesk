unit lazdesk.platform.guard;

{$mode objfpc}
{$H+}
{$B-}

// The single authority on access to one native desktop. It combines the host
// revocation, the login session, the producer and the display topology into one
// decision, and owns the revision that every sample and input event must match.
// Losing access is final. All methods may be called from any thread; the lock
// is never held during a capture.

interface

uses
  lazdesk.core,
  lazdesk.capture,
  lazdesk.desktop,
  kvm_monitors,
  lazdesk.platform.backend;

type
  TLdNativeGuard = class;

  /// What input and cursor services need from the capture context.
  ILdNativeContext = interface
    ['{1C0A7F2B-3C1D-4E58-9B7B-60C8C1E5A9D4}']
    function Guard: TLdNativeGuard;
    /// Nil once the context is closed.
    function Source: TLdNativeBackend;
    /// Selected monitor reduced to the configured region.
    function Surface: TKvmMonitor;
    function CursorMode: TLdNativeCursorMode;
  end;

  /// Access policy chosen by the local host. Backends never see it.
  TLdGuardPolicy = record
    Revocation: ILdDesktopRevocation;
    /// The host attests access itself when the system cannot verify it.
    AllowUnverified: Boolean;
    DisableSessionGuard: Boolean;
    Input: Boolean;
    Monitor: Integer;
    ExpectedNativeID: QWord;
    Region: TLdRect;
  end;

  /// Consistent view of one decision.
  TLdGuardState = record
    Revision: QWord;
    /// Number of times the native source stopped being the same producer.
    SourceEpoch: QWord;
    /// Changes when native buffers must be rebuilt before the next capture.
    ResetEpoch: QWord;
    Geometry: QWord;
    Monitor: TKvmMonitor;
    Topology: TKvmMonitors;
  end;

  TLdNativeGuard = class
  private
    FLock: TRTLCriticalSection;
    FPolicy: TLdGuardPolicy;
    FBackend: TLdNativeBackend;
    FProbe: TLdSessionProbe;
    FState: TLdGuardState;
    FStatus: TLdStatus;
    FVerified, FLost, FClosed: Boolean;
    FCheckedAt, FNativeCheckedAt, FTopologyAt: QWord;
    FNativeError: Cardinal;
    FDiagnostic, FFallback: string;
    procedure SelectMonitor;
    function CheckTopology: Boolean;
    function Evaluate(const Source: TLdSourceState; NowMs: QWord): TLdStatus;
    procedure SourceChanged;
  public
    /// Selects the monitor, then requires a first successful decision.
    // Raises ELazDesk otherwise. Owns the probe, not the backend.
    constructor Create(const Policy: TLdGuardPolicy; Backend: TLdNativeBackend);
    destructor Destroy; override;
    /// Current decision. A decision is reused for at most 100 ms, and never
    // when Force is set or when the source reports a change.
    function Check(Force: Boolean = False): TLdStatus;
    /// Apply the unverified-access policy to a decision.
    function Allows(Status: TLdStatus): Boolean;
    /// Whether the last decision allows input, without checking again.
    function InputAllowed: Boolean;
    /// Whether the context can still be used at all.
    function Alive: Boolean;
    function State: TLdGuardState;
    function Details: TLdDesktopAccessInfo;
    /// Invalidate every earlier sample and coordinate (size, restart).
    procedure NextRevision;
    /// Continue with another backend for the same authorized desktop.
    procedure ReplaceBackend(Backend: TLdNativeBackend; const Reason: string);
    procedure SetFallback(const Reason: string);
    /// Final. No backend call can start once this returns; the session probe
    // is released here, on the owner thread.
    procedure Close;
  end;

implementation

uses
  SysUtils;

const
  DecisionMs = 100;
  TopologyMs = 250;

constructor TLdNativeGuard.Create(const Policy: TLdGuardPolicy; Backend: TLdNativeBackend);
begin
  inherited Create;
  InitCriticalSection(FLock);
  FPolicy := Policy;
  FBackend := Backend;
  FState.Revision := 1;
  FState.SourceEpoch := 1;
  if not Backend.OwnsLayout then
    SelectMonitor;
  FProbe := Backend.CreateSessionProbe(Policy.DisableSessionGuard);
  if Check in [lsOk, lsUnsupported] then
    Exit;
  if FDiagnostic <> '' then
    raise ELazDesk.Create('Interactive desktop unavailable: ' + FDiagnostic)
  else
    raise ELazDesk.Create('Interactive desktop unavailable');
end;

destructor TLdNativeGuard.Destroy;
begin
  FProbe.Free;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TLdNativeGuard.SelectMonitor;
begin
  FState.Topology := EnumerateMonitors;
  if (FPolicy.Monitor >= Length(FState.Topology)) or
    (FState.Topology[FPolicy.Monitor].Bounds.W < 1) or
    (FState.Topology[FPolicy.Monitor].Bounds.H < 1) then
    raise ELazDesk.Create('Monitor not found or invalid');
  FState.Monitor := FState.Topology[FPolicy.Monitor];
  if (FPolicy.ExpectedNativeID <> 0) and
    (FPolicy.ExpectedNativeID <> FState.Monitor.NativeID) then
    raise ELazDesk.Create('Selected display identity does not match configuration');
  if (FPolicy.Region.W <> 0) and not ValidRect(FPolicy.Region, FState.Monitor.Bounds.W,
    FState.Monitor.Bounds.H) then
    raise ELazDesk.Create('Native region outside authorized source');
end;

procedure TLdNativeGuard.SourceChanged;
begin
  Inc(FState.Revision);
  Inc(FState.SourceEpoch);
end;

function TLdNativeGuard.CheckTopology: Boolean;
var
  Current: TKvmMonitors;
  I, J, Found, Selected: Integer;
  Changed: Boolean;
  Seen: array of Boolean;
begin
  if FBackend.OwnsLayout then
    Exit(True);
  Current := EnumerateMonitors;
  if (Length(Current) = 0) or (Length(Current) <> Length(FState.Topology)) then
    Exit(False);  // do not silently include new displays or switch targets
  Seen := nil;
  SetLength(Seen, Length(Current));
  Changed := False;
  Selected := -1;
  for I := 0 to High(FState.Topology) do
  begin
    Found := -1;
    for J := 0 to High(Current) do
      if not Seen[J] and (FState.Topology[I].NativeID = Current[J].NativeID) and
        (FState.Topology[I].Name = Current[J].Name) then
      begin
        Found := J;
        Break;
      end;
    if Found < 0 then
      Exit(False);
    Seen[Found] := True;
    if not SameMonitor(FState.Topology[I], Current[Found]) then
      Changed := True;
    if (FState.Topology[I].NativeID = FState.Monitor.NativeID) and
      (FState.Topology[I].Name = FState.Monitor.Name) then
    begin
      if Selected >= 0 then
        Exit(False);  // ambiguous target identity
      Selected := Found;
    end;
  end;
  if (Selected < 0) or (Current[Selected].Bounds.W < 1) or (Current[Selected].Bounds.H < 1) or
    (Current[Selected].PixelW < 1) or (Current[Selected].PixelH < 1) then
    Exit(False);
  if (FPolicy.Region.W <> 0) and not ValidRect(FPolicy.Region, Current[Selected].Bounds.W,
    Current[Selected].Bounds.H) then
    Exit(False);
  if not FBackend.FollowsTopology then
    Exit(not Changed);
  if Changed then
  begin
    // Same displays, new geometry: rebuild the buffers without selecting
    // another monitor or authorizing a new one.
    FState.Topology := Current;
    FState.Monitor := Current[Selected];
    SourceChanged;
    Inc(FState.ResetEpoch);
  end;
  Result := True;
end;

function TLdNativeGuard.Evaluate(const Source: TLdSourceState; NowMs: QWord): TLdStatus;
var
  Reason: string;
begin
  Result := FProbe.Poll(FVerified, FDiagnostic, FNativeError);
  if Source.Status = lsDenied then
    Result := lsDenied
  else if (Source.Status = lsSuspended) and (Result <> lsDenied) then
    Result := lsSuspended;
  if (Source.Status = lsOk) and (Source.Geometry <> FState.Geometry) then
  begin
    FState.Geometry := Source.Geometry;
    SourceChanged;
  end;
  if (Result in [lsOk, lsUnsupported]) and (FStatus = lsSuspended) then
  begin
    FTopologyAt := 0;
    SourceChanged;
    if FBackend.ResetOnResume then
      Inc(FState.ResetEpoch);
  end;
  if (Result = lsOk) and FProbe.ProvesAccess then
    FVerified := True;
  if (Result = lsUnsupported) and FVerified then
    Result := lsDenied;
  if (Result in [lsOk, lsUnsupported]) and
    ((FTopologyAt = 0) or (NowMs - FTopologyAt >= TopologyMs)) then
  begin
    FTopologyAt := NowMs;
    if not CheckTopology then
    begin
      FDiagnostic := 'Display identity/topology changed or is unavailable';
      Result := lsDenied;
    end;
  end;
  if not FProbe.StillBound(Reason) then
  begin
    FDiagnostic := Reason;
    Result := lsDenied;
  end;
end;

function TLdNativeGuard.Check(Force: Boolean): TLdStatus;
var
  Source: TLdSourceState;
  NowMs: QWord;
  Reason: string;
begin
  EnterCriticalSection(FLock);
  try
    if FClosed then
      Exit(lsClosed);
    if FLost then
      Exit(lsDenied);
    if (FPolicy.Revocation <> nil) and FPolicy.Revocation.Revoked(Reason) then
    begin
      FStatus := lsDenied;
      FDiagnostic := Reason;
      FLost := True;
      Exit(lsDenied);
    end;
    try
      Source := FBackend.PollSource;
      if Source.TopologyHint then
      begin
        FTopologyAt := 0;
        Force := True;
      end;
      NowMs := GetTickCount64;
      if not Force and (Source.Status = lsOk) and (Source.Geometry = FState.Geometry) and
        (FCheckedAt <> 0) and (NowMs - FCheckedAt < DecisionMs) then
        Exit(FStatus);
      FCheckedAt := NowMs;
      FNativeCheckedAt := NowMs;
      FNativeError := 0;
      Result := Evaluate(Source, NowMs);
    except
      on E: Exception do
      begin
        FDiagnostic := E.ClassName + ': ' + E.Message;
        Result := lsFailed;
      end;
    end;
    FStatus := Result;
    if not (Result in [lsOk, lsUnsupported, lsSuspended]) then
      FLost := True;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TLdNativeGuard.Allows(Status: TLdStatus): Boolean;
begin
  Result := (Status = lsOk) or (FPolicy.AllowUnverified and (Status = lsUnsupported));
end;

function TLdNativeGuard.InputAllowed: Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result := FPolicy.Input and not FClosed and not FLost and Allows(FStatus);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TLdNativeGuard.Alive: Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result := not FClosed and not FLost;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TLdNativeGuard.State: TLdGuardState;
begin
  EnterCriticalSection(FLock);
  try
    Result := FState;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TLdNativeGuard.Details: TLdDesktopAccessInfo;
begin
  Result := Default(TLdDesktopAccessInfo);
  EnterCriticalSection(FLock);
  try
    Result.Status := FStatus;
    Result.Diagnostic := FDiagnostic;
    Result.BackendFallback := FFallback;
    Result.NativeCheckedAt := FNativeCheckedAt;
    Result.NativeCheckKnown := FNativeCheckedAt <> 0;
    Result.NativeError := FNativeError;
    Result.Revoked := FLost or FClosed;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TLdNativeGuard.NextRevision;
begin
  EnterCriticalSection(FLock);
  try
    SourceChanged;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TLdNativeGuard.ReplaceBackend(Backend: TLdNativeBackend; const Reason: string);
begin
  EnterCriticalSection(FLock);
  try
    FBackend := Backend;
    FFallback := Reason;
    SourceChanged;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TLdNativeGuard.SetFallback(const Reason: string);
begin
  EnterCriticalSection(FLock);
  try
    FFallback := Reason;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TLdNativeGuard.Close;
begin
  EnterCriticalSection(FLock);
  try
    FClosed := True;
    FBackend := nil;
    FreeAndNil(FProbe);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

end.

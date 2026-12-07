unit lazdesk.input.shared;

{$mode objfpc}
{$H+}
{$B-}

interface

uses
  lazdesk.core,
  lazdesk.input;

type
  /// Owner-thread only. Each peer receives its own logical injector. The
  // hub outlives its peers through interface references (no reference cycle).
  ILdSharedInput = interface
    ['{CCFA390A-7B7B-4815-BCB2-17D94B3D9D41}']
    /// Create an injector that tracks one peer's input ownership independently.
    function NewPeer: ILdInputInjector;
    /// Retry pending native releases across shared input owners.
    function RetryRelease: TLdStatus;
  end;

/// Wrap a native injector with per-peer held-key and button accounting.
function CreateSharedInput(const Native: ILdInputInjector): ILdSharedInput;

implementation

uses
  SysUtils;

type
  TLdInputHub = class(TInterfacedObject, ILdSharedInput)
  private
    FNative: ILdInputInjector;
    FKeys: array[1..255] of Integer;
    FButtons: array[1..3] of Integer;
    FGeneration: QWord;
    FX, FY: Word;
    FBlocked, FNeedsReset: Boolean;
    procedure ResetAll;
    function Emit(const E: TLdInputEvent): TLdStatus;
  public
    constructor Create(const Native: ILdInputInjector);
    function NewPeer: ILdInputInjector;
    function RetryRelease: TLdStatus;
  end;

  TLdInputPeer = class(TInterfacedObject, ILdInputInjector, ILdInputRecovery, ILdInputShortcutGate)
  private
    FHub: TLdInputHub;
    FKeep: ILdSharedInput;
    FGeneration: QWord;
    FKeys: array[1..255] of Boolean;
    FButtons: array[1..3] of Boolean;
    procedure SyncGeneration;
  public
    constructor Create(Hub: TLdInputHub);
    destructor Destroy; override;
    function Inject(const E: TLdInputEvent): TLdStatus;
    procedure ReleaseAll;
    function RetryRelease: TLdStatus;
    function ShortcutReady: TLdStatus;
  end;

constructor TLdInputHub.Create(const Native: ILdInputInjector);
begin
  inherited Create;
  if Native = nil then
    raise ELazDesk.Create('Shared input requires an injector');
  FNative := Native;
  FGeneration := 1;
end;

function TLdInputHub.NewPeer: ILdInputInjector;
begin
  Result := TLdInputPeer.Create(Self);
end;

procedure TLdInputHub.ResetAll;
begin
  // A native injector may release ALL keys itself after a failed call.
  // Invalidate every peer's logical state, not just the failing peer.
  Inc(FGeneration);
  FillChar(FKeys, SizeOf(FKeys), 0);
  FillChar(FButtons, SizeOf(FButtons), 0);
  FNeedsReset := True;
  FBlocked := True;
  RetryRelease;
end;

function TLdInputHub.RetryRelease: TLdStatus;
var
  Recovery: ILdInputRecovery;
begin
  Result := lsOk;
  if not FBlocked then
    Exit;
  try
    if FNeedsReset then
    begin
      FNative.ReleaseAll;
      FNeedsReset := False;
    end;
    if Supports(FNative, ILdInputRecovery, Recovery) then
      Result := Recovery.RetryRelease;
  except
    Result := lsAgain;
  end;
  FBlocked := Result <> lsOk;
end;

function TLdInputHub.Emit(const E: TLdInputEvent): TLdStatus;
begin
  if RetryRelease <> lsOk then
    Exit(lsAgain);
  try
    Result := FNative.Inject(E);
  except
    Result := lsFailed;
  end;
  if Result <> lsOk then
  begin
    ResetAll;
    Exit;
  end;
  if E.Kind in [ikMove, ikButton] then
  begin
    FX := E.X;
    FY := E.Y;
  end;
end;

constructor TLdInputPeer.Create(Hub: TLdInputHub);
begin
  inherited Create;
  FHub := Hub;
  FKeep := Hub;
  FGeneration := Hub.FGeneration;
end;

destructor TLdInputPeer.Destroy;
begin
  ReleaseAll;
  FHub := nil;
  FKeep := nil;
  inherited Destroy;
end;

procedure TLdInputPeer.SyncGeneration;
begin
  if FGeneration <> FHub.FGeneration then
  begin
    FillChar(FKeys, SizeOf(FKeys), 0);
    FillChar(FButtons, SizeOf(FButtons), 0);
    FGeneration := FHub.FGeneration;
  end;
end;

function TLdInputPeer.RetryRelease: TLdStatus;
begin
  Result := FHub.RetryRelease;
  SyncGeneration;
end;

function TLdInputPeer.ShortcutReady: TLdStatus;
var
  I: Integer;
begin
  if RetryRelease <> lsOk then
    Exit(lsAgain);
  for I := Low(FHub.FKeys) to High(FHub.FKeys) do
    if FHub.FKeys[I] <> 0 then
      Exit(lsAgain);
  for I := Low(FHub.FButtons) to High(FHub.FButtons) do
    if FHub.FButtons[I] <> 0 then
      Exit(lsAgain);
  Result := lsOk;
end;

function TLdInputPeer.Inject(const E: TLdInputEvent): TLdStatus;
var
  K: Integer;
begin
  if not ValidInput(E) then
    Exit(lsInvalid);
  if RetryRelease <> lsOk then
    Exit(lsAgain);
  K := E.Code;
  case E.Kind of
    ikKey:
      if E.Down then
      begin
        if FKeys[K] then  // auto-repeat from its current owner
          Exit(FHub.Emit(E));
        if FHub.FKeys[K] = 0 then
        begin
          Result := FHub.Emit(E);
          if Result <> lsOk then
            Exit;
        end;
        FKeys[K] := True;
        Inc(FHub.FKeys[K]);
      end
      else
      begin
        if not FKeys[K] then
          Exit(lsOk);
        FKeys[K] := False;
        Dec(FHub.FKeys[K]);
        if FHub.FKeys[K] = 0 then
          Exit(FHub.Emit(E));
      end;
    ikButton:
      if E.Down then
      begin
        if FButtons[K] then
          Exit(lsOk);
        if FHub.FButtons[K] = 0 then
        begin
          Result := FHub.Emit(E);
          if Result <> lsOk then
            Exit;
        end;
        FButtons[K] := True;
        Inc(FHub.FButtons[K]);
      end
      else
      begin
        if not FButtons[K] then
          Exit(lsOk);
        FButtons[K] := False;
        Dec(FHub.FButtons[K]);
        if FHub.FButtons[K] = 0 then
          Exit(FHub.Emit(E));
      end;
  else
    Exit(FHub.Emit(E));
  end;
  Result := lsOk;
end;

procedure TLdInputPeer.ReleaseAll;
var
  E: TLdInputEvent;
  K: Integer;
begin
  SyncGeneration;
  // Never synthesize a down; release only this peer's held references.
  E := Default(TLdInputEvent);
  E.Kind := ikKey;
  for K := 1 to 255 do
    if FKeys[K] then
    begin
      E.Code := K;
      if Inject(E) <> lsOk then
      begin
        FHub.ResetAll;
        SyncGeneration;
        Exit;
      end;
    end;
  E.Kind := ikButton;
  E.X := FHub.FX;
  E.Y := FHub.FY;
  for K := 1 to 3 do
    if FButtons[K] then
    begin
      E.Code := K;
      if Inject(E) <> lsOk then
      begin
        FHub.ResetAll;
        SyncGeneration;
        Exit;
      end;
    end;
end;

function CreateSharedInput(const Native: ILdInputInjector): ILdSharedInput;
begin
  Result := TLdInputHub.Create(Native);
end;

end.

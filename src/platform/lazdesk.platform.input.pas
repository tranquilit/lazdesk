unit lazdesk.platform.input;

{$mode objfpc}
{$H+}
{$B-}

// Held-key bookkeeping and access checks common to every native injector.

interface

uses
  lazdesk.core,
  lazdesk.desktop,
  lazdesk.clipboard,
  lazdesk.input,
  lazdesk.desktop.worker,
  lazdesk.platform.backend,
  lazdesk.platform.guard;

type
  /// Exclusive input into the desktop of one native capture context.
  TLdNativeInput = class(TInterfacedObject, ILdInputInjector, ILdInputRecovery)
  private
    FContext: ILdNativeContext;
    FGuard: TLdNativeGuard;
    FInjector: TLdNativeInjector;
    FKeys: array[0..255] of Boolean;
    FButtons: array[1..3] of Boolean;
    FX, FY: Word;
    FFreshCheck, FReleasePending, FLeased: Boolean;
    procedure Send(const E: TLdInputEvent);
    procedure SendText(const E: TLdInputEvent);
    procedure SendKey(Key: Word; Down: Boolean);
  public
    constructor Create(const Desktop: ILdDesktopContext);
    destructor Destroy; override;
    function Inject(const E: TLdInputEvent): TLdStatus;
    procedure ReleaseAll;
    function RetryRelease: TLdStatus;
  end;

  /// Input and clipboard of a capture context, served by their own thread.
  TLdNativeInteraction = class(TInterfacedObject, ILdDesktopInteraction)
  private
    FDesktop: ILdDesktopContext;
    FGuard: TLdNativeGuard;
    FNeedInput: Boolean;
  public
    constructor Create(const Desktop: ILdDesktopContext; NeedInput: Boolean);
    procedure OpenInteraction(NeedClipboard: Boolean; out Input: ILdInputInjector;
      out Clipboard: ILdClipboard);
    function CheckInteraction(out Revision: QWord): TLdStatus;
  end;

/// Whether input may run beside the capture of this context.
function SupportsInteraction(const Desktop: ILdDesktopContext): Boolean;

implementation

uses
  SysUtils,
  lazdesk.platform.services;

var
  LeaseLock: TRTLCriticalSection;
  Leased: Boolean;

constructor TLdNativeInput.Create(const Desktop: ILdDesktopContext);
begin
  inherited Create;
  if not Supports(Desktop, ILdNativeContext, FContext) or
    not FContext.Guard.InputAllowed then
    raise ELazDesk.Create('Native input denied or unavailable');
  FGuard := FContext.Guard;
  EnterCriticalSection(LeaseLock);
  try
    if Leased then
      raise ELazDesk.Create('Native input already leased');
    Leased := True;
    FLeased := True;
  finally
    LeaveCriticalSection(LeaseLock);
  end;
  FFreshCheck := FContext.Source.NeedsFreshCheck;
  FInjector := FContext.Source.CreateInjector;
end;

destructor TLdNativeInput.Destroy;
begin
  if FInjector <> nil then
    ReleaseAll;
  FInjector.Free;
  FContext := nil;
  if FLeased then
  begin
    EnterCriticalSection(LeaseLock);
    Leased := False;
    LeaveCriticalSection(LeaseLock);
  end;
  inherited Destroy;
end;

procedure TLdNativeInput.Send(const E: TLdInputEvent);
begin
  // Every physical event, including releases, needs a current decision.
  // An incompletely verified session was accepted when input was opened.
  if not (FGuard.Check(FFreshCheck) in [lsOk, lsUnsupported]) then
    raise ELazDesk.Create('Desktop access revoked');
  FInjector.Send(E, FContext.Surface.Bounds);
end;

// Suspend only the modifiers injected by this session, so that the target does
// not interpret Unicode text as a Ctrl/Alt shortcut.
procedure TLdNativeInput.SendText(const E: TLdInputEvent);
const
  ModifierKeys: array[0..10] of Byte = ($10, $11, $12, $5b, $5c,
    $a0, $a1, $a2, $a3, $a4, $a5);
var
  I: Integer;
  M: TLdInputEvent;
  Released: array[0..High(ModifierKeys)] of Boolean;
begin
  if FInjector.HandlesTextModifiers then
  begin
    Send(E);
    Exit;
  end;
  FillChar(Released, SizeOf(Released), 0);
  M := Default(TLdInputEvent);
  M.Kind := ikKey;
  try
    for I := Low(ModifierKeys) to High(ModifierKeys) do
      if FKeys[ModifierKeys[I]] then
      begin
        M.Code := ModifierKeys[I];
        Send(M);
        Released[I] := True;
      end;
    Send(E);
  finally
    M.Down := True;
    for I := High(ModifierKeys) downto Low(ModifierKeys) do
      if Released[I] then
      begin
        M.Code := ModifierKeys[I];
        Send(M);
      end;
  end;
end;

procedure TLdNativeInput.SendKey(Key: Word; Down: Boolean);
var
  E: TLdInputEvent;
begin
  E := Default(TLdInputEvent);
  E.Kind := ikKey;
  E.Code := Key;
  E.Down := Down;
  // Mark before attempting a down: a failed native call may be partial.
  if Down then
    FKeys[Key] := True;
  Send(E);
  FKeys[Key] := Down;
end;

function TLdNativeInput.Inject(const E: TLdInputEvent): TLdStatus;
begin
  if not ValidInput(E) then
    Exit(lsInvalid);
  if not FGuard.InputAllowed then
    Exit(lsDenied);
  // Do not start a new input sequence while a previous release is pending.
  if RetryRelease <> lsOk then
    Exit(lsAgain);
  if E.Kind in [ikMove, ikButton] then
  begin
    FX := E.X;
    FY := E.Y;
  end;
  if (E.Kind = ikButton) and E.Down then
    FButtons[E.Code] := True;
  try
    case E.Kind of
      ikText:
        SendText(E);
      ikKey:
        FInjector.Key(Word(E.Code), E.Down, @SendKey);
    else
      Send(E);
    end;
    if E.Kind = ikButton then
      FButtons[E.Code] := E.Down;
    Result := lsOk;
  except
    ReleaseAll;
    Result := lsFailed;
  end;
end;

procedure TLdNativeInput.ReleaseAll;
var
  E: TLdInputEvent;
  I: Integer;
begin
  FInjector.ResetKeys;
  FReleasePending := False;
  E := Default(TLdInputEvent);
  E.Kind := ikKey;
  for I := 1 to High(FKeys) do
    if FKeys[I] then
    begin
      E.Code := I;
      try
        Send(E);
        FKeys[I] := False;
      except
        FReleasePending := True;
      end;
    end;
  E.Kind := ikButton;
  E.X := FX;
  E.Y := FY;
  for I := Low(FButtons) to High(FButtons) do
    if FButtons[I] then
    begin
      E.Code := I;
      try
        Send(E);
        FButtons[I] := False;
      except
        FReleasePending := True;
      end;
    end;
end;

function TLdNativeInput.RetryRelease: TLdStatus;
begin
  if FReleasePending then
    ReleaseAll;
  Result := lsOk;
  if FReleasePending then
    Result := lsAgain;
end;

function SupportsInteraction(const Desktop: ILdDesktopContext): Boolean;
var
  Context: ILdNativeContext;
begin
  Result := Supports(Desktop, ILdNativeContext, Context) and Context.Source.ParallelInput;
end;

constructor TLdNativeInteraction.Create(const Desktop: ILdDesktopContext; NeedInput: Boolean);
begin
  inherited Create;
  FDesktop := Desktop;
  FGuard := (Desktop as ILdNativeContext).Guard;
  FNeedInput := NeedInput;
end;

procedure TLdNativeInteraction.OpenInteraction(NeedClipboard: Boolean;
  out Input: ILdInputInjector; out Clipboard: ILdClipboard);
begin
  Input := nil;
  Clipboard := nil;
  if FNeedInput then
    Input := TLdNativeInput.Create(FDesktop);
  if NeedClipboard then
    Clipboard := TLdNativeClipboard.Create;
end;

function TLdNativeInteraction.CheckInteraction(out Revision: QWord): TLdStatus;
begin
  Result := FGuard.Check;
  Revision := FGuard.State.Revision;
end;

initialization
  InitCriticalSection(LeaseLock);

finalization
  DoneCriticalSection(LeaseLock);

end.

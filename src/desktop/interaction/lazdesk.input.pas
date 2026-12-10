unit lazdesk.input;

{$mode objfpc}
{$H+}{$B-}

interface

uses
  Classes,
  lazdesk.core;

const
  /// A keyboard text commit, not bulk clipboard data.
  LDMaxInputText = 64;
  /// Maximum number of retained text-operation receipts.
  LDMaxTextReceipts = 64;
  /// Maximum number of keys in a shortcut request.
  LDMaxShortcutKeys = 8;
  /// Maximum number of retained shortcut receipts.
  LDMaxShortcutReceipts = 16;

type
  /// Kind of remote input operation (pointer, key, wheel or text).
  TLdInputKind = (ikMove, ikButton, ikKey, ikWheel, ikText);

  /// V1 keys use documented logical VK codes, not physical scancodes.
  // X/Y are normalized 0..65535 in the current source geometry.
  TLdInputEvent = record
    Kind: TLdInputKind;
    X, Y: Word;
    Code: Cardinal;
    Down: Boolean;
    Wheel: SmallInt;
  end;

  /// Sequence of input events.
  TLdInputEvents = array of TLdInputEvent;

  /// Sequence of virtual key codes in an atomic shortcut request.
  TLdShortcutKeys = array of Word;

  /// Applied counts logical press/release events, NOT a guarantee that the
  // target application executed the shortcut. No automatic replay.
  TLdShortcutReceipt = record
    RequestId: QWord;
    Requested, Applied: Word;
    Status: TLdStatus;
  end;

  /// A receipt reports the confirmed prefix, not a promise that the
  // application accepted the characters. Never replay a failed suffix
  // automatically: the native API may have partially injected it.
  TLdTextReceipt = record
    RequestId: QWord;
    Requested, Injected: Word;
    Status: TLdStatus;
  end;

  /// Native-context interface for injecting and releasing remote input.
  ILdInputInjector = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A17}']
    /// Attempt to inject one validated input event into the desktop.
    function Inject(const E: TLdInputEvent): TLdStatus;
    /// Release input state held by this injector, including keys and buttons.
    procedure ReleaseAll;
  end;

  /// Optional recovery for a partially failed native release. The injector
  // must never bypass desktop authorization while retrying.
  ILdInputRecovery = interface
    ['{FFCC0E79-F043-40D8-9D2D-7BBEAD578524}']
    /// Retry a previously incomplete input release.
    function RetryRelease: TLdStatus;
  end;

  /// Optional gate for arbiters with multiple input owners. Shortcut requests
  // require an idle logical keyboard and mouse across all peers.
  ILdInputShortcutGate = interface
    ['{50306E8C-1C8A-42BD-B54B-041310D62100}']
    /// Check whether a shortcut may be injected without conflicting held input.
    function ShortcutReady: TLdStatus;
  end;

  /// Callback receiving a normalized virtual-key transition from the AltGr state machine.
  TLdKeyAction = procedure(Key: Word; Down: Boolean) of object;

  /// Windows right Alt may be accompanied by a synthetic Ctrl. Suppress
  // session-injected Ctrl while AltGr is held on X11/Wayland. The caller
  // tracks actual key downs, releases them on failure, then calls Reset.
  TLdAltGrState = class
  private
    fCtrlHeld: array[0..2] of Boolean;
    fAltGrHeld: Boolean;
  public
    /// Normalize a key transition while tracking AltGr-related state.
    procedure Apply(Key: Word; Down: Boolean; Action: TLdKeyAction);
    /// Reset AltGr normalization state.
    procedure Reset;
  end;

  /// Owner-thread keyboard routing for a viewer receiving logical key events
  // and UTF-8 commits from its local UI. A printable key is never sent both
  // as a physical key and as text for the same press.
  TLdKeyboardState = class
  private
    fHeld: set of Byte;
    fPendingKey: Word;
    fAllowText: Boolean;
    procedure AppendKey(var Events: TLdInputEvents; Key: Word; Down: Boolean);
    function GetHasHeld: Boolean;
  public
    constructor Create;
    /// Clear local routing state; the caller must reset remote held input.
    procedure Reset;
    /// Produce key transitions and return true if the UI should consume Key.
    // RightAlt is a native right-Alt snapshot when the UI can distinguish it.
    function KeyDown(Key: Word; Shift: TShiftState; RightAlt: Boolean;
      out Events: TLdInputEvents): Boolean;
    /// Resolve a deferred shortcut before releasing any of its modifiers.
    function KeyUp(Key: Word; Shift: TShiftState;
      out Events: TLdInputEvents): Boolean;
    /// Prefer a validated Unicode commit over an ambiguous Ctrl+Alt key down.
    function TextCommit(const Text: RawByteString): Boolean;
    /// Flush an unresolved ambiguous shortcut before another input action.
    procedure FlushPending(out Events: TLdInputEvents);
    /// True if key downs have been emitted and have not yet been released.
    property HasHeld: Boolean read GetHasHeld;
  end;

  /// Source of portable input events.
  ILdInputSource = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A18}']
    /// Retrieve the next available input event.
    function Next(out E: TLdInputEvent): TLdStatus;
  end;

/// Validate an input event before serialization or injection.
function ValidInput(const E: TLdInputEvent): Boolean;
/// Validate a key combination and construct the corresponding input transitions.
function BuildShortcut(const Keys: array of Word; out Events: TLdInputEvents): Boolean;
/// Decode a complete UTF-8 keyboard commit to Unicode scalar events. Invalid
// or control sequences produce no events; no locale/codepage conversion.
function DecodeInputText(const UTF8: RawByteString; out Events: TLdInputEvents): Boolean;
/// Test whether a virtual key is classified as printable by the input mapping.
function IsPrintableKey(Key: Word): Boolean;

implementation

procedure TLdAltGrState.Reset;
begin
  FillChar(fCtrlHeld, SizeOf(fCtrlHeld), 0);
  fAltGrHeld := False;
end;

procedure TLdAltGrState.Apply(Key: Word; Down: Boolean; Action: TLdKeyAction);
const
  CtrlKeys: array[0..2] of Word = ($11, $a2, $a3);
var
  I: Integer;
begin
  for I := Low(CtrlKeys) to High(CtrlKeys) do
    if Key = CtrlKeys[I] then
    begin
      if not fAltGrHeld then
        Action(Key, Down);
      fCtrlHeld[I] := Down;
      Exit;
    end;
  if Key <> $a5 then
  begin
    Action(Key, Down);
    Exit;
  end;
  if Down = fAltGrHeld then
    Exit;
  if Down then
  begin
    for I := Low(CtrlKeys) to High(CtrlKeys) do
      if fCtrlHeld[I] then
        Action(CtrlKeys[I], False);
    Action(Key, True);
    fAltGrHeld := True;
  end
  else
  begin
    Action(Key, False);
    fAltGrHeld := False;
    for I := Low(CtrlKeys) to High(CtrlKeys) do
      if fCtrlHeld[I] then
        Action(CtrlKeys[I], True);
  end;
end;

constructor TLdKeyboardState.Create;
begin
  inherited Create;
  Reset;
end;

procedure TLdKeyboardState.Reset;
begin
  fHeld := [];
  fPendingKey := 0;
  fAllowText := True;
end;

function TLdKeyboardState.GetHasHeld: Boolean;
begin
  Result := fHeld <> [];
end;

procedure TLdKeyboardState.AppendKey(var Events: TLdInputEvents; Key: Word;
  Down: Boolean);
var
  N: Integer;
begin
  N := Length(Events);
  SetLength(Events, N + 1);
  Events[N] := Default(TLdInputEvent);
  Events[N].Kind := ikKey;
  Events[N].Code := Key;
  Events[N].Down := Down;
  if Down then
    Include(fHeld, Byte(Key))
  else
    Exclude(fHeld, Byte(Key));
end;

procedure TLdKeyboardState.FlushPending(out Events: TLdInputEvents);
begin
  Events := nil;
  if fPendingKey = 0 then
    Exit;
  AppendKey(Events, fPendingKey, True);
  fPendingKey := 0;
  fAllowText := False;
end;

function TLdKeyboardState.KeyDown(Key: Word; Shift: TShiftState;
  RightAlt: Boolean; out Events: TLdInputEvents): Boolean;
var
  AltGr, Ctrl, Alt, Meta, TextKey, Ambiguous: Boolean;
begin
  // A subsequent key event ends the previous key's synchronous text window.
  // If Ctrl+Alt did not produce text, preserve it as a physical shortcut.
  FlushPending(Events);
  Result := False;
  Ctrl := (ssCtrl in Shift) or (fHeld * [$11, $a2, $a3] <> []);
  Alt := (ssAlt in Shift) or (fHeld * [$12, $a4, $a5] <> []);
  Meta := (Shift * [ssMeta, ssSuper, ssHyper] <> []) or
    (fHeld * [$5b, $5c] <> []);
  AltGr := (ssAltGr in Shift) or RightAlt or ($a5 in fHeld);
  Ambiguous := Ctrl and Alt and not AltGr and not Meta;
  fAllowText := not Meta and (AltGr or Ambiguous or (not Ctrl and not Alt));

  // A widgetset may report an unknown/extended LCL key or an IME processing
  // key. These have no V1 virtual-key identity: wait for a Unicode commit.
  if (Key = 0) or (Key > 255) or (Key in [$e5, $e7]) then
    Exit;

  // Once a key down has gone out physically, keep repeat and release on
  // that same path even if the modifiers change before the key is released.
  if Byte(Key) in fHeld then
  begin
    fAllowText := False;
    AppendKey(Events, Key, True);
    Exit(True);
  end;

  TextKey := IsPrintableKey(Key);
  if TextKey and fAllowText then
  begin
    if Ambiguous then
      fPendingKey := Key;
    // Do not consume the local KeyDown: LCL still needs to generate UTF-8.
    // Explicit AltGr and ordinary text also allow dead keys with no commit.
    Exit;
  end;

  // Modifier keys may precede a text commit (e.g. Shift, AltGr, IME). Keep
  // their transitions for shortcuts and pointer gestures. The native text
  // injector already suspends modifiers while injecting Unicode.
  if not (Key in [$10, $11, $12, $a0..$a5]) then
    fAllowText := False
  else if Key in [$11, $a2, $a3] then
    fAllowText := not Meta and (AltGr or Alt)
  else if Key in [$12, $a4, $a5] then
    fAllowText := not Meta and (AltGr or Ctrl or (Key = $a5));
  AppendKey(Events, Key, True);
  Result := True;
end;

function TLdKeyboardState.KeyUp(Key: Word; Shift: TShiftState;
  out Events: TLdInputEvents): Boolean;
begin
  // In particular, Ctrl/Alt up must not precede a deferred shortcut down.
  FlushPending(Events);
  Result := False;
  if (Key = 0) or (Key > 255) then
    Exit;
  if Byte(Key) in fHeld then
  begin
    AppendKey(Events, Key, False);
    Result := True;
  end;
  // LCL commits normally arrive between down and up. Allow later standalone
  // composition commits once the shortcut modifiers have been released.
  fAllowText := (Shift * [ssCtrl, ssAlt, ssMeta, ssSuper, ssHyper] = []) and
    (fHeld * [$11, $12, $5b, $5c, $a2..$a5] = []);
end;

function TLdKeyboardState.TextCommit(const Text: RawByteString): Boolean;
var
  Events: TLdInputEvents;
begin
  Result := fAllowText and DecodeInputText(Text, Events);
  if Result then
    fPendingKey := 0;
end;

function ValidInput(const E: TLdInputEvent): Boolean;
begin
  case E.Kind of
    ikMove:
      Result := (E.Code = 0) and not E.Down and (E.Wheel = 0);
    ikButton:
      Result := (E.Code >= 1) and (E.Code <= 3) and (E.Wheel = 0);
    ikKey:
      Result := (E.Code >= 1) and (E.Code <= 255) and (E.Wheel = 0);
    ikWheel:
      Result := (E.Code <= 1) and not E.Down and (E.Wheel <> 0) and (Abs(Integer(E.Wheel)) <= 20);
    ikText:
      Result := (E.Code >= 32) and (E.Code <= $10ffff) and not ((E.Code >= $d800) and
        (E.Code <= $dfff)) and not E.Down and (E.Wheel = 0);
  else
    Result := False;
  end;
end;

function BuildShortcut(const Keys: array of Word; out Events: TLdInputEvents): Boolean;
var
  I, J, N: Integer;
begin
  Events := nil;
  N := Length(Keys);
  Result := False;
  if (N < 1) or (N > LDMaxShortcutKeys) then
    Exit;
  for I := 0 to N - 1 do
  begin
    if (Keys[I] < 1) or (Keys[I] > 255) then
      Exit;
    for J := 0 to I - 1 do
      if Keys[I] = Keys[J] then
        Exit;
  end;
  SetLength(Events, 2 * N);
  for I := 0 to N - 1 do
  begin
    Events[I].Kind := ikKey;
    Events[I].Code := Keys[I];
    Events[I].Down := True;
    Events[2 * N - 1 - I] := Events[I];
    Events[2 * N - 1 - I].Down := False;
  end;
  Result := True;
end;

function IsPrintableKey(Key: Word): Boolean;
begin
  // Logical LCL/Win32 key values: characters, OEM punctuation, keypad.
  // Backspace, Tab, Enter, Escape, navigation and function keys stay keys.
  if Key > 255 then
    Exit(False);
  Result := (Key = $20) or (Key in [$30..$39, $41..$5a, $60..$6f,
    $ba..$c2, $db..$df, $e1..$e2]);
end;

function DecodeInputText(const UTF8: RawByteString;
  out Events: TLdInputEvents): Boolean;
var
  I, J, N, Count: Integer;
  B: Byte;
  Code, MinCode: Cardinal;
  E: TLdInputEvent;
  Pending: TLdInputEvents;
begin
  Events := nil;
  Result := False;
  if (UTF8 = '') or (Length(UTF8) > 4 * LDMaxInputText) then
    Exit;
  SetLength(Pending, LDMaxInputText);
  Count := 0;
  I := 1;
  while I <= Length(UTF8) do
  begin
    if Count = LDMaxInputText then
      Exit;
    B := Ord(UTF8[I]);
    Inc(I);
    if B < $80 then
    begin
      N := 0;
      Code := B;
      MinCode := 0;
    end
    else if (B >= $c2) and (B <= $df) then
    begin
      N := 1;
      Code := B and $1f;
      MinCode := $80;
    end
    else if (B >= $e0) and (B <= $ef) then
    begin
      N := 2;
      Code := B and $0f;
      MinCode := $800;
    end
    else if (B >= $f0) and (B <= $f4) then
    begin
      N := 3;
      Code := B and 7;
      MinCode := $10000;
    end
    else
      Exit;
    if Length(UTF8) - I + 1 < N then
      Exit;
    for J := 1 to N do
    begin
      B := Ord(UTF8[I]);
      Inc(I);
      if (B and $c0) <> $80 then
        Exit;
      Code := (Code shl 6) or (B and $3f);
    end;
    if (Code < MinCode) or ((Code >= $7f) and (Code <= $9f)) then
      Exit;
    E := Default(TLdInputEvent);
    E.Kind := ikText;
    E.Code := Code;
    if not ValidInput(E) then
      Exit;
    Pending[Count] := E;
    Inc(Count);
  end;
  SetLength(Pending, Count);
  Events := Pending;
  Result := True;
end;

end.

program test_keyboard_state;

{$mode objfpc}{$H+}{$B-}

uses
  Classes, SysUtils, lazdesk.core, lazdesk.input;

const
  Ctrl = $11;
  Alt = $12;
  RightAlt = $a5;
  ShiftKey = $10;
  KeyA = $41;
  KeyC = $43;
  KeyE = $45;
  Key0 = $30;
  KeyF4 = $73;
  KeyDelete = $2e;
  Euro: RawByteString = #$e2#$82#$ac;
  EAcute: RawByteString = #$c3#$a9;
  ECircumflex: RawByteString = #$c3#$aa;
  Emoji: RawByteString = #$f0#$9f#$98#$80;

procedure Check(Value: Boolean; const Reason: string);
begin
  if not Value then
    raise ELazDesk.Create(Reason);
end;

var
  K: TLdKeyboardState;
  E: TLdInputEvents;
  I: Integer;
  Symbols: RawByteString;

procedure CheckEvent(Index: Integer; Code: Word; Down: Boolean);
begin
  Check(Index < Length(E), 'Missing key event');
  Check((E[Index].Kind = ikKey) and (E[Index].Code = Code) and
    (E[Index].Down = Down) and ValidInput(E[Index]), 'Unexpected key transition');
end;

procedure Down(Code: Word; S: TShiftState; NativeRightAlt, Consume: Boolean;
  Count: Integer);
begin
  Check(K.KeyDown(Code, S, NativeRightAlt, E) = Consume, 'Unexpected KeyDown consumption');
  Check(Length(E) = Count, 'Unexpected KeyDown event count');
end;

procedure Up(Code: Word; S: TShiftState; Consume: Boolean; Count: Integer);
begin
  Check(K.KeyUp(Code, S, E) = Consume, 'Unexpected KeyUp consumption');
  Check(Length(E) = Count, 'Unexpected KeyUp event count');
end;

procedure Commit(const Text: RawByteString);
begin
  Check(K.TextCommit(Text), 'Expected valid UTF-8 commit');
end;

begin
  K := TLdKeyboardState.Create;
  try
    Down(KeyA, [], False, False, 0);
    Commit('a');
    Down(KeyA, [], False, False, 0); // auto-repeat
    Commit('a');
    Up(KeyA, [], False, 0);
    Check(not K.HasHeld, 'Text left a held key');

    Down(ShiftKey, [ssShift], False, True, 1);
    CheckEvent(0, ShiftKey, True);
    Down(KeyA, [ssShift], False, False, 0);
    Commit('A');
    Up(KeyA, [ssShift], False, 0);
    Up(ShiftKey, [], True, 1);
    CheckEvent(0, ShiftKey, False);

    // Explicit AltGr; exercise all of the common French third-level symbols.
    Down(RightAlt, [ssAltGr], True, True, 1);
    CheckEvent(0, RightAlt, True);
    Symbols := '@#~{}[]|\`';
    for I := 1 to Length(Symbols) do
    begin
      Down(Key0, [ssAltGr], True, False, 0);
      Commit(Copy(Symbols, I, 1));
      Up(Key0, [ssAltGr], False, 0);
    end;
    Down(KeyE, [ssAltGr], True, False, 0);
    Commit(Euro);
    Up(KeyE, [ssAltGr], False, 0);
    Up(RightAlt, [], True, 1);
    CheckEvent(0, RightAlt, False);
    Check(not K.HasHeld, 'AltGr left a held key');

    // A generic Alt code, Ctrl synthesis, and a native right-Alt snapshot.
    Down(Ctrl, [ssCtrl], False, True, 1);
    Down(Alt, [ssCtrl, ssAlt], True, True, 1);
    Down(Key0, [ssCtrl, ssAlt], True, False, 0);
    Commit('@');
    Up(Key0, [ssCtrl, ssAlt], False, 0);
    Up(Alt, [ssCtrl], True, 1);
    Up(Ctrl, [], True, 1);
    Check(not K.HasHeld, 'Generic right Alt left a held key');

    // Some widgetsets report Alt without Ctrl, but expose native right Alt.
    Down(Alt, [ssAlt], True, True, 1);
    Down(Key0, [ssAlt], True, False, 0);
    Commit('@');
    Up(Key0, [ssAlt], False, 0);
    Down($dd, [ssAlt], True, False, 0); // AltGr dead key without a commit
    Up($dd, [ssAlt], False, 0);
    Up(Alt, [], True, 1);
    Down(KeyE, [], False, False, 0);
    Commit(ECircumflex);
    Up(KeyE, [], False, 0);

    // Ambiguous Ctrl+Alt: text wins if it arrives; no synthetic key-up.
    Down(Ctrl, [ssCtrl], False, True, 1);
    Down(Alt, [ssCtrl, ssAlt], False, True, 1);
    Down(Key0, [ssCtrl, ssAlt], False, False, 0);
    Commit('@');
    Up(Key0, [ssCtrl, ssAlt], False, 0);
    Down(KeyE, [ssCtrl, ssAlt], False, False, 0);
    Commit(Euro);
    Up(KeyE, [ssCtrl, ssAlt], False, 0);
    // With no printable commit, the same modifier combination is a shortcut.
    Down(KeyC, [ssCtrl, ssAlt], False, False, 0);
    Check(not K.TextCommit(#3), 'Control byte treated as text');
    Up(KeyC, [ssCtrl, ssAlt], True, 2);
    CheckEvent(0, KeyC, True);
    CheckEvent(1, KeyC, False);
    // A modifier release must follow the deferred key-down, not precede it.
    Down(KeyC, [ssCtrl, ssAlt], False, False, 0);
    Up(Alt, [ssCtrl], True, 2);
    CheckEvent(0, KeyC, True);
    CheckEvent(1, Alt, False);
    Up(KeyC, [ssCtrl], True, 1);
    Up(Ctrl, [], True, 1);

    // True Ctrl/Alt shortcuts and navigation never wait for text.
    Down(Ctrl, [ssCtrl], False, True, 1);
    Down(KeyC, [ssCtrl], False, True, 1);
    Check(not K.TextCommit('c'), 'Ctrl+C also generated text');
    Check(not K.TextCommit(#3), 'Ctrl+C control byte transmitted');
    Up(KeyC, [ssCtrl], True, 1);
    Down(Alt, [ssCtrl, ssAlt], False, True, 1);
    Down(KeyDelete, [ssCtrl, ssAlt], False, True, 1);
    CheckEvent(0, KeyDelete, True);
    Up(KeyDelete, [ssCtrl, ssAlt], True, 1);
    Up(Ctrl, [ssAlt], True, 1);
    Down(KeyA, [ssAlt], False, True, 1);
    Check(not K.TextCommit('a'), 'Left Alt accelerator also generated text');
    Up(KeyA, [ssAlt], True, 1);
    Down(KeyF4, [ssAlt], False, True, 1);
    CheckEvent(0, KeyF4, True);
    Up(KeyF4, [ssAlt], True, 1);
    Up(Alt, [], True, 1);
    Down($5b, [ssMeta], False, True, 1);
    Down(KeyE, [ssMeta], False, True, 1);
    Check(not K.TextCommit('e'), 'Meta shortcut also generated text');
    Up(KeyE, [ssMeta], True, 1);
    Up($5b, [], True, 1);

    // Dead key, then composition. A dead key without a commit is not sent.
    Down($dd, [], False, False, 0);
    Up($dd, [], False, 0);
    Down(KeyE, [], False, False, 0);
    Commit(ECircumflex);
    Up(KeyE, [], False, 0);
    Down(0, [], False, False, 0);
    Commit(EAcute);
    Down($100, [], False, False, 0); // LCL-specific, not a wire key
    Commit(Emoji);
    Down($e5, [], False, False, 0); // IME processing key
    Commit(EAcute + Euro);
    Check(not K.TextCommit(#0), 'NUL accepted');
    Check(not K.TextCommit(#$c0#$80), 'Invalid UTF-8 accepted');
    Check(not K.TextCommit(#$c2#$80), 'C1 control accepted');

    // Before a mouse/button action the caller can flush an unresolved key.
    Down(Ctrl, [ssCtrl], False, True, 1);
    Down(Alt, [ssCtrl, ssAlt], False, True, 1);
    Down(KeyA, [ssCtrl, ssAlt], False, False, 0);
    K.FlushPending(E);
    Check(Length(E) = 1, 'Deferred key missing before pointer action');
    CheckEvent(0, KeyA, True);
    Check(not K.TextCommit('a'), 'Late text duplicated a flushed key');
    Down(KeyA, [], False, True, 1); // repeat remains physical
    Up(KeyA, [ssCtrl, ssAlt], True, 1);
    Down(KeyC, [ssCtrl, ssAlt], False, False, 0);
    K.Reset; // focus loss: pending key discarded, remote reset handled by caller
    K.FlushPending(E);
    Check((Length(E) = 0) and not K.HasHeld, 'Reset leaked pending input');
    Up(Ctrl, [], False, 0);
    Up(Alt, [], False, 0);
    Commit('a');
    WriteLn('PASS: viewer keyboard routing, AltGr, shortcuts, composition, reset');
  finally
    K.Free;
  end;
end.

# Input events, Unicode and AltGr

`lazdesk.input`

`TLdInputEvent` describes requested input, not a captured OS hook. X/Y are `Word` coordinates normalized 0..65535 to the whole selected desktop. `ValidInput(E)` validates the kind-specific fields:

| Kind | Code / Down / Wheel |
|---|---|
| `ikMove` | Code=0, Down=False, Wheel=0 |
| `ikButton` | Code=1..3, Down=True/False, Wheel=0 |
| `ikKey` | Logical VK 1..255, Down=True/False, Wheel=0 |
| `ikWheel` | Code=0, Down=False, nonzero signed Wheel -20..20 |
| `ikText` | Unicode scalar >=32 <= U+10FFFF excluding surrogates, Down=False, Wheel=0 |

`ILdInputInjector.Inject(E)` returns backend status; `ReleaseAll` releases held input; `ILdInputRecovery.RetryRelease` optional retry of failed release with guard retained. `ILdInputSource.Next(E)` is an extension contract, no built-in global keyboard hook. `DecodeInputText(UTF8,Events)` decodes 1..64 scalars, rejects empty/malformed/overlong/surrogate/control UTF-8 (including DEL/C1), returns no events on failure. `IsPrintableKey(Key)` classifies LCL/Win32 text keys; not physical scancodes. `TLdAltGrState.Apply(Key,Down,Action)` suppresses session-injected Ctrl while right AltGr held; `Reset` clears logical state, caller must release physical keys first.

```pascal
E := Default(TLdInputEvent);
E.Kind := ikMove;
E.X := 32768; E.Y := 32768;
S := Client.SendInput(E);
// For text prefer Client.SendText and TakeTextReceipt.
```

`TLdTextReceipt` contains request ID, requested/injected scalar counts and status. Confirmation is a prefix of native injection, not application acceptance. No automatic retry of failed suffix. Native modifier isolation and keyboard layout vary. Release on focus loss, disconnect and epoch. Never log passwords or capture global input.

## Grouped shortcuts

`BuildShortcut(Keys, Events)` returns True for 1–8 unique logical VK codes (1–255), producing key-downs in order and key-ups in reverse order. Invalid input returns False and clears Events. `ILdInputShortcutGate.ShortcutReady` checks logical owners before injection; it does not inspect unrelated local OS input. `TLdShortcutReceipt` contains a request ID, requested/applied **event** counts (twice key count), status. Use [session](session.md) to send a single request; it is contiguous within server processing, not an OS-atomic transaction.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.input.pas) · interface ends before line 117.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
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
  // Private implementation members omitted.
  public
    /// Normalize a key transition while tracking AltGr-related state.
    procedure Apply(Key: Word; Down: Boolean; Action: TLdKeyAction);
    /// Reset AltGr normalization state.
    procedure Reset;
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
```

<!-- END GENERATED API -->

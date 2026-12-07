# Shared physical input arbiter

`lazdesk.input.shared`

`CreateSharedInput(Native)` returns `ILdSharedInput` (requires nonnil injector). `NewPeer` returns logical `ILdInputInjector`; first holder causes physical key/button down, last holder up. Releases from a peer/destruction affect only that peer's held set. `RetryRelease` attempts recovery; native error may invalidate peer states and request global release before accepting new injections.

```pascal
Hub := CreateSharedInput(NativeInput);
PeerA := Hub.NewPeer;
PeerB := Hub.NewPeer;
E := Default(TLdInputEvent);
E.Kind := ikKey; E.Code := $11; E.Down := True;
Require(PeerA.Inject(E), 'A down');
Require(PeerB.Inject(E), 'B down');
PeerA.ReleaseAll; // B still holds Ctrl
PeerB.ReleaseAll;
```

Use a mock injector in tests. Server `EnableSharedControl` wraps the native input for each authenticated session. Owner-thread only, hub retained by peer interfaces. Release peers before hub/native teardown. One physical pointer and modifier state remain shared; simultaneous actions may interfere. No per-user independent desktop or permission check inside the arbiter; caller enforces policy and native guard.

`ILdInputShortcutGate` is exposed by each peer. It returns `lsAgain` if any logical peer holds a key/button or failed releases remain pending, otherwise `lsOk`. Do not send grouped shortcuts while another controller holds a modifier.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.input.shared.pas) · interface ends before line 27.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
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
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdInputHub.RetryRelease` | 92 | lsAgain, lsOk | — |

<!-- END GENERATED API -->

# Compositor — decoded reconstruction

`lazdesk.compositor`

`CreateCompositor` and `CreatePooledCompositor` return `ILdCompositor`. Pooled version maintains private canonical pixels and reusable immutable snapshots; normal version applies copy-on-write patches. `Reset(Frame)` installs a valid full reference; `Apply(BaseSequence,NewSequence,Patches)` requires matching current sequence, increasing new sequence, 1..4096 decoded patches, valid dimensions/format and matching patch sequence. Whole batch validated before mutation; returns status. `Snapshot(out Frame)` returns True only with valid surface.

```pascal
Comp := CreatePooledCompositor;
Require(Comp.Reset(DecodedFull), 'base');
Require(ApplyEncodedDelta(U, Decoder, Comp), 'delta');
if Comp.Snapshot(F) then SavePpm('result.ppm', F);
```

**Risk:** owner-thread only; snapshots are immutable. Serialized deltas have stricter 128-patch limit. Wrong base is `lsInvalid`, not a signal to apply opportunistically. Reinitialize after epoch change or decoder failure. Do not write into a published frame buffer.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.compositor.pas) · interface ends before line 29.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core;

type
  TLdPatch = record
    Area: TLdRect;
    Frame: TLdFrame;
  end;
  TLdPatches = array of TLdPatch;
  ILdCompositor = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A25}']
    function Reset(const Frame: TLdFrame): TLdStatus;
    function Apply(BaseSequence, NewSequence: QWord; const Patches: TLdPatches): TLdStatus;
    function Snapshot(out Frame: TLdFrame): Boolean;
  end;

function CreateCompositor: ILdCompositor;
// Private canonical surface with reusable immutable presentation snapshots.
function CreatePooledCompositor: ILdCompositor;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdCompositor.Reset` | 61 | lsInvalid, lsOk | — |
| `TLdCompositor.Apply` | 75 | lsInvalid, lsOk | — |

<!-- END GENERATED API -->

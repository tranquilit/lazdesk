# Clipboard (text only)

`lazdesk.clipboard`

`ILdClipboard.Pump` services native events on owner thread. `ReadText(out Text)` returns `lsOk` with UTF-8 (including empty), `lsAgain` for asynchronous pending, denied/unsupported/error as backend reports. `WriteText(Text)` accepts valid UTF-8; `ValidText` rejects invalid sequences, NUL or >65536 bytes. Optional `ILdClipboardCancel.CancelRead` cancels a pending native read on requester departure/deadline. `CreateMemoryClipboard` is in-process storage, no OS access.

```pascal
Clip := CreateMemoryClipboard;
Require(Clip.WriteText('example'), 'write');
Clip.Pump;
Require(Clip.ReadText(Value), 'read');
```

Native `CreateNativeClipboard` uses platform adapter; pump even if no video update. Remote operations are manual request/reply, one pending transaction per client; server serializes async reads across clients, retries within 2 s. Independent read/write permissions, not tied to dynamic control. No rich data or auto-sync; don't implement automatic echo without loop suppression. Clipboard may contain credentials; avoid logging and recording it.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.clipboard.pas) · interface ends before line 29.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core;

type
  ILdClipboard = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A19}']
    procedure Pump;
    function ReadText(out Text: RawByteString): TLdStatus;
    function WriteText(const Text: RawByteString): TLdStatus;
  end;

  // Optional: cancel a native asynchronous read when the requester leaves
  // or the transaction deadline expires. Called on the clipboard owner thread.
  ILdClipboardCancel = interface
    ['{D2872853-01CD-48B9-88E1-B8EFB3376CC2}']
    procedure CancelRead;
  end;

function ValidText(const S: RawByteString): Boolean;
function CreateMemoryClipboard: ILdClipboard;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `TLdClipboard.ReadText` | 99 | lsOk | — |
| `TLdClipboard.WriteText` | 105 | lsInvalid, lsOk | — |

<!-- END GENERATED API -->

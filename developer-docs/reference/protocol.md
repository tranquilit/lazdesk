# Protocol envelope v8

`lazdesk.protocol`

`CreateProtocol` returns `ILdProtocol`: `Pack(Kind,Data)` returns versioned message bytes (empty on oversize); `Unpack(Data,out Msg)` validates magic, version, kind and body size before exposing body. This is not a full body validation. Pack/UnpackInput, TextReceipt and DisplayLayout delegate to [serialization](serialization.md). `PackAck` encodes u64; `UnpackAck` validates exactly 8 bytes.

```pascal
P := CreateProtocol;
Require(T.Send(P.Pack(mkHeartbeat, '')), 'heartbeat');
if P.Unpack(Data, Message) then
  Kind := Message.Kind;
```

**Compatibility:** v8 only, not compatible with upstream LazDesk or Next v1–7. See [wire details](../technical/protocol.md). Session owns sequencing, auth, freshness and body validation; a valid envelope is not an authorized action.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.protocol.pas) · interface ends before line 49.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core,
  lazdesk.input,
  lazdesk.serialization;

type
  TLdMessageKind = (mkHello, mkAccepted, mkFrame, mkInput, mkResetInput, mkHeartbeat,
    mkClipboardRead, mkClipboardWrite, mkClipboardReply, mkFrameAck, mkClose, mkDelta, mkCursor,
    mkTextRequest, mkTextReceipt, mkFrameNack, mkVideoFragment, mkVideoProgress,
    mkDesktopEpoch, mkDisplayLayout, mkControlRequest, mkControlState,
    mkShortcutRequest, mkShortcutReceipt);
  TLdMessage = record
    Kind: TLdMessageKind;
    Data: RawByteString;
  end;

  ILdProtocol = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A1F}']
    function Pack(Kind: TLdMessageKind;
      const Data: RawByteString): RawByteString;
    function Unpack(const Data: RawByteString; out Msg: TLdMessage): Boolean;
  end;

function CreateProtocol: ILdProtocol;
function PackInput(const E: TLdInputEvent): RawByteString;
function UnpackInput(const S: RawByteString; out E: TLdInputEvent): Boolean;
function PackAck(Seq: QWord): RawByteString;
function UnpackAck(const S: RawByteString; out Seq: QWord): Boolean;
function PackTextReceipt(const Receipt: TLdTextReceipt): RawByteString;
function UnpackTextReceipt(const S: RawByteString; out Receipt: TLdTextReceipt): Boolean;

function PackShortcutKeys(const Keys: array of Word): RawByteString;
function UnpackShortcutKeys(const Data: RawByteString; out Keys: TLdShortcutKeys): Boolean;
function PackShortcutReceipt(const Receipt: TLdShortcutReceipt): RawByteString;
function UnpackShortcutReceipt(const Data: RawByteString; out Receipt: TLdShortcutReceipt): Boolean;

function PackDisplayLayout(const L: TLdDisplayLayout): RawByteString;
function UnpackDisplayLayout(const S: RawByteString;
  out L: TLdDisplayLayout): Boolean;
```

<!-- END GENERATED API -->

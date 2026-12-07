# Protocol envelope v9

`lazdesk.protocol`

`CreateProtocol` returns `ILdProtocol`: `Pack(Kind,Data)` returns versioned message bytes (empty on oversize); `Unpack(Data,out Msg)` validates magic, version, kind and body size before exposing body. This is not a full body validation. Pack/UnpackInput, TextReceipt and DisplayLayout delegate to [serialization](serialization.md). `PackAck` encodes u64; `UnpackAck` validates exactly 8 bytes.

```pascal
P := CreateProtocol;
Require(T.Send(P.Pack(mkHeartbeat, '')), 'heartbeat');
if P.Unpack(Data, Message) then
  Kind := Message.Kind;
```

**Compatibility:** v9 only, not compatible with upstream LazDesk or earlier protocol versions 1–8. See [wire details](../technical/protocol.md). Session owns sequencing, auth, freshness and body validation; a valid envelope is not an authorized action.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.protocol.pas) · interface ends before line 68.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core,
  lazdesk.input,
  lazdesk.serialization;

type
  /// Wire message identifiers for authentication, video, control and session metadata.
  TLdMessageKind = (mkHello, mkAccepted, mkFrame, mkInput, mkResetInput, mkHeartbeat,
    mkClipboardRead, mkClipboardWrite, mkClipboardReply, mkFrameAck, mkClose, mkDelta, mkCursor,
    mkTextRequest, mkTextReceipt, mkFrameNack, mkVideoFragment, mkVideoProgress,
    mkDesktopEpoch, mkDisplayLayout, mkControlRequest, mkControlState,
    mkShortcutRequest, mkShortcutReceipt);

  /// Decoded protocol envelope with its message kind and payload.
  TLdMessage = record
    Kind: TLdMessageKind;
    Data: RawByteString;
  end;

  /// Codec for LazDesk message envelopes, separate from transport and media codecs.
  ILdProtocol = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A1F}']
    /// Build a protocol envelope for a message kind and bounded payload.
    function Pack(Kind: TLdMessageKind;
      const Data: RawByteString): RawByteString;
    /// Validate an envelope and extract the message kind and payload.
    function Unpack(const Data: RawByteString; out Msg: TLdMessage): Boolean;
  end;

/// Create the default LazDesk wire-protocol implementation.
function CreateProtocol: ILdProtocol;
/// Serialize a validated input event.
function PackInput(const E: TLdInputEvent): RawByteString;
/// Parse and validate a serialized input event.
function UnpackInput(const S: RawByteString; out E: TLdInputEvent): Boolean;
/// Serialize a frame sequence acknowledgement.
function PackAck(Seq: QWord): RawByteString;
/// Decode a frame sequence acknowledgement.
function UnpackAck(const S: RawByteString; out Seq: QWord): Boolean;
/// Serialize a text injection result and its request identifier.
function PackTextReceipt(const Receipt: TLdTextReceipt): RawByteString;
/// Parse and validate a text injection receipt.
function UnpackTextReceipt(const S: RawByteString; out Receipt: TLdTextReceipt): Boolean;

/// Serialize a shortcut key sequence and request identifier.
function PackShortcutKeys(const Keys: array of Word): RawByteString;
/// Parse and validate the shortcut request and its key sequence.
function UnpackShortcutKeys(const Data: RawByteString; out Keys: TLdShortcutKeys): Boolean;
/// Serialize a shortcut result and request identifier.
function PackShortcutReceipt(const Receipt: TLdShortcutReceipt): RawByteString;
/// Parse and validate a shortcut receipt.
function UnpackShortcutReceipt(const Data: RawByteString; out Receipt: TLdShortcutReceipt): Boolean;

/// Serialize a validated display layout for protocol transmission.
function PackDisplayLayout(const L: TLdDisplayLayout): RawByteString;
/// Parse and validate a received display layout.
function UnpackDisplayLayout(const S: RawByteString;
  out L: TLdDisplayLayout): Boolean;
```

<!-- END GENERATED API -->

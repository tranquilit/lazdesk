# Portable little-endian serialization

`lazdesk.serialization`

`Put32/Put64` and `Get32/Get64` operate at **1-based** string positions. Caller must allocate and bounds-check first; these are low-level unchecked helpers. No transport or encryption dependency.

| Payload | Contract |
|---|---|
| Encoded | 35-byte header + encoded bytes; codec, format, key flag, width, height, stride, seq, time, length |
| Delta | 28-byte header + independently encoded rectangular patches; bounded count and byte size |
| Cursor | 29-byte header + premultiplied BGRA, reserved XOR pixel |
| Input | 14 bytes: kind, down, code, normalized x/y, wheel |
| TextReceipt | 11 bytes: request ID, requested, injected, status |
| DisplayLayout | Logical signed geometry, transmitted dimensions, bounded display records |

`Pack*` returns serialized bytes or empty for invalid values; `Unpack*` returns Boolean, validates bounds and fields. Do not use partially populated output after False. See [protocol](../technical/protocol.md) and [LDREC](../technical/ldrec.md).

```pascal
Bytes := PackEncoded(Encoded);
if (Bytes = '') or not UnpackEncoded(Bytes, Decoded) then
  raise ELazDesk.Create('Invalid encoded frame');
```

**Risk:** metadata validation does not validate compressed image content. Decoder and compositor must still check it. Serialized limits are not identical to network envelope limits.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.serialization.pas) · interface ends before line 53.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core,
  lazdesk.cursor,
  lazdesk.input;

const
  /// Upper bound for serialized encoded-frame payloads.
  LdMaxEncoded = LDMaxEncodedBytes;  // raw/RLE record bound, separate from network
/// Write a 32-bit little-endian value at a one-based buffer position; caller checks capacity.
procedure Put32(var S: RawByteString; P: Integer; V: Cardinal);
/// Write a 64-bit little-endian value at a one-based buffer position; caller checks capacity.
procedure Put64(var S: RawByteString; P: Integer; V: QWord);
/// Read a 32-bit little-endian value at a one-based buffer position; caller checks bounds.
function Get32(const S: RawByteString; P: Integer): Cardinal;
/// Read a 64-bit little-endian value at a one-based buffer position; caller checks bounds.
function Get64(const S: RawByteString; P: Integer): QWord;
/// Serialize frame metadata and encoded frame bytes.
function PackEncoded(const E: TLdEncoded): RawByteString;
/// Parse and validate an encoded frame representation.
function UnpackEncoded(const S: RawByteString; out E: TLdEncoded): Boolean;
/// Serialize a differential update including its base and encoded regions.
function PackDelta(const U: TLdEncodedUpdate): RawByteString;
/// Parse and validate the regions and metadata of a differential update.
function UnpackDelta(const S: RawByteString; out U: TLdEncodedUpdate): Boolean;
/// Serialize a validated cursor state and optional shape.
function PackCursor(const C: TLdCursor): RawByteString;
/// Parse and validate serialized cursor metadata and shape bytes.
function UnpackCursor(const S: RawByteString; out C: TLdCursor): Boolean;

/// Serialize a validated input event.
function PackInput(const E: TLdInputEvent): RawByteString;
/// Parse and validate a serialized input event.
function UnpackInput(const S: RawByteString; out E: TLdInputEvent): Boolean;
/// Serialize a text input receipt.
function PackTextReceipt(const Receipt: TLdTextReceipt): RawByteString;
/// Parse and validate a text input receipt.
function UnpackTextReceipt(const S: RawByteString; out Receipt: TLdTextReceipt): Boolean;

/// Serialize a validated display layout.
function PackDisplayLayout(const L: TLdDisplayLayout): RawByteString;
/// Parse and validate a serialized display layout.
function UnpackDisplayLayout(const S: RawByteString;
  out L: TLdDisplayLayout): Boolean;
```

<!-- END GENERATED API -->

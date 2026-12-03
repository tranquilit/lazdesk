# Wire protocol — version 7

Reliable ordered binary messages, independent of transport. All integers little-endian. WebSocket route `/ldnext`, subprotocol `lazdesk-next-7`. No negotiation with older Next or original LazDesk. Source: [protocol](../reference/protocol.md), [serialization](../reference/serialization.md), [fragmentation](../reference/video.fragments.md), [session](../reference/session.md).

| Offset (zero-based) | Size | Meaning |
|---:|---:|---|
| 0 | 2 | ASCII LD |
| 2 | 1 | Version 7 |
| 3 | 1 | Message kind |
| 4 | 4 | Body length |
| 8 | variable | Body, total message <= 8 MiB |

| ID | Name | Body / semantics |
|---:|---|---|
| 0 | Hello | Codec u8, requested permission bits u8 (bit7 starts view-only), credential |
| 1 | Accepted | Codec and granted permission bits |
| 2 | Frame | Serialized independent image |
| 3 | Input | Acknowledged sequence u64 + 14-byte input |
| 4 | ResetInput | Empty |
| 5 | Heartbeat | Empty |
| 6 | ClipboardRead | Empty |
| 7 | ClipboardWrite | UTF-8 <=64 KiB |
| 8 | ClipboardReply | Status u8 + optional text |
| 9 | FrameAck | Sequence u64, decoded snapshot accepted |
| 10 | Close | Terminal close |
| 11 | Delta | Base sequence, new sequence, time u64; count u32; patches |
| 12 | Cursor | 29-byte header + premultiplied BGRA shape |
| 13 | TextRequest | Video seq u64, request ID u64, UTF-8 1–64 scalars |
| 14 | TextReceipt | ID u64, requested/injected/status u8 |
| 15 | FrameNack | Sequence u64, require full reference |
| 16 | VideoFragment | Kind u8, seq u64, total u32, offset u32, <=512 KiB bytes |
| 17 | VideoProgress | Seq u64, next offset u32; fragment credit |
| 18 | DesktopEpoch | First valid sequence u64 |
| 19 | DisplayLayout | First valid seq u64 + serialized layout |
| 20 | ControlRequest | Boolean byte (0/1) |
| 21 | ControlState | Boolean byte (0/1), authoritative state |

Permissions bits 0..4: view, keyboard, mouse, clipboard read/write. Other bits reserved except Hello bit7. Input payload is kind u8, down u8, code u32, normalized X/Y u16, wheel i32. Text request IDs start at 1; receipt indicates actual accepted scalar prefix. Do not replay after failure. Session sequence/freshness checks are required.

## Media header

`PackEncoded` (35 bytes + data): codec u8, format u8, key flag u8, width/height/stride u32, sequence/time u64, data length u32. `PackDelta`: base/new sequence/time u64, count u32 (<=128), then X/Y/W/H/encoded length u32 + encoded record per patch. All patches validated before application; base must match. Full serialized data may exceed wire size: fragment with at most three credits and one logical update in flight. ACK refers to decoded frame, not completion of GPU/window painting. Epoch invalidates old base/inputs; drain old fragments without restoring input rights.

Cursor: flags u8, normalized X/Y, width/height, hotspot X/Y, revision u32; max 256² BGRA. XOR marker is reserved. Layout carries surface dimensions, signed desktop bounds and display IDs/names/geometries. See exact Pack/Unpack implementations in [serialization source](../assets/source/lazdesk.serialization.pas).

**Risk:** never treat syntactically valid messages as authorization. Enforce channel, credential, policy, control state, desktop identity and recent acknowledged frame. Timeout defaults: auth/alive/frame 10 s, input ACK freshness 3 s. Protect credentials with TLS or verified direct tunnel.

# LDREC storage format

Independent of protocol and LCL. Read LDREC001 and LDREC002; write v2 by default. All integers little-endian, no raw Pascal record layout. Source: [recording](../reference/recording.md) and [serialization](../reference/serialization.md).

| Header offset | Size | Field |
|---:|---:|---|
| 0 | 8 | ASCII LDREC001 / LDREC002 |
| 8 | 1 | 0 plaintext, 1 protected |
| 9 | 16 | File context, zero for plain, unique for protected |

Each block: u32 length excluding length field, then body. v2 unprotected body is kind u8, relative time u64 in ms, specific payload. Equal timestamps preserve file order; time must not decrease. Max block `LDMaxEncodedBytes + 256` including protection.

| Kind | Payload |
|---:|---|
| 0 End | Empty, timestamp = duration, must be final |
| 1 Frame | PackEncoded, independent image |
| 2 Delta | PackDelta, exact previous video sequence |
| 3 Cursor | PackCursor |
| 4 Input | PackInput |
| 5 TextReceipt | PackTextReceipt |
| 6 Layout | PackDisplayLayout |
| 7 Epoch | Nonzero u64; resets base/cursor/layout |
| 8 Marker | 1–4096 bytes of UTF-8 |

v1 body: byte 1 + PackEncoded, or byte 0 alone. New reader derives relative frame time from first image, clamping backwards timestamps; no event tracks. Old readers cannot open v2. A new full frame is required after epoch; delta codec/geometry must match base. No audio, clipboard track, participant ID or persistent index.

## Protection and validation

Protected body is sealed using ILdProtector; associated context = complete 25-byte header + block ordinal u64 starting at 0. Use a fresh AES-256 key and unique 16-byte context, retain key securely. Cleartext has no MAC. `Finish` writes end marker; incomplete files are rejected. Reader index validates structure, not codec decode integrity, with up to 1 million keyframes; timeline independently limits events to 1 million. No append/recovery API.

```sh
python tools/inspect_recording.py session.ldrec
```

This inspector validates cleartext structure without printing input contents; cannot decrypt. See [recording guide](../guides/recording.md) and [diagnostics](troubleshooting.md). Do not use recorded events for local input injection; the supplied viewer only displays them. Raw video/markers may contain secrets even when input tracks disabled.

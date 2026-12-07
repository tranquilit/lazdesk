# Bounded logical video fragmentation

`lazdesk.video.fragments`

One frame/delta per transfer, up to three outstanding fragment credits. Chunk size is the smaller of 512 KiB and available message payload. Full body max 128 MiB + 35 bytes; delta max 8 MiB − 8. The 17-byte fragment header contains kind, sequence, total, offset. A progress receipt is sequence + next offset (12 bytes).

| API | Contract |
|---|---|
| `BeginVideoTransfer` | Validate logical kind/sequence, body bound and transport size; initialize T; `lsOk`/`lsInvalid` |
| `NextVideoFragment` | Return body and next offset; `lsAgain` when complete or window exhausted; **caller commits Sent only after successful Send** |
| `AcceptVideoProgress` | True for exact next sent fragment boundary of this sequence; updates Acked |
| `VideoTransferComplete` | All bytes credited, not decoded |
| `VideoFragmentSequence` | Inspect bounded header and nonzero sequence before allocation |
| `ReceiveVideoFragment` | Append contiguous fragment, return progress; `lsAgain` partial, `lsOk` complete logical message, `lsInvalid` malformed |

```pascal
Require(BeginVideoTransfer(mkFrame, Seq, Body, T.MaxMessage, Transfer), 'begin');
if NextVideoFragment(Transfer, Chunk, NextOffset) = lsOk then
  if T.Send(Protocol.Pack(mkVideoFragment, Chunk)) = lsOk then
    Transfer.Sent := NextOffset;
```

**Risk:** application must validate session/epoch sequence before reassembly and validate decoded media afterward. Drop invalid assemblies. Fragment credit is not a FrameAck. Do not send three logical frames concurrently.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.video.fragments.pas) · interface ends before line 57.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core,
  lazdesk.protocol;

const
  /// Preferred maximum fragment payload size in bytes.
  LDVideoChunk = 512 * 1024;
  /// Maximum number of fragment-sized credits outstanding.
  LDVideoWindow = 3;
  /// Byte size of the video fragment metadata preceding its payload.
  LDVideoFragmentHeader = 17;
  /// Maximum logical video body size accepted by the fragment machinery.
  LDMaxVideoBody = LDMaxEncodedBytes + 35;

type
  /// One ordered logical video update per peer. Credits are acknowledged
  // bytes copied into the reassembly buffer, NOT successfully decoded frames.
  TLdVideoTransfer = record
    Kind: TLdMessageKind;
    Sequence: QWord;
    Data: RawByteString;
    ChunkSize, Sent, Acked: Integer;
  end;

  /// Receive-side state for one logical video body and its received byte count.
  TLdVideoAssembly = record
    Kind: TLdMessageKind;
    Sequence: QWord;
    Data: RawByteString;
    Received: Integer;
  end;

/// Validate a logical frame/delta body and initialize bounded fragment transfer state.
function BeginVideoTransfer(Kind: TLdMessageKind; Sequence: QWord;
  const Data: RawByteString; MaxMessage: Integer; out T: TLdVideoTransfer): TLdStatus;
/// A retry is identical. Advance Sent only after transport acceptance.
function NextVideoFragment(const T: TLdVideoTransfer;
  out Body: RawByteString; out NextOffset: Integer): TLdStatus;
/// Validate a fragment-progress acknowledgement and advance acknowledged bytes.
function AcceptVideoProgress(var T: TLdVideoTransfer; const Body: RawByteString): Boolean;
/// Report whether the logical transfer has completed its fragment acknowledgements.
function VideoTransferComplete(const T: TLdVideoTransfer): Boolean;
/// The caller validates the sequence against its session before allocating.
function VideoFragmentSequence(const Body: RawByteString; out Sequence: QWord): Boolean;
/// Validate and append an ordered fragment, returning progress and any completed message.
function ReceiveVideoFragment(var A: TLdVideoAssembly; const Body: RawByteString;
  out Complete: TLdMessage; out Progress: RawByteString): TLdStatus;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `BeginVideoTransfer` | 79 | lsInvalid, lsOk | — |
| `NextVideoFragment` | 98 | lsAgain, lsInvalid, lsOk | — |
| `ReceiveVideoFragment` | 154 | lsAgain, lsInvalid, lsOk | — |

<!-- END GENERATED API -->

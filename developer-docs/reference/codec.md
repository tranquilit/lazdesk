# Codec contracts, RAW and RLE

`lazdesk.codec`

| API | Purpose |
|---|---|
| `ILdEncoder.Encode(Frame,Encoded)` | `lsOk` independent encoded frame, else status; returns correct decoded geometry and codec |
| `ILdDecoder.Decode(Encoded,Frame)` | Decode same codec; validate before allocating; only use output on `lsOk` |
| `Codec` / `Reset` | Codec enum / clear state; RAW/RLE reset is no-op |
| `ILdEncoderQuality.Quality/SetQuality(Value)` | Optional quality read/change, owner-thread only |
| `ILdRegionEncoder.EncodeRegions(Frame,Regions,Patches)` | Optional bulk independently decodable patches, all-or-nothing publication, request order |
| `RegisterCodec(C,E,D)` | Startup registration of encoder/decoder factories; invalid or duplicate raises `ELazDesk` |
| `CodecAvailable(C)` | Factories registered, **not** runtime native library/device test |
| `CreateEncoder(C,Quality=80)` / `CreateDecoder(C)` | Factories; missing registration raises `ELazDesk`; quality semantics codec-dependent |
| `EncodeFrameRegions(Encoder,Frame,Regions,Patches)` | Validate <=128 regions and aggregate area; no H.264. Bulk encoder or crop/encode fallback. Empty list succeeds; invalid patch result rejected |

RAW aliases immutable pixel bytes, RLE encodes repeated **bytes** as count/value (1–255). Both are lossless and registered by Core; RLE may expand up to twice input size. Decode rejects wrong codec/keyframe/size/run expansion. Quality has no effect on RAW/RLE.

```pascal
Enc := CreateEncoder(lcRle);
Dec := CreateDecoder(lcRle);
Require(Enc.Encode(Frame, E), 'encode');
Require(Dec.Decode(E, Restored), 'decode');
```

**Risk:** no inter-frame stream contract, automatic negotiation or flush. Link optional codec units explicitly. Each encoder/decoder has one exclusive owner; do not invoke while its worker owns it. See [JPEG](codec.jpeg.md), [H264](codec.h264.md), [deltas](delta.md).

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.codec.pas) · interface ends before line 54.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  SysUtils,
  lazdesk.core;

type
  ILdEncoder = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A15}']
    function Encode(const Frame: TLdFrame;
      out Encoded: TLdEncoded): TLdStatus;
    function Codec: TLdCodec;
    procedure Reset;
  end;
  // Optional owner-thread quality adjustment; the encoded format is unchanged.
  ILdEncoderQuality = interface
    ['{F41F8994-C3DF-4A14-8565-FB15D1949F1B}']
    function Quality: Integer;
    function SetQuality(Value: Integer): TLdStatus;
  end;

  // Optional bulk encoding of independently decodable rectangles. Results
  // preserve the requested order and are published only on complete success.
  ILdRegionEncoder = interface
    ['{FA541F5E-76A7-4B91-85AD-5D8D1B4EF63C}']
    function EncodeRegions(const Frame: TLdFrame; const Regions: TLdRects;
      out Patches: TLdEncodedPatches): TLdStatus;
  end;

  ILdDecoder = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A16}']
    function Decode(const Encoded: TLdEncoded;
      out Frame: TLdFrame): TLdStatus;
    function Codec: TLdCodec;
    procedure Reset;
  end;
  TLdEncoderFactory = function(Quality: Integer): ILdEncoder;
  TLdDecoderFactory = function: ILdDecoder;

procedure RegisterCodec(C: TLdCodec; E: TLdEncoderFactory; D: TLdDecoderFactory);
function CreateEncoder(C: TLdCodec; Quality: Integer = 80): ILdEncoder;
function CreateDecoder(C: TLdCodec): ILdDecoder;
function CodecAvailable(C: TLdCodec): Boolean;
function EncodeFrameRegions(const Encoder: ILdEncoder; const Frame: TLdFrame;
  const Regions: TLdRects; out Patches: TLdEncodedPatches): TLdStatus;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `EncodeFrameRegions` | 75 | lsInvalid, lsOk | — |
| `TLdBasicCodec.Encode` | 151 | lsInvalid, lsOk | — |
| `TLdBasicCodec.Decode` | 187 | lsInvalid, lsOk | — |
| `RegisterCodec` | 254 | — | ELazDesk: Invalid or duplicate codec |
| `CreateEncoder` | 267 | — | ELazDesk: Encoder not registered |
| `CreateDecoder` | 274 | — | ELazDesk: Decoder not registered |

<!-- END GENERATED API -->

# H.264 — optional native bridge

`lazdesk.codec.h264`

`CreateH264Encoder(Name,Device,FPS,Kbps): ILdEncoder` uses the vendored bridge; FPS 1–60, Kbps 128–100000, invalid values or unavailable bridge raise `ELazDesk`. Name and Device are bridge selectors, e.g. `auto`, empty device. Link unit to register `lcH264`; `CreateDecoder(lcH264)` uses native decoder. Generic factory uses built-in defaults (see implementation), not a quality-controlled H.264 profile.

```pascal
Enc := CreateH264Encoder('auto', '', 15, 4000);
Dec := CreateDecoder(lcH264);
S := Enc.Encode(Frame, E);
if S = lsOk then S := Dec.Decode(E, F);
```

Encode requires even dimensions (`lsUnsupported` for odd), valid frame, lazily creates/resets bridge for geometry, produces RGB24 metadata and independent SPS/PPS/IDR frames. Bridge failure returns `lsFailed` or raises from native allocation. `Reset` releases encoder state; decoder reset recreates native decoder.

**Limit:** no temporal GOP, no delta regions, no MP4 muxing or guarantee of hardware availability. Reference apps use synchronous full-frame mode. Bridge and FFmpeg/native dependencies are platform/architecture-specific. `CodecAvailable` is registration, not hardware detection.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.codec.h264.pas) · interface ends before line 16.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.codec;

/// The provided native bridge produces SPS/PPS/IDR on every encoded frame.
// A future inter-frame codec needs a streaming/flush and keyframe contract.
function CreateH264Encoder(const Name, Device: string; FPS, Kbps: Integer): ILdEncoder;
```

<!-- END GENERATED API -->

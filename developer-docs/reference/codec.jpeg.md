# JPEG — Pascal and TurboJPEG

`lazdesk.codec.jpeg`

`CreateJpegEncoder(Quality=80,Threads=3,Backend=jbAuto)` returns `ILdEncoder`. Quality 1–100, Threads 1–8 (1 sequential), invalid range raises `ELazDesk`. `jbAuto` prefers TurboJPEG and falls back to FCL on `ETurboJpeg`; `jbTurboJpeg` requires native library (propagates `ETurboJpeg`); `jbPascal` forces FCL. All produce standard JPEG bytes and decoded `pfBGR24` metadata. Internal region workers are persistent and bounded.

`ParseJpegBackend(Name)` accepts case-insensitive auto/turbojpeg/pascal, else raises `ELazDesk`. `CreateJpegDecoder(ForcePascal=False)` returns decoder using TurboJPEG when available, FCL otherwise; True forces FCL. `Decode` rejects mismatched JPEG dimensions, unsupported format, non-keyframe, malformed bytes (`lsInvalid`).

```pascal
Enc := CreateJpegEncoder(80, 1, jbPascal);
Dec := CreateJpegDecoder(True);
if Supports(Enc, ILdJpegEncoderInfo, Info) then
  WriteLn(Info.ImplementationName); // pascal or turbojpeg
Require(Enc.Encode(Frame, E), 'jpeg');
Require(Dec.Decode(E, F), 'decode');
```

Optional interfaces: `ILdEncoderQuality` accepts 1–100 (`lsInvalid` otherwise); `ILdRegionEncoder` encodes rectangles in parallel and preserves order; `ILdJpegEncoderInfo.ImplementationName` identifies actual backend. Changing quality invalidates encoded caches. `Reset` does not change quality. Encode may return `lsInvalid` or `lsFailed`.

**Compatibility:** FCL image units required even without TurboJPEG; no native JPEG library required for Pascal path. JPEG is lossy; do not compare exact pixels. Region parallelism does not make the encoder itself concurrently callable. Test with `codec_roundtrip.lpi` or `tools/build.py jpeg-fallback`.

## Practical parameter choices

`Quality=80` is the default compression quality, not a bitrate or percent of pixels. Lower values tend to reduce encoded size and image detail. `Threads=1` is useful when isolating correctness; higher values parallelize independently encoded regions, and the worker pool persists for the encoder lifetime. It is not the native capture worker or the remote session loop. `jbPascal` avoids TurboJPEG dependencies but still needs FCL image units; `jbAuto` may choose another backend on each deployment. `CreateJpegDecoder(ForcePascal=True)` explicitly uses the portable decoder for diagnostic comparisons.

When a server owns the encoder, do not call `SetQuality` from another thread or while its async worker is busy. Use `Server.Configure(StreamOptions)` and retry `lsAgain` after Step. This resets video references so old-quality cached patches are not reused. Client codec remains `lcJpeg`; quality change does not require reconnect. See [session](session.md).

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.codec.jpeg.pas) · interface ends before line 35.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.codec;

type
  /// JPEG implementation preference: automatic, native TurboJPEG or Pascal fallback.
  TLdJpegBackend = (jbAuto, jbTurboJpeg, jbPascal);

  /// Optional encoder interface identifying the JPEG implementation actually selected.
  ILdJpegEncoderInfo = interface
    ['{47A02F20-382C-42F8-BB56-B826DA42F982}']
    /// Return the effective JPEG implementation name.
    function ImplementationName: string;
  end;

/// One encoder with a bounded persistent region pool (1 = sequential).
// Auto prefers TurboJPEG, falling back to the compiled-in FCL writer.
function CreateJpegEncoder(Quality: Integer = 80; Threads: Integer = 3;
  Backend: TLdJpegBackend = jbAuto): ILdEncoder;
/// Parse a textual JPEG backend preference.
function ParseJpegBackend(const Name: string): TLdJpegBackend;

/// Link this unit to register JPEG. Decoding can use FCL without TurboJPEG.
// ForcePascal is useful for portable tests and hosts without the native library.
function CreateJpegDecoder(ForcePascal: Boolean = False): ILdDecoder;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `ParseJpegBackend` | 628 | — | ELazDesk: JPEG backend must be auto, turbojpeg or pascal |

<!-- END GENERATED API -->

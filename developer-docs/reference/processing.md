# Image processing and damage detection

`lazdesk.processing`

| API | Parameters / result |
|---|---|
| `ConvertFrame(F,Fmt,Dest)` | Valid frame to requested RGB/BGR/BGRX/BGRA format; `lsOk` / `lsInvalid` |
| `CropFrame(F,R,Dest)` | In-bounds nonempty pixel rectangle; packed cropped image preserving sequence/time |
| `CreateResize(W,H)` | `ILdProcessor`, nearest-neighbor resize; invalid dimension raises `ELazDesk` |
| `ILdProcessor.Process(Source,Dest)` | `lsOk` processed frame; invalid source `lsInvalid`; equal geometry can alias source |
| `CreateDamageDetector(TileSize=128)` | `ILdDamageDetector`; tile range 16–1024, else `ELazDesk` |
| `Compare(Current,Previous,Regions)` | `lsOk` changed tile list (empty when unchanged); invalid current `lsInvalid`; invalid/incompatible previous -> whole frame |
| `ApplyPatch(var Base,R,Patch)` | In-place logical replacement after validation, same format and exact size; sequence/time from patch; `lsInvalid` leaves base unchanged |

```pascal
R.X := 10; R.Y := 10; R.W := 100; R.H := 80;
Require(CropFrame(Frame, R, Cropped), 'crop');
P := CreateResize(50, 40);
Require(P.Process(Cropped, Small), 'resize');
Require(ConvertFrame(Small, pfBGRX32, Converted), 'convert');
```

**Risk:** no high-quality interpolation, GPU path or arbitrary stride support. Damage detection compares bytes (including fourth channel), not perceptual content. When scaling a source used for control, keep layout, cursor and input mapping consistent. Separate processing per branch with `TLdProcessSink`.

**v0.4.1:** the ordinary damage detector merges horizontally adjacent changed tiles within a row, without expanding the union; comparison uses both strides independently. Cached tiles remain separate.

## Fused transforms and immutable data

`TransformFrame` combines a validated crop, nearest-neighbour resize and RGB/BGR/32-bit conversion into one destination allocation. A full-size unchanged-format request may retain the original buffer instead of copying. Inputs and returned buffers must be treated as immutable. The existing `CropFrame`, `CreateResize` and conversion APIs remain available. No GPU surface mapping is implemented by this routine.

## Direct writes into a private destination

`TransformFrameInto(F, R, Dest, Area)` copies/scales/converts source rectangle `R` into destination rectangle `Area`, preserving destination geometry, metadata and pixels outside `Area`. Both frames must be valid; both rectangles must fit. The operation retains a source reference before making destination storage unique, allowing overlapping input/output without reading partially overwritten source pixels. The caller must not publish the destination until all writes succeed. This is used by multi-display CPU composition; it is not a GPU operation or a zero-copy transform.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.processing.pas) · interface ends before line 49.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  SysUtils,
  lazdesk.core;

type
  /// Portable frame transformation interface.
  ILdProcessor = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A13}']
    /// Transform the input frame into the output frame without mutating shared source pixels.
    function Process(const Source: TLdFrame;
      out Dest: TLdFrame): TLdStatus;
  end;

  /// Service comparing two frames and identifying changed regions.
  ILdDamageDetector = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A14}']
    /// Compare frames and return changed regions or a status indicating a full frame is needed.
    function Compare(const Current, Previous: TLdFrame;
      out Regions: TLdRects): TLdStatus;
  end;

/// Convert a frame to the requested packed pixel format.
function ConvertFrame(const F: TLdFrame; Fmt: TLdPixelFormat; out Dest: TLdFrame): TLdStatus;
/// Copy a bounded rectangle into a separate frame.
function CropFrame(const F: TLdFrame; const R: TLdRect; out Dest: TLdFrame): TLdStatus;
/// Crop, nearest-neighbour resize and optional format conversion, one output allocation.
function TransformFrame(const F: TLdFrame; const R: TLdRect; W, H: Integer;
  Fmt: TLdPixelFormat; out Dest: TLdFrame): TLdStatus;
/// Write a transformed source rectangle into an existing destination rectangle.
// Nearest-neighbour mapping matches TransformFrame. Preserves other pixels and
// destination metadata; performs copy-on-write if the destination is shared.
function TransformFrameInto(const F: TLdFrame; const R: TLdRect;
  var Dest: TLdFrame; const Area: TLdRect): TLdStatus;
/// Create a processor which resizes frames to the configured target dimensions.
function CreateResize(W, H: Integer): ILdProcessor;
/// Create a software frame-damage detector with the requested tile size.
function CreateDamageDetector(TileSize: Integer = 128): ILdDamageDetector;
/// Transactional application of a patch. Base is unchanged on validation failure.
function ApplyPatch(var Base: TLdFrame; const R: TLdRect; const Patch: TLdFrame): TLdStatus;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `ConvertFrame` | 68 | lsInvalid, lsOk | — |
| `CropFrame` | 130 | lsInvalid, lsOk | — |
| `TransformFrameInto` | 145 | lsInvalid, lsOk | — |
| `TransformFrame` | 226 | lsInvalid, lsOk | — |
| `ApplyPatch` | 252 | lsInvalid, lsOk | — |
| `TLdResize.Process` | 279 | lsInvalid, lsOk | — |
| `TLdDamage.Compare` | 314 | lsInvalid, lsOk | — |

<!-- END GENERATED API -->

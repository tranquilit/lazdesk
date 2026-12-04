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

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.processing.pas) · interface ends before line 33.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  SysUtils,
  lazdesk.core;

type
  ILdProcessor = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A13}']
    function Process(const Source: TLdFrame;
      out Dest: TLdFrame): TLdStatus;
  end;

  ILdDamageDetector = interface
    ['{6B4C41F2-7FC8-4A96-AFD8-197F42A61A14}']
    function Compare(const Current, Previous: TLdFrame;
      out Regions: TLdRects): TLdStatus;
  end;

function ConvertFrame(const F: TLdFrame; Fmt: TLdPixelFormat; out Dest: TLdFrame): TLdStatus;
function CropFrame(const F: TLdFrame; const R: TLdRect; out Dest: TLdFrame): TLdStatus;
function CreateResize(W, H: Integer): ILdProcessor;
function CreateDamageDetector(TileSize: Integer = 128): ILdDamageDetector;
// Transactional application of a patch. Base is unchanged on validation failure.
function ApplyPatch(var Base: TLdFrame; const R: TLdRect; const Patch: TLdFrame): TLdStatus;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `ConvertFrame` | 52 | lsInvalid, lsOk | — |
| `CropFrame` | 114 | lsInvalid, lsOk | — |
| `ApplyPatch` | 129 | lsInvalid, lsOk | — |
| `TLdResize.Process` | 156 | lsInvalid, lsOk | — |
| `TLdDamage.Compare` | 191 | lsInvalid, lsOk | — |

<!-- END GENERATED API -->

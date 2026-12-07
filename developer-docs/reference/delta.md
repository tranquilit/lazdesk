# Differential updates

`lazdesk.delta`

`EncodeDelta(Current,Previous,Detector,Encoder,MaxBytes,Update)` compares compatible frames, encodes changed rectangles and returns a typed delta (no network dependency). Previous sequence must be nonzero, current greater; MaxBytes >=64 includes serialized header/patch overhead. `lsAgain` no damage; `lsFull` H.264, >128 patches, >half surface area, or byte budget exceeded: send full frame instead. `lsInvalid` bad input; other statuses propagate.

`ApplyEncodedDelta(Update,Decoder,Compositor)` checks exact base sequence, patch metadata/area, codec and bound, decodes all patches then applies; status propagates. First initialize compositor with a decoded full frame. Do not use source JPEG pixels as the receiver's decoded base.

```pascal
S := EncodeDelta(Current, Previous, Detector, Encoder, LDMaxPayload-8, U);
case S of
  lsOk: Require(ApplyEncodedDelta(U, Decoder, Compositor), 'apply');
  lsAgain: ; // unchanged
  lsFull: ;  // encode and deliver a full frame instead
else
  Require(S, 'delta');
end;
```

**Risk:** if base is missing/rejected, reset with an independent complete frame. Codec or quality changes require fresh references. Not a generic patch of arbitrary data; the receiver validates before publishing.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.delta.pas) · interface ends before line 26.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  SysUtils,
  lazdesk.core,
  lazdesk.processing,
  lazdesk.codec,
  lazdesk.compositor;

/// A delta is a typed media update, independent of the session or network.
// Each patch is independently decodable. Temporal codecs are excluded.
// lsAgain: no damage. lsFull: prefer a full frame (too much damage/data).
function EncodeDelta(const Current, Previous: TLdFrame; const Detector: ILdDamageDetector;
  const Encoder: ILdEncoder; MaxBytes: Integer; out Update: TLdEncodedUpdate): TLdStatus;

/// Decode and apply an update to a matching base, returning a full frame.
function ApplyEncodedDelta(const Update: TLdEncodedUpdate; const Decoder: ILdDecoder;
  const Compositor: ILdCompositor): TLdStatus;
```

## Implementation evidence

Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.

| Implementation | Line | Direct status literals | Explicit raises |
|---|---:|---|---|
| `EncodeDelta` | 28 | lsAgain, lsFull, lsInvalid, lsOk | — |
| `ApplyEncodedDelta` | 78 | lsInvalid | — |

<!-- END GENERATED API -->

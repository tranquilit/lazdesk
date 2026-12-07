# PPM image output

`lazdesk.renderer.ppm`

`SavePpm(FileName,Frame)` writes portable P6 binary image (RGB24), converting the frame when needed. Returns no value; invalid data raises via `Require`, filesystem/stream errors may propagate. Existing file is overwritten. No native codec, GUI or transport required.

```pascal
SavePpm('capture.ppm', Frame);
```

**Risk:** no compression or timestamps in PPM; it is one still image, not a video container. Use a new writable path. Treat captured pixels as potentially sensitive.

<!-- BEGIN GENERATED API -->
## Exact interface declarations

[Read the complete Pascal source](../assets/source/lazdesk.renderer.ppm.pas) · interface ends before line 14.

Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).

```pascal
uses
  lazdesk.core;

/// PPM P6 is a portable uncompressed image, no codec/LCL/transport.
procedure SavePpm(const FileName: string; const Frame: TLdFrame);
```

<!-- END GENERATED API -->

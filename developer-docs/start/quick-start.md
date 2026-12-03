# Quick start

## 1. Capture one image (minimum)

**Package:** `LazDeskCore`. No network, mORMot2, LCL or native DLL/SO needed.

Open `examples/quick_start.lpi` and run it without arguments. The full source is in `examples/quick_start.lpr` ([download source](../assets/examples/quick_start.lpr)).

```pascal
uses lazdesk.core, lazdesk.capture, lazdesk.renderer.ppm;
var C: ILdCapture; F: TLdFrame;
begin
  C := CreateSyntheticCapture(320, 200);
  try
    Require(C.Next(F), 'capture');
    SavePpm('quick-start.ppm', F);
  finally
    C.Close;
  end;
end.
```

Expected: `quick-start.ppm` (320 × 200). `Next` returns a status; `Require` raises `ELazDesk` for any non-`lsOk`. The synthetic backend is deterministic in size but the pixels change per capture.

## 2. Capture the actual desktop

Open `examples/capture_ppm.lpi` (Core + Native). Run parameters: `auto 0 capture.ppm`.

```pascal
// Add lazdesk.platform.native and SysUtils to uses.
O := DefaultCaptureOptions;
O.Backend := 'auto';
O.Monitor := 0;
C := CreateCapture(O);
try
  // Retry lsAgain with a bounded deadline (see capture_ppm.lpr).
  S := C.Next(F);
  if S = lsOk then SavePpm('capture.ppm', F);
finally
  C.Close;
end;
```

A native source may return `lsAgain`; do not treat it as corruption. Use a short sleep and a timeout. Monitor 0 means the virtual desktop for Windows/X11, primary display on macOS, portal-selected source on Wayland. See [native setup](../technical/platforms.md).

## 3. Preview (no network)

Open `examples/local_preview.lpi` (Core + Native + LCL). Default synthetic; use `auto 0` for native. Add a `TLdView` to the form, then on the LCL owner thread:

```pascal
View := TLdView.Create(Self);
View.Parent := Self;
View.Align := alClient;
Pipeline := TLdPipeline.Create(Capture);
Pipeline.AddSink(CreateLclRenderer(View));
// Call Pipeline.Step from a TTimer; lsAgain is normal.
```

Stop timers, free the pipeline and release the sink before destroying the view. Close capture on its owner thread. See [pipeline](../reference/pipeline.md) and [renderer](../reference/renderer.lcl.md).

## 4. Share a desktop

Fastest safe functional session: open `examples/memory_session.lpi`; no sockets, OS input or native codecs. For a configurable JPEG session, use `examples/tutorial_session.lpi`. See [complete tutorial](../guides/full-session.md).

For the real reference viewer, compile the three applications and start the server on an isolated local test machine:

```sh
cd applications/server
./LazDeskNextServer --backend=synthetic --codec=raw --no-tls
```

Type `SHARE`. Open `applications/client/LazDeskNextClient.lpi`, select host `127.0.0.1`, port `8443`, `RAW`, and `Sans TLS`; paste the generated token. Keep control and clipboard disabled. Press Enter in the server terminal to stop. Use verified TLS or OpenDirect for confidential sharing.

## 5. Record and replay

Open `examples/record_play.lpi` and run without arguments (Core only). It writes 30 RLE images to `demo.ldrec`, reads them and exports the first frame. Open the file in `examples/recording_viewer.lpi` (Codecs + LCL). For real desktop recording, use `examples/session_capture.lpi`. See [recording tutorial](../guides/recording.md).

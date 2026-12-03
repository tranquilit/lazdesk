# Roadmap — v0.3.9

Priorities below describe source state and exit criteria, not release dates. Stabilize P0 before adding features. The reference applications remain examples of library composition.

| Priority | Work | Exit criteria |
|---|---|---|
| P0.1 | Compilation and regression | Build packages, 17 examples, 3 apps; execute native/GUI tests on Windows and X11, then Wayland/macOS |
| P0.2 | Shared/dynamic control | Verify shared key/button references, AltGr, native errors and disconnects on real desktops |
| P0.3 | Safe desktop recovery | Recover same authorized context after temporary unavailability, never after identity revocation; fresh ACK before input; UAC safety |
| P0.4 | Transport reliability | Measure delays, queue pressure, disconnect causes and memory; slow/fast peers, credit correctness |
| P1.1 | Remote session recording | Observer for video/cursor and explicitly authorized input requests/results; participant attribution; no global monitoring |
| P1.2 | Clipboard | Optional automatic synchronization, anti-echo, transaction limits and native busy testing |
| P1.3 | Native capture worker | Correct lifetime and guard checks for capture/cursor/input context; isolate acquisition safely |
| P1.4 | Multi-display and usability | Local monitor placement, atomic shortcuts, native cursor, safe hotplug, platform-specific coverage |
| P1.5 | Video instrumentation | Measure end-to-end costs, region grouping, multiple logical updates only after reference rules are proven |
| P2.1 | Adaptive profiles and codecs | Shared per-profile FPS/quality/size and codec negotiation, mapped input, portable lossless codec candidate |
| P2.2 | Distribution | Reproducible optional/static dependencies, OS/architecture builds and license review |
| P2.3 | Standard video and playback | AVI/MJPEG, optional MP4 export, encrypted GUI playback, persistent/asynchronous index |

Existing code has portable pipelines, JPEG Pascal, independent fragments, pooled compositor, differential video, LDREC002, real local capture, multi-track viewer and shared control. Native validation remains outstanding. Do not imply support for capabilities not implemented.

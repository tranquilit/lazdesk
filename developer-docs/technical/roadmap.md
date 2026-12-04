# Roadmap — v0.4.1

Priorities below describe source state and exit criteria, not release dates. Stabilize P0 before adding features. The reference applications remain examples of library composition.

| Priority | Work | Exit criteria |
|---|---|---|
| P0.1 | Compilation and regression | Build packages, 18 examples, 3 apps; execute native/GUI tests on Windows and X11, then Wayland/macOS |
| P0.2 | Shared/dynamic control | Verify shared key/button references, AltGr, native errors and disconnects on real desktops |
| P0.3 | Safe desktop recovery | Recover same authorized context after temporary unavailability, never after identity revocation; fresh ACK before input; UAC safety |
| P0.4 | Transport reliability | Measure delays, queue pressure, disconnect causes and memory; slow/fast peers, credit correctness |
| P1.1 | Remote session recording | **Partial, pending execution:** bounded async observers, hot attach/detach, opt-in tracks and connection markers; structured participant IDs remain |
| P1.2 | Clipboard | **Implemented, pending execution:** optional polling, anti-echo, baseline and local conflict priority; real backend busy tests remaining |
| P1.3 | Native capture worker | **Partial, pending execution:** opt-in Windows/X11 context worker and timing; guard/input RPCs still wait; nonblocking scheduling and OS validation remain |
| P1.4 | Multi-display and usability | **Partial:** local monitor placement and grouped v8 shortcut requests implemented; native cursor, safe hotplug and platform coverage remain |
| P1.5 | Video instrumentation | **Partial:** worker timings, recorder queue pressure, existing timing counters and horizontal damage grouping; end-to-end latency/CPU/RSS, cached region regrouping and multiple logical updates remain |
| P2.1 | Adaptive profiles and codecs | Shared per-profile FPS/quality/size and codec negotiation, mapped input, portable lossless codec candidate |
| P2.2 | Distribution | Reproducible optional/static dependencies, OS/architecture builds and license review |
| P2.3 | Standard video and playback | AVI/MJPEG, optional MP4 export, encrypted GUI playback, persistent/asynchronous index |

Existing code has portable pipelines, JPEG Pascal, independent fragments, pooled compositor, differential video, LDREC002, real local capture, multi-track viewer and shared control. Native validation remains outstanding. Do not imply support for capabilities not implemented.

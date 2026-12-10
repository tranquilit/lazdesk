# Development validation and release blockers

The refactor is a **source delivery**, not a stable release. It is intentionally
breaking. This environment has no Free Pascal compiler or lazbuild. The supplied programs,
packages, new Pascal tests and CI workflow are not compiled or executed here.

## Checks executed

- Source/package/project structural checker with the provided mORMot2 revision:
  43 LazDesk units, 113 Pascal source/program files, 464 checked references,
  six packages, ten paired examples, 54 unique interface GUIDs. This is not a
  syntax/type check.
- Twelve Python tests: ten JSONL reader cases and two structural checks against
  runtime configuration through product-specific environment variables.
- The existing Linux guard C test: 23 assertions, using mocked logind metadata.
  This is the legacy implementation retained for Wayland, not the new Pascal guard.
- Both full and missing-symbol logind mock libraries compile with `cc -Werror`.
  All 17 dynamically resolved symbols are present in the installed system
  libsystemd; symbol inspection does not exercise the Pascal ABI or logind.
- `session-x11` adds Pascal regression cases for display parsing, PID/UID
  resolution, hints, ambiguity, locks, replacement, failures and cleanup.
  The 0.8.4 regression cases cover two active X11 sessions with only one
  declared Display, both empty-string and ENODATA responses, real metadata
  errors, bounded ENXIO retries, missing matching Class/Type, no PID fallback,
  native property errors, preserved session identity and positive errno
  propagation. The 0.8.5 tests add persistent stale UID-list entries, multiple
  confirmed absent sessions, continued rejection of still-registered entries,
  timeout/access-denied/unnamed errno/malformed replies, duplicate displays,
  locked targets, and loss of a pinned or PID-bound session. The mock also
  checks the C sd_bus_error layout and the release of allocated error strings.
  Pascal test execution is blocked by the missing compiler.
- Licence comparison and ZIP CRC verification.

## Not executed / unresolved

1. Compile and execute `tools/build.py session-x11`, then test real X11 desktop
   capture and revocation without a LazDesk session bridge. Compile the complete portable engine and GUI applications, run the new
   consent/input/clipboard/revocation/privacy regression, CLI parser, display-layout projection, input-reset and JPEG tests.
   Run the `multimonitor.lpi` GUI example, verify window creation/destruction,
   focus changes, missing IDs and root destruction.
   Run the new real loopback cleartext test (`network-smoke`), including default
   rejection, explicit opt-in, wrong-token denial and local audit warnings. Fix all
   failures before publishing. The new CI workflow is included but not run here.
2. Qualify Windows XP SP3 x86 and Windows 7 SP1 (including TLS, imports and
   DLL toolchains), modern Windows GDI/DXGI, X11, Wayland and macOS. No complete
   native platform validation is claimed. macOS defaults fail closed because
   the reused guard cannot establish unlock; a real verified host policy or
   improved native guard is necessary. Wayland selection is portal-dependent.
3. Native guard queries, synchronous encodes/sends, modal UI and shutdown may
   block. Revocation latch is processed on the owner Step; no guarantee of
   immediate cross-thread abort or cancellation of a native operation. Real
   congestion, resource budget and latency benchmarks are outstanding.
4. Audit writes are local and bounded, not signed or fsynced per event. A write
   failure stops subsequent peer actions but cannot undo an already injected
   action. The default Windows directory must have private ACLs. The host
   supplies verified identity and enforces unique private invitation tokens.
5. The reference applications are deliberately small demonstrations. The relay
   is not a public multi-tenant identity provider. No unattended access mode.
   Independent video-file capture/playback and H264 primitives are optional;
   live video recording, advanced playback UI, GPU and temporal H264 are not
   part of this source delivery. Clipboard and shortcut APIs are implemented;
   GUI grants/controls are not exhaustive. Horizontal scroll requires backend
   support; the changed Wayland bridge has not been built here.
6. No new compatibility layer or old generated HTML site. The new English
   Markdown documentation and a MkDocs configuration replace historical docs.
   No old API/protocol compatibility is promised. No measured performance gain.

## Sharing lifecycle change (unreleased)

The structural checker passes against the provided mORMot2 source snapshot
(43 LazDesk units, 114 Pascal source/program files, 470 unit references).
The new `tests/test_sharing_status.lpr` is registered in `tools/build.py test`.
It covers initial and terminal states, invalid transitions, paused local
preview, observation from another thread during Start and Stop, reentrant
Stop rejection, startup/close/capture failures, stop before Start, and
revocation while paused. The existing consent integration test also checks
Revoked after Step. Pascal compilation and execution remain blocked by missing
`fpc` and `lazbuild`; these tests have not run here.

## Viewer keyboard routing (unreleased)

`tests/test_keyboard_state.lpr` is registered in `tools/build.py test`.
It covers text and physical routing, AltGr and native right-Alt variants,
ambiguous Ctrl+Alt fallback, modifier ordering, repeats, dead-key and IME
commits, Unicode validation, focus/reset and shortcut handling. The structural
checker and existing 12 Python tests pass. Pascal tests are not executed here:
`fpc` and `lazbuild` are unavailable. Test actual French AZERTY keyboard events
and different remote layouts on each supported LCL widgetset/backend, including
right Alt reported as generic Alt, held/released modifiers, and shortcut
accelerators. The Ctrl+Alt fallback assumes the normal LCL commit ordering;
ambiguous physical chords can be delayed until the next input boundary.
No native clipboard or native input implementation changes are included.

## Acceptance gate

Run `tools/build.py session-x11` on Linux, `test`, `examples-smoke`, `network`, `network-smoke`, `apps`, `examples-ide`;
run actual lock/revoke, consent, slow-client, change-screen, encrypted connection,
clipboard, audit-failure and recovery tests on each qualified platform. Review
native dependencies and global TLS initialization before integrating into a host
process. Complete platform support and production release remain gated on these
results.

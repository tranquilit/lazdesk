# 0.7.0-dev source style and declaration documentation

Baseline: `lazdesk-0.7.0-dev.zip`. Reference conventions: the supplied mORMot2
snapshot, revision `883701d6ac32a7d4394298538bcc5638abc50e49`.

This is a non-functional maintenance pass, not a new protocol or release.

- 154 Pascal units, programs and include files reviewed; 132 changed.
- 1,332 recognized public/protected/interface declarations, top-level types and
  constants now have `///` declaration comments (1,149 newly documented, 173
  existing comment blocks converted, 10 already documented before the pass).
- Additional internal protocol/recording limits and index types documented.
- Exact non-whitespace executable token sequence including compiler directives
  and string literals compared against the baseline for all 154 Pascal files;
  ordinary documentation comments excluded from this comparison. The formatter
  itself checks ordinary comments as well when changing layout.
- Native C/C++/Objective-C source/header bytes, Lazarus project/package XML and
  root MIT license unchanged. The native convention remains in `.clang-format`.
- Public declarations, not routine bodies, are the main documentation location.
  Existing rationale for security, ownership and concurrent/native behavior is
  preserved. Trivial private routines and local variables are not mechanically
  annotated.
- Added `tools/format_pascal.py`, `tools/check_api_docs.py`, five Python regression
  cases and CI checks. The layout and documentation tools are intentionally
  conservative, not full Pascal parsers; coverage counts are an inventory, not
  proof that every construct is documented or valid.
- Regenerated 58 API source snapshots and the offline HTML site (82 pages).

See the [coding style](../developer-docs/technical/coding-style.md) and
`validation-source-style.txt` for checks and limitations. FPC, Lazarus and
clang-format were unavailable in the preparation environment. No Pascal build,
ABI/runtime test or full native formatting pass is claimed. No audit finding
from the security/performance review was addressed by this style-only change.

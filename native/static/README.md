# Native build archives

Run `python3 tools/build_turbojpeg.py --help` from the repository root.
This adapts the original LazDesk standalone builder to prepare **only
TurboJPEG**, independently of the other native bridges. The target directory
contains native archives, generated FPC linkage include, smoke tests and
manifest. See [static TurboJPEG](../../docs/TURBOJPEG.md).

Nothing generated here belongs on the target machine. Never reuse archives
from a different OS, CPU or incompatible compiler/CRT. No precompiled
third-party libraries are included in the source delivery. A DLL import
archive is not a static implementation.

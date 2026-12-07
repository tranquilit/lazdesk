# Provenance and licensing

LazDesk is the continuation and replacement of the original LazDesk project, not a separately branded fork. The starting archive for this development revision is `lazdesk-0.4.1-windows-console-guard.zip`.

The original Pascal platform adapters now live in `src/platform/shared`, `src/platform/host` and `src/platform/viewer`. Native C/C++/Objective-C bridges are first-party sources in `native/`. The retained `kvm_*` identifiers and ABI entry points are intentional compatibility identifiers; there is no vendor directory. The original README is preserved for historical attribution in `docs/history/ORIGINAL-README.md` and does not describe the current API.

The original MIT license, copyright (c) 2026 Simon Fonteneau, is reproduced unchanged as `LICENSE` at the repository root. The project is distributed under that MIT license as requested by the maintainer; original notices are preserved. No new copyright holder is asserted. External dependencies (mORMot2, libjpeg-turbo, FFmpeg and operating-system libraries) are not relicensed and retain their own licenses. The archive contains no bundled third-party binaries. This is a development delivery, not a claim of official publication or verification of all dependency licensing.

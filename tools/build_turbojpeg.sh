#!/bin/sh
# TurboJPEG-only profile; the current directory is irrelevant.
set -eu
exec python3 "$(dirname "$0")/build_turbojpeg.py" "$@"

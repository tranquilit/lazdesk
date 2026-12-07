#!/bin/sh
set -eu
NATIVE_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
PROJECT_ROOT=$(CDPATH= cd -- "$NATIVE_ROOT/../.." && pwd)
OUTPUT_DIR=${1:-"$PROJECT_ROOT/applications/server"}
mkdir -p "$OUTPUT_DIR"
${CC:-cc} -std=c11 -O2 -Wall -Wextra -Werror -Wno-misleading-indentation \
  -fPIC -fvisibility=hidden -shared "$NATIVE_ROOT/native/session/kvm_session_linux.c" \
  -ldl -o "$OUTPUT_DIR/liblazdesk_session.so"
printf 'Built %s/liblazdesk_session.so\n' "$OUTPUT_DIR"

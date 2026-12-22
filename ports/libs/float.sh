#!/bin/bash
# Take libfloat.a from the WebAssembly build of the float package.
set -euo pipefail
tgz=$(ls "$SITE_DIR"/bin/emscripten/contrib/*/float_*.tgz)
tar xzf "$tgz" -O float/libs/libfloat.a > "$WEBR_ROOT/wasm/lib/libfloat.a"

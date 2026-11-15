#!/bin/bash
# The C fixture: shapes.wit's api over wit-bindgen-cli 0.63.0's C bindings (gen/), emscripten 6.0.12 STANDALONE_WASM
# (no imports; libc's malloc / free; a table, an element segment, the reactor's _initialize).
set -euo pipefail
cd "$(dirname "$0")"
wit-bindgen c ../shapes.wit --world shapes --out-dir gen
source /opt/foreign/emsdk/emsdk_env.sh > /dev/null 2>&1 || true
emcc -O2 --no-entry -sSTANDALONE_WASM -sFILESYSTEM=0 -o shapes-c.wasm shapes_impl.c gen/shapes.c gen/shapes_component_type.o
echo "built shapes-c.wasm ($(wc -c < shapes-c.wasm) bytes)"

#!/usr/bin/env bash
# cohost on the VS kernel: build the boot program (the host adapter and the policy compiled in), cut stock core.clj
# into a root, and boot it through cohost.boot/boot! at the REPL the program carries. Needs wasmtime on PATH and the
# vendored roots (python3 scripts/vendor.py). Work files in .work/cohost-boot. ~9 min build, ~5 min whole-core boot.
#   src/hosts/cohost-boot/run.sh [build|boot|all]      (default all)
set -uo pipefail
VS="$(cd "$(dirname "$0")/../../.." && pwd)"; W="$VS/.work/cohost-boot"; mkdir -p "$W"
what="${1:-all}"
if [ "$what" = build ] || [ "$what" = all ]; then
  ( cd "$VS/cohost-boot" && VS_CLJ_ROOTS="$VS/vendor" VS_HOST_ROOTS="$VS/vendor/cohost" VS_COMPILE_WINDOW_BYTES=120000 VS_JAVA_QUOTED=0 \
      bash "$VS/scripts/vs-wasm-leg" --cli compile --repl --debug vs_cohost_boot.vs -o "$W/vs_cohost_boot.wasm" ) > "$W/build.log" 2>&1 \
    || { echo "cohost-boot: build failed"; grep -a '^X ' "$W/build.log" | head -3; exit 1; }
  echo "cohost-boot: built $(stat -c %s "$W/vs_cohost_boot.wasm") B"
fi
if [ "$what" = boot ] || [ "$what" = all ]; then
  python3 "$VS/src/hosts/cohost-boot/mkslice.py" "$VS/vendor/cohost-resources/clojure-1.12.0/clojure/core.clj" "$W/slices" 9999 > "$W/slice.log" 2>&1 \
    || python3 "$VS/src/hosts/cohost-boot/mkslice.py" "${COHOST_CORE_CLJ:?set COHOST_CORE_CLJ to stock clojure/core.clj}" "$W/slices" 9999 > "$W/slice.log"
  wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir "$VS::/valuescript" \
    --env VS_REPL_ATTACH=1 --env VS_REPL_PATH=/valuescript/vendor "$W/vs_cohost_boot.wasm" < "$VS/src/hosts/cohost-boot/boot-all.repl" > "$W/boot.log" 2>&1
  grep -a 'VS-COHOST\|BOOT:\|CHECK:\|REPL:' "$W/boot.log" | cut -c1-300
fi

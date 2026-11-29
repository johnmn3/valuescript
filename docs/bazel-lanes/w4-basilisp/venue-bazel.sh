#!/bin/sh
# W4-B venue receipt: compile the miniature Python dep under host Bazel on the
# wasm CPython sister runtime, plus a two-dir two-order determinism check under
# the same python.wasm + wasmtime. Self-contained; staged from the lane branch.
#
# Usage (from the valuescript checkout root):
#   docs/bazel-lanes/w4-basilisp/venue-bazel.sh
#
# Optional: LPY_PREFIX already points at a built CPython WASI tree. If unset,
# this script runs specs/sister/lpy/rebuild.sh into $VENUE_OUT (default
# /tmp/w4b-lpy) and uses that tree.
set -eu

echo "LOAD-START $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"
START=$(date +%s)
ROOT=$(pwd)
E=docs/bazel-lanes/w4-basilisp/evidence/venue
mkdir -p "$E"

if [ -z "${LPY_PREFIX:-}" ]; then
  OUT=${VENUE_OUT:-/tmp/w4b-lpy}
  echo "LPY_PREFIX unset; running specs/sister/lpy/rebuild.sh $OUT"
  bash specs/sister/lpy/rebuild.sh "$OUT"
  export LPY_PREFIX="$OUT/src/Python-3.13.18"
  # site/ (basilisp) lives at $OUT/site per rebuild.sh
  if [ -d "$OUT/site" ] && [ ! -d "$LPY_PREFIX/site" ]; then
    # the compile wrapper looks for $PREFIX/site or a slim prefix with site/ at the root.
    # rebuild.sh's layout is $OUT/src/Python-3.13.18 + $OUT/site. Point a slim-style
    # wrapper by also exporting LPY_SITE.
    export LPY_SITE="$OUT/site"
  fi
else
  echo "Using existing LPY_PREFIX=$LPY_PREFIX"
fi

# The bazel example and the box harness want a prefix that has both
# Lib/ (the CPython source tree) and cross-build/wasm32-wasip1/python.wasm.
# rebuild.sh produces that under $OUT/src/Python-3.13.18. A slim prefix
# (Lib/ + cross-build/... + site/) also works if LPY_PREFIX points at it.
WASM=${LPY_WASM:-$LPY_PREFIX/cross-build/wasm32-wasip1/python.wasm}
if [ ! -f "$WASM" ]; then
  # maybe the user pointed LPY_PREFIX at the rebuild.sh root, not the src tree
  ALT="$LPY_PREFIX/src/Python-3.13.18/cross-build/wasm32-wasip1/python.wasm"
  if [ -f "$ALT" ]; then
    export LPY_PREFIX="$LPY_PREFIX/src/Python-3.13.18"
    WASM=$LPY_PREFIX/cross-build/wasm32-wasip1/python.wasm
  fi
fi
ls -l "$WASM"
export LPY_WASM_DIGEST=$(sha256sum "$WASM" | awk '{print $1}')
export LPY_WASM="$WASM"
echo "LPY_WASM_DIGEST=$LPY_WASM_DIGEST"
echo "$LPY_WASM_DIGEST  $WASM" | tee "$E/python.wasm.sha256"
# smoke
wasmtime run --wasm max-wasm-stack=8388608 --wasi preview2 \
  --argv0 cross-build/wasm32-wasip1/python.wasm \
  --dir "$LPY_PREFIX::/" \
  --env PYTHONDONTWRITEBYTECODE=1 \
  "$WASM" -c 'import sys; print(sys.version)' | tee "$E/python.smoke.txt"

# Box-style determinism (does not need Bazel): two dirs, swapped source order.
bash bazel/rules_vs/tools/check_lpy_determinism.sh \
  --prefix "$LPY_PREFIX" \
  --wasm "$WASM" \
  --compile "$ROOT/bazel/rules_vs/tools/lpy_compile.py" \
  --work "$E/det-work" \
  --src-root "$ROOT" \
  --out-proof "$E/determinism-proof.edn" \
  --digest "$LPY_WASM_DIGEST" \
  ${LPY_SITE:+--site "$LPY_SITE"} \
  -- \
  test-fixtures/build/mini/py/mini_paths.py \
  test-fixtures/build/mini/py/mini_util.py \
  2>&1 | tee "$E/determinism.log"

# Host Bazel: basilisp_library on the miniature.
# no-sandbox so the action can preopen LPY_PREFIX. Second build should be all hits.
cd "$ROOT/bazel/rules_vs/examples/lpy-mini"
F="--action_env=HOME --action_env=PATH --action_env=LPY_PREFIX --action_env=LPY_WASM --action_env=LPY_WASM_DIGEST --action_env=SOURCE_DATE_EPOCH=0 --action_env=PYTHONHASHSEED=0"
bazel build $F --strategy=BasilispLibrary=standalone \
  --output_groups=+lpy_keys,+lpy_units \
  //:mini_paths 2>&1 | tee "$ROOT/$E/build1.log"
bazel build $F --strategy=BasilispLibrary=standalone \
  --output_groups=+lpy_keys,+lpy_units \
  //:mini_paths 2>&1 | tee "$ROOT/$E/build2.log"
# collect outputs
mkdir -p "$ROOT/$E/bin"
cp -rL bazel-bin/mini_paths.lpyjar "$ROOT/$E/bin/" 2>/dev/null || true
cp -L bazel-bin/mini_paths.lpy.unit "$ROOT/$E/bin/" 2>/dev/null || true
cp -L bazel-bin/mini_paths.lpy.key.edn "$ROOT/$E/bin/" 2>/dev/null || true
cd "$ROOT"

END=$(date +%s)
echo "WALL-SEC $((END-START))"
echo "LOAD-END $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"
echo "python.wasm sha256 $LPY_WASM_DIGEST"
echo "box unit digest (rehearsal 739110bc python.wasm) d4283cbc66a7ef3c462bbb29d39c6ca9275939a1225c77caed4e85b04a2d0c18"
echo "If this venue's python.wasm sha256 equals 739110bcce69adef1cfb2f8776ca98284848ba58b3a208d21140daaa87dcfa00, the unit digest should match. Otherwise report the new pair (wasm digest, unit digest) and the two-build equality."

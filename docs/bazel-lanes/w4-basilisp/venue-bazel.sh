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

# Determinism: compile the two sources twice (swapped order, two dirs) with
# the sister payload, then the .vs gate compares the digest tables.
ACTION="$ROOT/bazel/rules_vs/tools/lpy_action.sh"
COMPILE="$ROOT/bazel/rules_vs/tools/lpy_compile.py"
compile_one() {
  name="$1"; shift
  dir="$E/det-work/$name"
  rm -rf "$dir"; mkdir -p "$dir/src" "$dir/out"
  src_args=""; path_args=""
  for rel in "$@"; do
    mkdir -p "$dir/src/$(dirname "$rel")"
    cp "$ROOT/$rel" "$dir/src/$rel"
    src_args="$src_args --src /work/$rel"
    path_args="$path_args --src-path $rel"
  done
  export LPY_DIRS="$dir/src::/work $dir/out::/out"
  # shellcheck disable=SC2086
  "$ACTION" --wasm "$WASM" --prefix "$LPY_PREFIX" --compile "$COMPILE" --digest "$LPY_WASM_DIGEST" ${LPY_SITE:+--site "$LPY_SITE"} -- \
    --out /out --label //determinism:lpy --ns mini_paths --unit ns \
    --digests-out /out/digests.txt $src_args $path_args
  cp "$dir/out/digests.txt" "$dir/digests.txt"
}
compile_one A test-fixtures/build/mini/py/mini_paths.py test-fixtures/build/mini/py/mini_util.py
compile_one B test-fixtures/build/mini/py/mini_util.py test-fixtures/build/mini/py/mini_paths.py
VS_ENGINE=wasmtime bin/vs run toolchain/check-lpy-determinism.vs --tables "$E/det-work/A/digests.txt" "$E/det-work/B/digests.txt" \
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
echo "canonical sister_runtime digest (venue J, W3-D-2): 9a78637ec7cc6b83d362c071b68c9b6dc3ffcded0886a4d591909c2f9b7752e7"
echo "box rehearsal digest: 739110bcce69adef1cfb2f8776ca98284848ba58b3a208d21140daaa87dcfa00 (not canonical)"
echo "box unit digest of the two .py files under the rehearsal runtime: d4283cbc66a7ef3c462bbb29d39c6ca9275939a1225c77caed4e85b04a2d0c18"
echo "If this venue python.wasm sha equals 739110bc…, the unit digest should match; 9a78637e… is the same 3.13.18 series so the pyc digest may still match. If it does not, report the new pair and still require two-build equality."

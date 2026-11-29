#!/bin/sh
# Build the miniature Python dep twice, in different directories and source
# orders, under wasm CPython + wasmtime. Exit 0 only if unit digests match.
set -eu

usage() {
  echo "usage: check_lpy_determinism.sh --prefix PREFIX --wasm WASM --compile lpy_compile.py --work WORK --src-root SRC_ROOT --out-proof PROOF -- src1 src2 ..." >&2
  exit 2
}

PREFIX=""
WASM=""
COMPILE=""
WORK=""
SRC_ROOT=""
PROOF=""
DIGEST=""
SITE=""

while [ $# -gt 0 ]; do
  case "$1" in
    --prefix) PREFIX="$2"; shift 2 ;;
    --wasm) WASM="$2"; shift 2 ;;
    --compile) COMPILE="$2"; shift 2 ;;
    --work) WORK="$2"; shift 2 ;;
    --src-root) SRC_ROOT="$2"; shift 2 ;;
    --out-proof) PROOF="$2"; shift 2 ;;
    --digest) DIGEST="$2"; shift 2 ;;
    --site) SITE="$2"; shift 2 ;;
    --) shift; break ;;
    *) usage ;;
  esac
done

[ -n "$PREFIX" ] && [ -n "$WASM" ] && [ -n "$COMPILE" ] && [ -n "$WORK" ] && [ -n "$SRC_ROOT" ] && [ $# -ge 1 ] || usage

ACTION=$(cd "$(dirname "$0")" && pwd)/lpy_action.sh
chmod +x "$ACTION" "$COMPILE" 2>/dev/null || true

SRCS="$*"
# two orders
set -- $SRCS
REV=""
for s in $SRCS; do
  REV="$s $REV"
done

run_one() {
  name="$1"
  order="$2"
  dir="$WORK/$name"
  rm -rf "$dir"
  mkdir -p "$dir/src" "$dir/out"
  # copy sources into dir/src under their logical names (basename if already flat)
  src_args=""
  path_args=""
  for rel in $order; do
    mkdir -p "$dir/src/$(dirname "$rel")"
    cp "$SRC_ROOT/$rel" "$dir/src/$rel"
    src_args="$src_args --src /work/$rel"
    path_args="$path_args --src-path $rel"
  done
  export LPY_DIRS="$dir/src::/work $dir/out::/out"
  EXTRA=""
  [ -n "$DIGEST" ] && EXTRA="$EXTRA --digest $DIGEST"
  [ -n "$SITE" ] && EXTRA="$EXTRA --site $SITE"
  # shellcheck disable=SC2086
  "$ACTION" --wasm "$WASM" --prefix "$PREFIX" --compile "$COMPILE" $EXTRA -- \
    --out /out --label //determinism:lpy --ns mini_paths --unit ns \
    --unit-digest /out/unit.digest --action-key /out/action.key.edn \
    --out-artifact-manifest /out/artifact.edn --out-caps-manifest /out/caps.edn \
    --digests-out /out/digests.txt \
    $src_args $path_args
  cp "$dir/out/unit.digest" "$dir/unit.digest"
  cp "$dir/out/digests.txt" "$dir/digests.txt"
}

run_one A "$SRCS"
run_one B "$REV"

UA=$(tr -d ' \t\n' < "$WORK/A/unit.digest")
UB=$(tr -d ' \t\n' < "$WORK/B/unit.digest")
echo "A $UA"
echo "B $UB"

when=$(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')
got=$(sha256sum "$WASM" | awk '{print $1}')

if [ -n "$PROOF" ]; then
  mkdir -p "$(dirname "$PROOF")"
  {
    echo "{"
    echo " :when \"$when\""
    echo " :runtime {:path \"python.wasm\" :sha256 \"$got\" :version \"3.13.18\" :platform \"wasm32-wasip1\"}"
    echo " :engine \"wasmtime\""
    echo " :work-a \"$WORK/A\""
    echo " :work-b \"$WORK/B\""
    echo " :order-a ["
    for s in $SRCS; do echo "  \"$s\""; done
    echo " ]"
    echo " :order-b ["
    for s in $REV; do echo "  \"$s\""; done
    echo " ]"
    echo " :unit-digest-a \"$UA\""
    echo " :unit-digest-b \"$UB\""
    echo " :equal $( [ "$UA" = "$UB" ] && echo true || echo false )"
    echo " :digests-a ["
    while IFS= read -r line; do
      [ -n "$line" ] && printf '  \"%s\"\n' "$line"
    done < "$WORK/A/digests.txt"
    echo " ]"
    echo " :digests-b ["
    while IFS= read -r line; do
      [ -n "$line" ] && printf '  \"%s\"\n' "$line"
    done < "$WORK/B/digests.txt"
    echo " ]"
    echo "}"
  } > "$PROOF"
fi

if [ "$UA" != "$UB" ]; then
  echo "DETERMINISM FAIL: unit digests differ" >&2
  exit 1
fi
echo "DETERMINISM OK $UA"

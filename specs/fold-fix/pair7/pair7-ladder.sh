#!/usr/bin/env bash
# pair7-ladder.sh — fermi's vladder.sh (specs/fold-fix/scripts), vendored into the pair-7
# package with portability deltas ONLY: bench dir from $PAIR7_BENCH (the driver sets it),
# sha256 via sha256sum-or-shasum, wall clock via python3 (macOS bash 3.2 has no
# EPOCHREALTIME), load via /proc/loadavg-or-sysctl. Same rows, same answer-hash rule.
#   pair7-ladder.sh build <tag> <vs-tree> <prog.vs>            compile + thread-transform with <vs-tree>'s pair
#   pair7-ladder.sh run   <tag> <vs-tree> <data> <workers> [args...]
#   pair7-ladder.sh ref   <data> <workers>                     cfast on the same file ($PAIR7_BENCH/cfast)
# VL_HOST picks the mesh host of a `run` row (specs/fold-fix/hostcost/README.md): `c` is term/hosts/c/vs-mesh, built
# once by term/hosts/c/build, and is the default when it has been built; `python` is term/hosts/wasmtime/vs-mesh
# started with -S, the default otherwise. The row says which. The clock is bash's own $EPOCHREALTIME where bash has one (5+): the python3 read it replaces put an
# interpreter's start, 8-12 ms, inside every row, cfast's included; bash 3.2 (macOS) still reads it through python3.
# The row says which (clock=bash / clock=python), so rows timed either way are never compared unmarked.
set -u -o pipefail
D=${PAIR7_BENCH:?PAIR7_BENCH must name the bench dir}; BIN=$D/bin; RUNS=$D/runs; mkdir -p "$BIN" "$RUNS"
ts(){ TZ=America/New_York date '+%I:%M:%S %p ET'; }
if [ -n "${EPOCHREALTIME:-}" ]; then CLOCK=bash; now(){ echo "$EPOCHREALTIME"; }
else CLOCK=python; now(){ python3 -c 'import time; print(time.time())'; }; fi
sha256(){ sha256sum 2>/dev/null || shasum -a 256; }
ans_hash(){ grep -aE '^\{|^stations=' "$1" | sha256 | cut -d' ' -f1 | cut -c1-16; }
load1(){ if [ -f /proc/loadavg ]; then cut -d' ' -f1 /proc/loadavg; else sysctl -n vm.loadavg | awk '{print $2}'; fi }
cmd=$1; shift
case $cmd in
build)
  tag=$1; B=$2; src=$3
  pair=$(sha256 < "$B/src/vs/kernel/wasm/valuescript.wasm" | cut -d' ' -f1 | cut -c1-12)
  cp "$src" "$BIN/$tag.vs"
  a=$(now)
  ( cd "$B" && VS_COMPILE_CACHE=0 timeout ${VL_COMPILE_CAP:-600} ./bin/vs compile "$BIN/$tag.vs" -o "$BIN/$tag.wasm" ) > "$RUNS/build-$tag.log" 2>&1
  rc=$?; echo "$(ts) BUILD $tag pair=$pair compile rc=$rc wall=$(awk -v a="$a" -v b="$(now)" 'BEGIN{printf "%.1f", b-a}')s wasm=$(wc -c < "$BIN/$tag.wasm" 2>/dev/null)"
  [ $rc = 0 ] || { tail -5 "$RUNS/build-$tag.log" | cut -c1-300; exit 1; }
  python3 -I "$B/wasm-threads/transform.py" "$BIN/$tag.wasm" "$BIN/$tag.names" "$BIN/$tag.threads.wasm" > "$RUNS/transform-$tag.log" 2>&1
  rc=$?; echo "$(ts) TRANSFORM $tag rc=$rc threads=$(wc -c < "$BIN/$tag.threads.wasm" 2>/dev/null)"
  [ $rc = 0 ] || { tail -5 "$RUNS/transform-$tag.log" | cut -c1-300; exit 1; }
  ;;
run)
  tag=$1; B=$2; data=$3; w=$4; shift 4
  name=$(basename "$data" .txt); row="$tag-$name-${w}w${VL_REP:+-r$VL_REP}"
  hk=${VL_HOST:-}; [ -n "$hk" ] || { if [ -x "$B/term/hosts/c/vs-mesh" ]; then hk=c; else hk=python; fi; }
  case $hk in
    python) host=(python3 -S "$B/term/hosts/wasmtime/vs-mesh") ;;
    c) host=("$B/term/hosts/c/vs-mesh"); [ -x "${host[0]}" ] || { echo "$(ts) ROW $row FAILED: no C host at ${host[0]} (run $B/term/hosts/c/build)"; exit 3; } ;;
    *) echo "VL_HOST is python or c, not '$hk'"; exit 2 ;;
  esac
  a=$(now)
  ( cd "$BIN" && env -i PATH="$PATH" HOME="$HOME" ${VL_ENV:-} timeout ${VL_RUN_CAP:-120} "${host[@]}" "$BIN/$tag.threads.wasm" --workers "$w" -- "$data" "$@" ) > "$RUNS/$row.out" 2> "$RUNS/$row.err"
  rc=$?; wall=$(awk -v a="$a" -v b="$(now)" 'BEGIN{printf "%.3f", b-a}')
  rows=$(wc -l < "$data")
  h=$(ans_hash "$RUNS/$row.out"); trip=$(grep -ac 'RUN-TRIP' "$RUNS/$row.err" "$RUNS/$row.out" 2>/dev/null | awk -F: '{t+=$NF} END{print t+0}')
  if [ $rc != 0 ] || [ "$h" = e3b0c44298fc1c14 ] || [ "$trip" != 0 ]; then
    echo "$(ts) ROW $row FAILED rc=$rc hash=$h run-trips=$trip (no timing reported) wall=${wall}s"; tail -3 "$RUNS/$row.err" | cut -c1-300; exit 3
  fi
  echo "$(ts) ROW $row wall=${wall}s ns/row=$(awk -v w="$wall" -v r="$rows" 'BEGIN{printf "%.0f", w*1e9/r}') rc=$rc hash=$(ans_hash "$RUNS/$row.out") load1=$(load1) host=$hk clock=$CLOCK | $(grep -am1 '^MAIN' "$RUNS/$row.out" | cut -c1-160)"
  [ $rc = 0 ] || tail -3 "$RUNS/$row.err" | cut -c1-300
  ;;
ref)
  data=$1; w=$2; name=$(basename "$data" .txt); row="cfast-$name-${w}w"
  a=$(now); timeout 120 "$D/cfast" "$data" --workers "$w" > "$RUNS/$row.out" 2> "$RUNS/$row.err"; rc=$?
  wall=$(awk -v a="$a" -v b="$(now)" 'BEGIN{printf "%.3f", b-a}'); rows=$(wc -l < "$data")
  echo "$(ts) ROW $row wall=${wall}s ns/row=$(awk -v w="$wall" -v r="$rows" 'BEGIN{printf "%.0f", w*1e9/r}') rc=$rc hash=$(ans_hash "$RUNS/$row.out") clock=$CLOCK | $(cat "$RUNS/$row.err" | head -1)"
  ;;
esac

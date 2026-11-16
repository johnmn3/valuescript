#!/usr/bin/env bash
# vladder.sh build <tag> <vs-tree> <prog.vs>          compile + thread-transform a program with <vs-tree>'s pair
# vladder.sh run   <tag> <vs-tree> <data> <workers> [args...]   one mesh run; prints wall, rc, answer hash, MAIN line
# vladder.sh ref   <data> <workers>                    cfast on the same file
# Artifacts and logs: /home/user/build/bench/{bin,runs}. The recipe is specs/ladder.sh's (W1), one row at a time.
set -u -o pipefail
D=/home/user/build/bench; BIN=$D/bin; RUNS=$D/runs; mkdir -p "$BIN" "$RUNS"
ts(){ TZ=America/New_York date '+%I:%M:%S %p ET'; }
ans_hash(){ grep -aE '^\{|^stations=' "$1" | sha256sum | cut -c1-16; }
cmd=$1; shift
case $cmd in
build)
  tag=$1; B=$2; src=$3
  pair=$(sha256sum < "$B/src/vs/kernel/wasm/valuescript.wasm" | cut -c1-12)
  cp "$src" "$BIN/$tag.vs"
  a=$EPOCHREALTIME
  ( cd "$B" && VS_COMPILE_CACHE=0 timeout ${VL_COMPILE_CAP:-600} ./bin/vs compile "$BIN/$tag.vs" -o "$BIN/$tag.wasm" ) > "$RUNS/build-$tag.log" 2>&1
  rc=$?; echo "$(ts) BUILD $tag pair=$pair compile rc=$rc wall=$(awk -v a="$a" -v b="$EPOCHREALTIME" 'BEGIN{printf "%.1f", b-a}')s wasm=$(wc -c < "$BIN/$tag.wasm" 2>/dev/null)"
  [ $rc = 0 ] || { tail -5 "$RUNS/build-$tag.log" | cut -c1-300; exit 1; }
  python3 -I "$B/wasm-threads/transform.py" "$BIN/$tag.wasm" "$BIN/$tag.names" "$BIN/$tag.threads.wasm" > "$RUNS/transform-$tag.log" 2>&1
  rc=$?; echo "$(ts) TRANSFORM $tag rc=$rc threads=$(wc -c < "$BIN/$tag.threads.wasm" 2>/dev/null)"
  [ $rc = 0 ] || { tail -5 "$RUNS/transform-$tag.log" | cut -c1-300; exit 1; }
  ;;
run)
  tag=$1; B=$2; data=$3; w=$4; shift 4
  name=$(basename "$data" .txt); row="$tag-$name-${w}w${VL_REP:+-r$VL_REP}"
  a=$EPOCHREALTIME
  ( cd "$BIN" && env -i PATH="$PATH" HOME="$HOME" ${VL_ENV:-} timeout ${VL_RUN_CAP:-120} python3 "$B/term/hosts/wasmtime/vs-mesh" "$BIN/$tag.threads.wasm" --workers "$w" -- "$data" "$@" ) > "$RUNS/$row.out" 2> "$RUNS/$row.err"
  rc=$?; wall=$(awk -v a="$a" -v b="$EPOCHREALTIME" 'BEGIN{printf "%.3f", b-a}')
  rows=$(wc -l < "$data")
  echo "$(ts) ROW $row wall=${wall}s ns/row=$(awk -v w="$wall" -v r="$rows" 'BEGIN{printf "%.0f", w*1e9/r}') rc=$rc hash=$(ans_hash "$RUNS/$row.out") load1=$(cut -d' ' -f1 /proc/loadavg) | $(grep -am1 '^MAIN' "$RUNS/$row.out" | cut -c1-160)"
  [ $rc = 0 ] || tail -3 "$RUNS/$row.err" | cut -c1-300
  ;;
ref)
  data=$1; w=$2; name=$(basename "$data" .txt); row="cfast-$name-${w}w"
  a=$EPOCHREALTIME; timeout 60 "$D/cfast" "$data" --workers "$w" > "$RUNS/$row.out" 2> "$RUNS/$row.err"; rc=$?
  wall=$(awk -v a="$a" -v b="$EPOCHREALTIME" 'BEGIN{printf "%.3f", b-a}'); rows=$(wc -l < "$data")
  echo "$(ts) ROW $row wall=${wall}s ns/row=$(awk -v w="$wall" -v r="$rows" 'BEGIN{printf "%.0f", w*1e9/r}') rc=$rc hash=$(ans_hash "$RUNS/$row.out") | $(cat "$RUNS/$row.err" | head -1)"
  ;;
esac

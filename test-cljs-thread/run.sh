#!/usr/bin/env bash
# P3 battery — the cljs-thread API surface (vs/src/cljs_thread/core.vs).
#
# Every prog runs three legs and its stdout must equal its expected file exactly:
#   hostless    vs compile + plain wasmtime (the serial leg: no mesh)
#   node        vs mesh --host node --workers 3
#   wasmtime    vs mesh --host wasmtime --workers 3
# Expected file: <prog>.expected-<leg-kind> when present (leg-kind: hostless|mesh),
# else <prog>.expected. Plus one negative case: p3-bad-conveyer.vs must NOT compile.
#
# Usage: bash run.sh [prog ...]    (default: all progs)
set -u
cd "$(dirname "$0")"
VSROOT="$(cd .. && pwd)"   # this tree's root
export PATH="$VSROOT/node_modules/.bin:$VSROOT/../node_modules/.bin:$HOME/.local/bin:$PATH"
VS="$VSROOT/bin/vs"
mkdir -p out
FAIL=0

check() { # prog leg-kind actual-file expected-file
  if diff -u "$4" "$3" > "out/$1.$2.diff" 2>&1; then
    echo "PASS $1 $2"
  else
    echo "FAIL $1 $2 (diff in out/$1.$2.diff)"; FAIL=1
  fi
}

run_prog() {
  local prog="$1" base expected actual
  base="${prog%.*}"
  # hostless
  expected="${base}.expected"; [ -f "${base}.expected-hostless" ] && expected="${base}.expected-hostless"
  if timeout 280 "$VS" compile "$prog" -o "out/${base}.wasm" > "out/${base}.compile.log" 2>&1; then
    timeout 120 wasmtime run -W exceptions=y -W shared-memory=y "out/${base}.wasm" > "out/${base}.hostless.out" 2> "out/${base}.hostless.err"
    check "$base" hostless "out/${base}.hostless.out" "$expected"
  else
    echo "FAIL $base hostless (compile; see out/${base}.compile.log)"; FAIL=1
  fi
  # mesh legs
  expected="${base}.expected"; [ -f "${base}.expected-mesh" ] && expected="${base}.expected-mesh"
  for host in node wasmtime; do
    if timeout 280 "$VS" mesh "$prog" --host "$host" --workers 3 > "out/${base}.${host}.out" 2> "out/${base}.${host}.err"; then
      check "$base" "$host" "out/${base}.${host}.out" "$expected"
    else
      echo "FAIL $base $host (mesh run; see out/${base}.${host}.err)"; FAIL=1
    fi
  done
}

PROGS="${@:-p3-smoke.vs p3-identity.vs p3-core-watch.vs p3-demo-shapes.vs p3_cljs_shapes.cljs}"
for p in $PROGS; do run_prog "$p"; done

# negative: the conveyer rule must refuse compilation, naming itself
if timeout 280 "$VS" compile p3-bad-conveyer.vs -o out/p3-bad-conveyer.wasm > out/p3-bad-conveyer.compile.log 2>&1; then
  echo "FAIL p3-bad-conveyer (compiled; must not)"; FAIL=1
elif grep -q "conveyer must be a vector of local names" out/p3-bad-conveyer.compile.log; then
  echo "PASS p3-bad-conveyer negative"
else
  echo "FAIL p3-bad-conveyer (refused without the conveyer message)"; FAIL=1
fi

exit $FAIL

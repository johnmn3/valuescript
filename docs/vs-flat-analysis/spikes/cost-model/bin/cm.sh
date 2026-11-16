#!/usr/bin/env bash
# cm.sh <dir> <stem> [runs] — compile <stem>.vs (--debug: names attached), disassemble, run <runs> times under wasmtime.
# Everything it prints goes to the caller's log (bench.sh appends stdout+stderr). Extra env (VS_UNI_FRAME=why, …) is
# inherited by the compile.
set -uo pipefail
d="$1"; s="$2"; runs="${3:-1}"
cd "$d" || exit 1
VS=/home/user/valuescript/bin/vs
echo "== cm.sh $s  (tree $(git -C /home/user/valuescript rev-parse --short HEAD), $(wasmtime --version))"
t0=$(date +%s.%N)
"$VS" compile "$s.vs" -o "$s.wasm" --debug > "$s.compile.out" 2> "$s.compile.err"; rc=$?
t1=$(date +%s.%N)
echo "COMPILE rc=$rc secs=$(python3 -I -c "print(round($t1-$t0,1))") bytes=$(stat -c %s "$s.wasm" 2>/dev/null)"
grep -E "^(V|X|G|L|U|LINK-TEMPLATE|WINDOWED|unresolved)" "$s.compile.err" | head -20
[ -n "${VS_UNI_FRAME:-}" ] && grep -v "^(V|X|G|L|U) " "$s.compile.err" | head -60
[ $rc = 0 ] || { tail -20 "$s.compile.err"; exit $rc; }
wasm-objdump -d "$s.wasm" > "$s.dis" 2> "$s.dis.err" || echo "objdump failed: $(head -3 "$s.dis.err")"
echo "DIS lines=$(wc -l < "$s.dis")"
i=0
while [ $i -lt "$runs" ]; do
  echo "-- run $((i+1))"
  wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/ "$s.wasm"
  echo "RUN rc=$?"
  i=$((i+1))
done

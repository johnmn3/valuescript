#!/usr/bin/env bash
# cm.sh <dir> <stem> [runs] — compile <stem>.vs (--debug: names attached), disassemble, run <runs> times under wasmtime,
# then (CM_INLINE=1, the default) twice more with Cranelift's inliner on (`-C inlining=y`, the launcher's bench row).
# Everything it prints goes to the caller's log (bench.sh appends stdout+stderr). Extra env (VS_UNI_FRAME=why, …) is
# inherited by the compile.
set -uo pipefail
d="$1"; s="$2"; runs="${3:-1}"
cd "$d" || exit 1
VS=/home/user/valuescript/bin/vs
W="wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864"
echo "== cm.sh $s  (tree $(git -C /home/user/valuescript rev-parse --short HEAD), $(wasmtime --version), $(TZ=America/New_York date '+%Y-%m-%d %H:%M:%S ET'))"
t0=$(date +%s.%N)
"$VS" compile "$s.vs" -o "$s.wasm" --debug > "$s.compile.out" 2> "$s.compile.err"; rc=$?
t1=$(date +%s.%N)
echo "COMPILE rc=$rc secs=$(python3 -I -c "print(round($t1-$t0,1))") bytes=$(stat -c %s "$s.wasm" 2>/dev/null)"
grep -E "^(X|G|U|LINK-TEMPLATE|WINDOWED|unresolved|UNI-GAP)" "$s.compile.err" "$s.compile.out" | head -40
grep -E "^V [0-9]+ 0 " "$s.compile.err" | head
[ $rc = 0 ] || { tail -20 "$s.compile.err"; exit $rc; }
wasm-objdump -d "$s.wasm" > "$s.dis" 2> "$s.dis.err" || echo "objdump failed: $(head -3 "$s.dis.err")"
echo "DIS lines=$(wc -l < "$s.dis")"
i=0
while [ $i -lt "$runs" ]; do
  echo "-- run plain $((i+1))"
  $W --dir .::/ "$s.wasm"
  echo "RUN rc=$?"
  i=$((i+1))
done
if [ "${CM_INLINE:-1}" = 1 ]; then
  for i in 1 2; do
    echo "-- run inl $i"
    $W -C inlining=y --dir .::/ "$s.wasm"
    echo "RUN rc=$?"
  done
fi

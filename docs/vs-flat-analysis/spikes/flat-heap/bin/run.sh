#!/usr/bin/env bash
# run.sh <dir> <stem> [runs] — compile <stem>.vs once, then run the linked module <runs> times under wasmtime
# (the launcher's own flags), then once with Cranelift's inliner. All output to stdout (bench.sh appends it to the log).
set -uo pipefail
d="$1"; s="$2"; runs="${3:-2}"
cd "$d" || exit 1
VS=/home/user/valuescript/bin/vs
W="wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864"
echo "== run.sh $s  (tree $(git -C /home/user/valuescript rev-parse --short HEAD), $(wasmtime --version), $(TZ=America/New_York date '+%Y-%m-%d %H:%M:%S ET'))"
t0=$(date +%s.%N)
"$VS" compile "$s.vs" -o "$s.wasm" --debug > "$s.compile.out" 2> "$s.compile.err"; rc=$?
t1=$(date +%s.%N)
echo "COMPILE rc=$rc secs=$(python3 -I -c "print(round($t1-$t0,1))") bytes=$(stat -c %s "$s.wasm" 2>/dev/null)"
grep -E "^(X|G|U|LINK-TEMPLATE|WINDOWED|unresolved|UNI-GAP)" "$s.compile.err" "$s.compile.out" | head -40
grep -E "^V [0-9]+ 0 " "$s.compile.err" | head
[ $rc = 0 ] || { tail -20 "$s.compile.err"; exit $rc; }
i=0
while [ $i -lt "$runs" ]; do
  echo "-- run plain $((i+1))"
  timeout 600 $W --dir .::/ "$s.wasm"
  echo "RUN rc=$?"
  i=$((i+1))
done
echo "-- run inl 1"
timeout 600 $W -C inlining=y --dir .::/ "$s.wasm"
echo "RUN rc=$?"

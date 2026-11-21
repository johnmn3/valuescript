#!/usr/bin/env bash
# P3: compile <prog.vs> once under VS_RUNG=why (census: __row-* / __line-fold helpers, F1-OFF lines), then run the module
# as run_program does (wasmtime run … --dir $PWD::/ prog.wasm <args>) on NK1 data. One log; every failure writes DIE.
# usage: p3.sh <prog.vs> <data> <runs>      (cwd = the data directory)
set -u
P=$1; D=$2; N=${3:-1}; stem=$(basename "$P" .vs)
VR=${VSROOT:-/home/user/valuescript}; export PATH=$VR/bin:$PATH VS_RUNG=why VS_CLJ_ROOTS=/home/user/wt/cohost-main/src
echo "P3 $(TZ=America/New_York date '+%F %T %Z') prog=$P sha=$(sha256sum "$P" | cut -c1-16) data=$D branch=$(git -C $VR rev-parse --short=9 HEAD) builder=$(sha256sum $VR/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) cohost=$(git -C /home/user/wt/cohost-main rev-parse --short=9 HEAD) wasmtime=$(wasmtime --version | cut -d' ' -f2) load=$(cut -d' ' -f1 /proc/loadavg)"
s=$(date +%s.%N); timeout 2400 vs compile "$P" -o "$stem.wasm" > "$stem.cout" 2> "$stem.cerr"; rc=$?; e=$(date +%s.%N)
echo "COMPILE rc=$rc wall=$(python3 -c "print(round($e-$s,1))")s row-helpers=$(grep -c '__row-' "$stem.names" 2>/dev/null) fold-helpers=$(grep -c '__line-fold' "$stem.names" 2>/dev/null)"
cat "$stem.cout" "$stem.cerr" | grep -E 'F1-OFF|ROW-OFF|F6-OFF' | sort | uniq -c | head -40
[ $rc -eq 0 ] || { echo "DIE compile rc=$rc"; grep -E '^X |^E ' "$stem.cerr" | head -5; exit 1; }
for i in $(seq 1 "$N"); do
  s=$(date +%s.%N); timeout 1800 wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir "$PWD::/" "$stem.wasm" "$D" 250000 phases > "$stem.run$i" 2>&1; rc=$?; e=$(date +%s.%N)
  h=$(python3 -c "
import hashlib;out=open('$stem.run$i').read()
print(hashlib.sha256(''.join(l+'\n' for l in out.split('\n') if l.startswith('{') or l.startswith('stations=')).encode()).hexdigest()[:16])")
  echo "RUN $i rc=$rc wall=$(python3 -c "print(round(($e-$s)*1000,1))")ms hash=$h load=$(cut -d' ' -f1 /proc/loadavg) $(grep -E '^MAIN|^stations=|^STAGE core' "$stem.run$i" | tr '\n' ' ' | cut -c1-200)"
  [ $rc -eq 0 ] || { echo "DIE run $i rc=$rc"; grep -E 'RUN-TRIP|trap' "$stem.run$i" | head -3 | cut -c1-300; }
done
echo "P3-END $(TZ=America/New_York date '+%T %Z')"

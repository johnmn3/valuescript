#!/usr/bin/env bash
# P1: the identity gate, measured. Compile both probes with VS_RUNG=why; count F1-OFF lines and fold helpers.
cd "$(dirname "$0")"; mkdir -p cohost; cp -f p1_cohost_core.vs cohost/core.vs; export PATH=/home/user/wt/racenk/bin:$PATH VS_RUNG=why VS_COMPILE_CACHE=0
for p in probe_c probe_q; do
  s=$(date +%s.%N); vs compile $p.vs -o $p.wasm > $p.out 2> $p.err; rc=$?; e=$(date +%s.%N)
  echo "== $p rc=$rc compile=$(python3 -c "print(round($e-$s,1))")s F1-OFF: $(grep -h 'F1-OFF' $p.out $p.err | sort -u | tr '\n' ';')"
  [ $rc -eq 0 ] || { echo "DIE $p compile rc=$rc"; tail -3 $p.err; continue; }
  ls $p* | tr '\n' ' '; echo
  wasmtime run -W threads=y -W shared-memory=y -W exceptions=y $p.wasm 2>&1 | head -2
done

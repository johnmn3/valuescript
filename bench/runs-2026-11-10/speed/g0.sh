#!/usr/bin/env bash
# g0.sh — CHANGE-LIST §8 G0: the old set, compiled by the INSTALLED pair before the speed landing (the previous pair for
# G4/G5): vanilla_1brc (F5 on and VS_F5=0), bench_stream, bench_mmap, each thread-transformed; the pair id recorded.
set -u
G=/tmp/claude-0/-home-user/0194aa4f-6eb4-5759-8933-3c73db4afd78/scratchpad/landing/speed/g0
V=/home/user/wt/integ/vs; export TMPDIR=$G/tmp; mkdir -p $TMPDIR
ts(){ TZ=America/New_York date '+%H:%M:%S ET'; }
echo "G0 start $(ts) pair $(sha256sum < $V/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) HEAD $(git -C $V rev-parse --short=13 HEAD)"
cp $V/bench/1brc/vanilla_1brc.vs $G/vanilla.vs; cp $V/bench/1brc/bench_stream.vs $G/stream.vs; cp $V/bench/1brc/bench_mmap.vs $G/mmap.vs
cd $G
for p in vanilla stream mmap; do
  VS_COMPILE_CACHE=0 timeout 600 $V/bin/vs compile $p.vs -o $p.wasm > $p.compile.log 2>&1; rc=$?
  python3 $V/wasm-threads/transform.py $p.wasm $p.names $p.threads.wasm > $p.transform.log 2>&1; rt=$?
  echo "$p compile rc=$rc transform rc=$rt $(sha256sum < $p.wasm | cut -c1-16) $(ts)"; done
VS_F5=0 VS_COMPILE_CACHE=0 timeout 600 $V/bin/vs compile vanilla.vs -o vanilla-nof5.wasm > vanilla-nof5.compile.log 2>&1
echo "vanilla-nof5 compile rc=$? $(sha256sum < vanilla-nof5.wasm | cut -c1-16) $(ts)"
grep -c "add-row__agg\|parse-line__aggcap" vanilla.names | sed 's/^/vanilla F5 witness names: /'
echo "G0 end $(ts)"

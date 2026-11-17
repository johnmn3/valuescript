#!/bin/bash
# r6-after.sh — after r6-build.sh lands: install the nine files in this branch, rewarm, then measure (one log
# /home/user/w/runs/after-r6.log): the str microbenches (bin/strmb.vs, bin/fmtmb.vs — STRLEAF's own gate), ENVBIG's
# gate (the FULL environment with VS_TALLY_FLUSH_T=77 VS_U1_OFF=derive: the snapshot image's cells 964 / 972 must take
# them), the CLI (hello: vs-embed direct, the leg, bin/vs), the COLD table (VS_MESH_FOLD=0) and the REPEAT table.
L=/home/user/w/runs/after-r6.log; : > $L
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" >> $L; }
grep -q "R6-VERDICT: LANDED" /home/user/w/wt/r6/logs/driver.log || { say "DIE r6 not landed: $(grep -E 'DIE|VERDICT' /home/user/w/wt/r6/logs/driver.log | tail -1)"; exit 1; }
say "$(grep 'PAIR R6 LANDED' /home/user/w/wt/r6/logs/driver.log)"
B=/home/user/valuescript; K=$B/src/vs/kernel/wasm; W=/home/user/w; V=$W/bench/v500k.txt; M=$W/bench/m5.txt
for f in boot.vs program_runtime.vs; do cmp -s $K/$f /home/user/w/wt/tree/src/vs/kernel/wasm/$f || { say "DIE branch $f differs from R6's source"; exit 1; }; done
for f in valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules; do cp -a /home/user/w/wt/r6/pair/$f $K/ || { say "DIE install $f"; exit 1; }; done
say "installed R6: builder $(sha256sum $K/valuescript.wasm | cut -c1-16)"
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH
cd $W/bin
for p in vanilla_stream bench_stream hello strmb fmtmb; do
  a=""; [ $p = vanilla_stream ] && a="-- $V 250000 phases"; [ $p = bench_stream ] && a="-- $V 4 8388608 phases"
  VS_MESH_FOLD=0 timeout 900 $B/bin/vs mesh $p.vs --workers 4 $a > $W/runs/r6-warm-$p.out 2>&1 || { say "DIE warm $p: $(tail -2 $W/runs/r6-warm-$p.out)"; exit 1; }
done
say "warm vanilla: $(grep MAIN $W/runs/r6-warm-vanilla_stream.out | cut -c1-100)"
say "strmb: $(grep str2 $W/runs/r6-warm-strmb.out)  (R4+snapshot: 1,421-1,592 ns)"
say "fmtmb: $(grep -E '^(str-long|str-3strs|fmt-tenths|entry) ' $W/runs/r6-warm-fmtmb.out | tr '\n' ' ')  (before: 2585 / 2949 / 4039 / 15277)"
# ENVBIG: the full environment (this shell's, ~9.7 KB) plus two switches; the image the run writes must hold them
D=/root/.cache/vs-hosts/vs-embed-mesh
VS_TALLY_FLUSH_T=77 VS_U1_OFF=derive $B/bin/vs mesh hello.vs --workers 1 > /dev/null 2>&1
S=$(ls -t $D/*-snap2-*.snap | head -1)
say "ENVBIG: env $(env | wc -c) B; newest image $(basename $S | cut -c1-12)…: $(python3 -c "
import struct; d=open('$S','rb').read(4096); print('964 =', struct.unpack_from('<i',d,964)[0], '972 =', struct.unpack_from('<i',d,972)[0])") (want 77 / 16)"
# the CLI, hello (cached entry): direct, the leg, bin/vs
MD=$(ls -d ~/.cache/vs/mesh-run/*hello.vs); E=$B/term/hosts/c/vs-embed
for c in "direct|$E mesh $MD/prog.threads.wasm --workers 1" "leg|bash $B/scripts/vs-wasm-leg --cli mesh $W/bin/hello.vs --workers 1" "bin/vs|$B/bin/vs mesh $W/bin/hello.vs --workers 1"; do
  n=${c%%|*}; cmd=${c#*|}
  say "CLI hello $n: $(python3 -c "
import subprocess,time,sys
c=sys.argv[1].split(); ts=[]
for i in range(25):
    t=time.perf_counter(); subprocess.run(c,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL); ts.append((time.perf_counter()-t)*1e3)
ts.sort(); print(f'best {ts[0]:.2f} med {ts[12]:.2f} ms')" "$cmd")"
done
ROWS=( "vs-van-v500k-1w|1|$V|vs:$B:vanilla_stream|250000 phases" "vs-van-v500k-4w|4|$V|vs:$B:vanilla_stream|250000 phases"
       "vs-van-m5-1w|1|$M|vs:$B:vanilla_stream|250000 phases" "vs-van-m5-4w|4|$M|vs:$B:vanilla_stream|250000 phases" )
CF=( "cfast-v500k-1w|1|$V|cfast" "cfast-v500k-4w|4|$V|cfast" "cfast-m5-1w|1|$M|cfast" "cfast-m5-4w|4|$M|cfast" )
VS_MESH_FOLD=0 python3 $W/tools/bars.py 9 "${ROWS[@]}" \
 "vs-bs-v500k-1w|1|$V|vs:$B:bench_stream|1 8388608 phases" "vs-bs-v500k-4w|4|$V|vs:$B:bench_stream|4 8388608 phases" \
 "vs-bs-m5-1w|1|$M|vs:$B:bench_stream|1 8388608 phases" "vs-bs-m5-4w|4|$M|vs:$B:bench_stream|4 8388608 phases" \
 "${CF[@]}" > $W/runs/r6-cold-bars.txt 2>&1
say "R6-COLD-BARS-DONE"
for d in $V $M; do $B/bin/vs mesh vanilla_stream.vs --workers 4 -- $d 250000 phases > /dev/null 2>&1; done
python3 $W/tools/bars.py 9 "${ROWS[@]}" "${CF[@]}" > $W/runs/r6-repeat-bars.txt 2>&1
say "R6-REPEAT-BARS-DONE"
say "R6-AFTER-DONE"

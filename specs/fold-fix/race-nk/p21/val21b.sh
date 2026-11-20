#!/bin/bash
# val21b.sh — pair 21 vs R11 on ONE launcher: this tree copied (no .git) with R11's pair installed (the build clone's
# runner refused `mesh` — val21.sh's R11 rows all rc 2). fin_u15_hash_test on both (pair 21 walled at the 60 s compile
# bound once), the malformed-row probe on R11, then cold (VS_MESH_FOLD=0) and repeat bar tables, best of 7,
# pair 21 / R11 / cfast interleaved. Log: /home/user/w/runs/val21b.log.
L=/home/user/w/runs/val21b.log; O=/home/user/w/runs/val21; : > $L
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" >> $L; }
B=/home/user/valuescript; C=/home/user/w/wt/r11tree; W=/home/user/w; V=$W/bench/v500k.txt; M=$W/bench/m5.txt; H=$B/specs/fold-fix/race-nk
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH
rm -rf $C; mkdir -p $C; (cd $B && tar --exclude=./.git -cf - .) | (cd $C && tar -xf -)
for f in $H/r11/pair/*; do cp -a $f $C/src/vs/kernel/wasm/; done
say "A pair21 $(sha256sum < $B/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) · B R11 $(sha256sum < $C/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) (copy $C)"
for t in A:$B B:$C; do k=${t%%:*}; r=${t#*:}; (cd $r && timeout 600 bin/vs test test/vs/fin_u15_hash_test.vs > $O/u15-$k.out 2>&1); say "TEST fin_u15 $k (load1 $(cut -d' ' -f1 /proc/loadavg)): $(grep -a 'VS-TEST\|WALLED' $O/u15-$k.out | tr '\n' '|' | cut -c1-200)"; done
cp $O/mal.txt $O/mal-B2.txt
(cd $W/bin && VS_MESH_FOLD=0 timeout 120 $C/bin/vs mesh $B/specs/fold-fix/probes/vanilla_stream.vs --workers 1 -- $O/mal-B2.txt 4 > $O/mal-B2.out 2>&1); say "MALFORMED R11 rc=$?: $(tr '\n' '|' < $O/mal-B2.out | cut -c1-300)"
cd $W/bin
ROWS=(); for d in v500k:$V m5:$M; do n=${d%%:*}; f=${d#*:}; for w in 1 4; do ROWS+=("p21-$n-${w}w|$w|$f|vs:$B:vanilla_stream|250000 phases" "r11-$n-${w}w|$w|$f|vs:$C:vanilla_stream|250000 phases" "cfast-$n-${w}w|$w|$f|cfast"); done; done
say "COLD start load1 $(cut -d' ' -f1 /proc/loadavg)"; VS_MESH_FOLD=0 python3 $H/tools/bars.py 7 "${ROWS[@]}" > $O/cold-b.txt 2>&1; grep -av 'usage\|unknown arg' $O/cold-b.txt >> $L
say "REPEAT start load1 $(cut -d' ' -f1 /proc/loadavg)"; python3 $H/tools/bars.py 7 "${ROWS[@]}" > $O/repeat-b.txt 2>&1; grep -av 'usage\|unknown arg' $O/repeat-b.txt >> $L
say "VAL21B DONE"

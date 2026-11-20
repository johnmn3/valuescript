#!/bin/bash
# val21.sh — validate the other lane's pair 21 (1brc 8684870531: nonl scan + take-once + right-size on the R11 base)
# against R11 on this box: the R11 after-set's quick correctness checks on pair 21, a malformed-row probe on both pairs
# (pair 21's no-newline scan drops a row's error when its newline precedes any ';'), and a cold (VS_MESH_FOLD=0) bar
# table, pair 21 / R11 / cfast interleaved, best of 5. Log: /home/user/w/runs/val21.log.
L=/home/user/w/runs/val21.log; O=/home/user/w/runs/val21; mkdir -p $O; : > $L
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" >> $L; }
B=/home/user/valuescript; T=/home/user/w/wt/tree; W=/home/user/w; V=$W/bench/v500k.txt; M=$W/bench/m5.txt; H=$B/specs/fold-fix/race-nk
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH
for f in $H/r11/pair/*; do cp -a $f $T/src/vs/kernel/wasm/; done
say "A pair21 $(sha256sum < $B/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16)/$(sha256sum < $B/src/vs/kernel/wasm/valuescript-core.wasm | cut -c1-16) · B R11 $(sha256sum < $T/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16)/$(sha256sum < $T/src/vs/kernel/wasm/valuescript-core.wasm | cut -c1-16)"
cd $B; for f in fin_u15_hash_test assoc_odd_args_test; do timeout 600 bin/vs test test/vs/$f.vs > $O/t-$f.out 2>&1; say "TEST $f: $(grep -a VS-TEST $O/t-$f.out | tail -1)"; done
cd $H/r8/pre; for p in hs nil2 nil4; do timeout 600 $B/bin/vs mesh $PWD/$p.vs --workers 1 > $O/$p.out 2>&1; say "PROBE $p: $(tr '\n' '|' < $O/$p.out | cut -c1-300)"; done
cd $H/r7; for v in vsfdiag vsfdiag-forced; do say "$v: $(timeout 900 $B/bin/vs mesh $PWD/$v.vs --workers 1 -- $V 250000 2>&1 | grep -a DIAG | cut -c1-40)"; done
# malformed rows: one row whose newline precedes any ';', between valid rows (fresh file each pair)
SP=$B/specs/fold-fix/probes/vanilla_stream.vs
printf 'Abha;12.3\nBadRowNoSemicolon 4.5\nAbha;-1.0\nZurich;3.4\n' > $O/mal.txt
for t in A:$B B:$T; do k=${t%%:*}; r=${t#*:}; cp $O/mal.txt $O/mal-$k.txt
  (cd $r && VS_MESH_FOLD=0 timeout 120 bin/vs mesh $SP --workers 1 -- $O/mal-$k.txt 4 > $O/mal-$k.out 2>&1); say "MALFORMED $k rc=$?: $(tr '\n' '|' < $O/mal-$k.out | cut -c1-300)"; done
cd $W/bin
ROWS=(); for d in v500k:$V m5:$M; do n=${d%%:*}; f=${d#*:}; for w in 1 4; do ROWS+=("p21-$n-${w}w|$w|$f|vs:$B:vanilla_stream|250000 phases" "r11-$n-${w}w|$w|$f|vs:$T:vanilla_stream|250000 phases" "cfast-$n-${w}w|$w|$f|cfast"); done; done
say "COLD bars start, load1 $(cut -d' ' -f1 /proc/loadavg)"
VS_MESH_FOLD=0 python3 $H/tools/bars.py 5 "${ROWS[@]}" > $O/cold-bars.txt 2>&1
say "COLD bars done, load1 $(cut -d' ' -f1 /proc/loadavg)"; cat $O/cold-bars.txt >> $L
git -C $T checkout -q -- src/vs/kernel/wasm; say "VAL21 DONE"

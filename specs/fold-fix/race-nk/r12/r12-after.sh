#!/bin/bash
# r12-after.sh — R12's quick after-set on the installed pair: R9's fixed reds, probes, VSFDIAG twins, up to eight tests
# main added since the merge base (main's fixes held), and a cold 1BRC table vs cfast (best of 3). Log /home/user/w/runs/after-r12.log
L=/home/user/w/runs/after-r12.log; O=/home/user/w/runs/r12after; mkdir -p $O; : > $L
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" >> $L; }
B=/home/user/valuescript; W=/home/user/w; V=$W/bench/v500k.txt; M=$W/bench/m5.txt; H=$B/specs/fold-fix/race-nk
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH
say "pair $(sha256sum < $B/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16)/$(sha256sum < $B/src/vs/kernel/wasm/valuescript-core.wasm | cut -c1-16)"
cd $B; for t in test/vs/fin_u15_hash_test.vs test/vs/assoc_odd_args_test.vs $(cat $1); do n=$(basename $t .vs); timeout 300 bin/vs test $t > $O/$n.out 2>&1; say "TEST $n: $(grep -a 'VS-TEST\|WALLED\|FAIL' $O/$n.out | tail -2 | tr '\n' '|' | cut -c1-200)"; done
cd $H/r8/pre; for p in hs nil2 nil4; do timeout 600 $B/bin/vs mesh $PWD/$p.vs --workers 1 > $O/$p.out 2>&1; say "PROBE $p: $(tr '\n' '|' < $O/$p.out | cut -c1-300)"; done
cd $H/r7; for v in vsfdiag vsfdiag-forced; do say "$v: $(timeout 900 $B/bin/vs mesh $PWD/$v.vs --workers 1 -- $V 250000 2>&1 | grep -a DIAG | cut -c1-40)"; done
cd $W/bin; ROWS=(); for d in v500k:$V m5:$M; do n=${d%%:*}; f=${d#*:}; for w in 1 4; do ROWS+=("r12-$n-${w}w|$w|$f|vs:$B:vanilla_stream|250000 phases" "cfast-$n-${w}w|$w|$f|cfast"); done; done
VS_MESH_FOLD=0 python3 $H/tools/bars.py 3 "${ROWS[@]}" > $O/cold.txt 2>&1; grep -av 'usage\|unknown arg' $O/cold.txt >> $L
say "AFTER-R12 DONE"

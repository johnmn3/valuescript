#!/bin/bash
L=/home/user/w/runs/chain-r1.log
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" >> $L; }
say "chain: waiting for universe mint and program_runtime re-encode"
until grep -q "MINT rc=" /home/user/w/wt/mint/mint.log && grep -qE "REENC-DONE|DIE" /home/user/w/wt/renc/reenc-program_runtime.log; do sleep 5; done
say "mint: $(grep 'MINT rc=' /home/user/w/wt/mint/mint.log) / reenc: $(grep -E 'REENC-DONE|DIE' /home/user/w/wt/renc/reenc-program_runtime.log)"
grep -q "MINT rc=0" /home/user/w/wt/mint/mint.log || { say "DIE mint failed"; exit 1; }
grep -q "REENC-DONE" /home/user/w/wt/renc/reenc-program_runtime.log || { say "DIE reenc failed"; exit 1; }
say "chain: r1-build.sh"
bash /home/user/valuescript/specs/fold-fix/race-nk/r1/r1-build.sh
grep -q "R1-VERDICT: LANDED" /home/user/w/wt/r1/logs/driver.log || { say "DIE r1-build: $(grep -E 'DIE|VERDICT' /home/user/w/wt/r1/logs/driver.log | tail -2)"; exit 1; }
say "chain: $(grep 'PAIR R1 LANDED' /home/user/w/wt/r1/logs/driver.log)"
N=7 bash /home/user/valuescript/specs/fold-fix/race-nk/r1/r1-bars.sh
say "chain: bars $(grep -E 'R1-BARS-DONE|DIE' /home/user/w/runs/r1-bars.log | tail -1)"

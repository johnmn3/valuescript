#!/bin/bash
# chain-c5.sh — re-emit (record-emit5.repl on boot4.wasm) → tools/fwdref.py over every module → compile-emitted.sh. ONE log on
# stdout; every failure path writes DIE.
set -uo pipefail
D=/home/user/valuescript/specs/fold-fix/cohost-parfuse; S=/tmp/claude-0/-home-user/80335d8d-c012-516c-8279-624e398d1037/scratchpad
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
cp $D/boot/record-emit5.repl /home/user/w/cp/record-emit5.repl
timeout 1200 bash $D/boot/boot.sh run /home/user/w/cp/boot4.wasm /home/user/w/cp/record-emit5.repl > $S/boot/rec5d.log 2>&1; rc=$?
grep -v '^nil$' $S/boot/rec5d.log | grep -aE 'BOOT: /|STAGE eval-str done|EMIT|THREW|RUN rc|^stations' | cut -c1-260
[ $rc = 0 ] || { say "DIE re-emit rc=$rc"; exit 1; }
grep -aq 'EMIT: failures 0' $S/boot/rec5d.log || { say "DIE emit failures"; exit 1; }
cp /home/user/w/cp/cohost_vanilla5.vs /home/user/w/cp/c5/cohost_vanilla5.vs
n=0; for m in cohost.core cohost.string vanilla-1brc; do python3 -I $D/tools/fwdref.py /home/user/w/cp/c5/cohost_vanilla5.vs $m | tee /dev/stderr | head -1 | grep -q 'use-before-def 0$' || n=$((n+1)); done 2>&1
[ $n = 0 ] || { say "DIE fwdref: $n module(s) with use-before-def"; exit 1; }
say "FWDREF clean"
rm -f /home/user/w/cp/c5/cohost_vanilla5.{wasm,err,out}
bash $D/boot/compile-emitted.sh /home/user/w/cp/c5/cohost_vanilla5.vs

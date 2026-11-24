#!/bin/bash
# re-derive the 60 s walls: the same tests at VS_TEST_TIMEOUT=600 (a measurement, not the verdict), wall + load each
set -uo pipefail
T=${T:-/home/user/valuescript/.claude/worktrees/agent-a5c8f4cf82c71dee7}; D=$1; mkdir -p $D
export PATH=/root/.local/opt/wabt-1.0.39/bin:$HOME/.local/bin:$PATH
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
cd $T
s=$(date +%s); l0=$(cut -d' ' -f1 /proc/loadavg)
timeout -k 30 900 bin/vs compile test/vs/byte_row_test.vs -o $D/byte_row.wasm > $D/brc.log 2>&1; rc=$?
say "byte_row COMPILE ALONE rc=$rc wall $(( $(date +%s) - s ))s load $l0 -> $(cut -d' ' -f1 /proc/loadavg)"
tail -2 $D/brc.log | cut -c1-200; rm -f $D/brc.log $D/byte_row.*
for t in byte_row splice_real_site fold_par bit_door tatwd_d3_bars analyzer_nonascii_name pscr_agg raw_array native_reduce; do
  L=$D/$t.log; s=$(date +%s); l0=$(cut -d' ' -f1 /proc/loadavg)
  VS_TEST_TIMEOUT=600 timeout -k 30 1500 bin/vs test "test/vs/${t}_test.vs" > $L 2>&1; rc=$?
  say "$t rc=$rc wall $(( $(date +%s) - s ))s load $l0 -> $(cut -d' ' -f1 /proc/loadavg)"
  grep -aE 'VS-TEST|passed|PASS|FAIL|WALLED' $L | tail -3 | cut -c1-240 | sed "s/^/  [$t] /"
  if grep -aqE 'pass=1 fail=0 walled=0' $L; then rm -f $L; else grep -aE 'FAIL|rror|trap|expected|actual' $L | head -8 | cut -c1-240 | sed "s/^/  [$t !] /"; fi
done
say REWALL-END

#!/bin/bash
# cp19-named.sh <work> — CP19's named tests on the installed pair, one at a time (bin/vs test).
# Each log is read into the summary, then deleted unless the test is not a clean pass (kept for re-derivation).
set -uo pipefail
T=${T:-/home/user/valuescript/.claude/worktrees/agent-a5c8f4cf82c71dee7}; K=$T/src/vs/kernel/wasm
D=$(mkdir -p "${1:?work}" && cd "$1" && pwd); mkdir -p $D/tlogs
export PATH=/root/.local/opt/wabt-1.0.39/bin:$HOME/.local/bin:$PATH
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
cd $T
say "CP19 named · builder $(sha256sum $K/valuescript.wasm | cut -c1-16) · core $(sha256sum $K/valuescript-core.wasm | cut -c1-16) · kernel $(sha256sum $K/kernel.wasm | cut -c1-16) · load $(cut -d' ' -f1 /proc/loadavg) · avail $(df -h / | tail -1 | awk '{print $4}')"
for t in ${CP19_TESTS:-splice_real_site fold_par fold_site d2_stream_alloc reduced_tag_tally retire_class15_proof bit_door aget_inline tatwd_u2_kernel_rows tatwd_u3_view auto_par_scan reduce_range_long nested_anon_fn tatwd_d3_bars small_vector_tuple door_tuple with_redefs_reaches_callers analyzer_nonascii_name qualified_macro_heads linear_accumulator line_chunk pscr_agg raw_array declared_rest_call b1_binary b1_text_utf16 native_reduce byte_row}; do
  L=$D/tlogs/$t.log; s=$(date +%s)
  timeout -k 30 1500 bin/vs test "test/vs/${t}_test.vs" > $L 2>&1; rc=$?
  say "$t rc=$rc wall $(( $(date +%s) - s ))s load $(cut -d' ' -f1 /proc/loadavg) avail $(df -h / | tail -1 | awk '{print $4}')"
  grep -aE 'VS-TEST|compile|Ran |passed|failed|WALL|wall' $L | tail -4 | cut -c1-240 | sed "s/^/  [$t] /"
  if grep -aqE 'VS-TEST: files=1 pass=1 fail=0 walled=0' $L && [ $rc = 0 ]; then rm -f $L
  else grep -aE 'FAIL|ERROR|rror|trap|expected|actual' $L | head -6 | cut -c1-240 | sed "s/^/  [$t !] /"; fi
done
say "CP19-NAMED-END"

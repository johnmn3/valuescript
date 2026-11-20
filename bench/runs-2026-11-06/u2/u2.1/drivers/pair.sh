#!/bin/bash
# c-speed U2.1, THE PAIR (U2.1-CHANGES.md §2 steps 4-5): one corpus mint over the three corpus files this unit edited
# (core.vs, jit_wasm.vs, wasm/backend.vs), the rebuilt kernel installed as the link's input, linkstream, byform-link,
# byform-land, then the unit's tests on the LANDED pair before it is installed. Stops at the first red of a build leg; a red
# test is recorded and the run goes on (the integrator reads them all, then fixes at the producer).
# Logs: vs/bench/runs-2026-11-06/u2/u2.1/pair/.
set -u -o pipefail
S=/tmp/claude-0/-home-user/2b6d9dec-31e8-56ec-aff2-43aa014210c0/scratchpad
R=/home/user/atom.broker; V=$R/vs; W=$S/u2.1/pairwork; L=$V/bench/runs-2026-11-06/u2/u2.1/pair
export PATH=$S/wasmtime-dl/wasmtime-v45.0.1-x86_64-linux:$R/node_modules/.bin:$PATH
unset VALUESCRIPT_PATH VALUESCRIPT_CORE_PATH ARTIFACT
mkdir -p $W $L $L/tests
ts(){ TZ=America/New_York date '+%Y-%m-%d %H:%M:%S'; }
log(){ echo "$(ts) ET $*" | tee -a $L/driver.log; }
step(){ local name=$1; shift; local t0=$EPOCHREALTIME
  log "START $name: $*"
  ( cd $V && "$@" ) > $L/$name.log 2>&1; local rc=$?
  log "END $name rc=$rc wall_ms=$(( (${EPOCHREALTIME/./} - ${t0/./}) / 1000 )) load=$(cut -d' ' -f1-3 /proc/loadavg)"
  [ $rc = 0 ] || { log "STOP at $name rc=$rc: $(tail -3 $L/$name.log | tr '\n' '|' | cut -c1-300)"; exit 1; }
}
commit(){ ( cd $R && git add -A vs/records vs/src/vs/kernel/wasm && git add -f $L && { git diff --cached --quiet && echo "nothing to commit: $1" && exit 0; }; git commit -q -m "$1" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>" -m "Claude-Session: https://claude.ai/code/session_01AHs4KEQ5vijXPVfSqgnFHq" && git push -q -u origin claude/vs-1brc-o4c ) >> $L/git.log 2>&1 || { log "STOP: commit/push failed"; exit 1; }; log "committed $(git -C $R rev-parse --short HEAD): $1"; }

log "BEGIN U2.1 pair · HEAD $(git -C $R rev-parse --short HEAD) · installed pair $(sha256sum < $V/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) · load $(cut -d' ' -f1-3 /proc/loadavg)"
step procedure bash scripts/check-procedure-current
if [ "${PAIR_PHASE:-all}" != link ]; then
# 1. the corpus mint: ONE call over the three edited corpus files, into a copy of the tree, the installed pair the minter
rm -rf $W/rec && cp -a $V/records $W/rec
MINT_FILES=${MINT_FILES:-core.vs jit_wasm.vs wasm/backend.vs}
step mint python3 toolchain/mint-records $W/mint $W/rec --into-existing --serial $(for f in $MINT_FILES; do echo -n "$V/src/vs/$f=src/vs/$f "; done)
grep -E 'SERIAL |RECORDS-WRITE|RECORDS-CHECK:' $L/mint.log | cut -c1-200 | tee -a $L/driver.log
grep -qE 'stale 0 · doubled 0' $L/mint.log || { log "STOP: the mint's tree check is not clean ($(grep -cE 'RECORDS-STALE' $L/mint.log) stale)"; grep -E 'RECORDS-STALE' $L/mint.log | head -10 | tee -a $L/driver.log; exit 1; }
rm -rf $V/records && cp -a $W/rec $V/records
step records-check python3 toolchain/records.py check $V/records
grep -qE 'stale 0 · doubled 0' $L/records-check.log || { log "STOP: records check not clean"; exit 1; }
# 2. the rebuilt kernel is the link's input (its template consumes vs/src/vs/kernel/wasm/kernel.wasm); runtime.wasm unchanged
cp $S/u2.1/krb/kernel.wasm $V/src/vs/kernel/wasm/kernel.wasm
log "kernel.wasm installed for the link: $(sha256sum < $V/src/vs/kernel/wasm/kernel.wasm | cut -c1-16) (K1, ks_lowered $(wasm-objdump -x -j Export $V/src/vs/kernel/wasm/kernel.wasm | grep -c '"ks_lowered"'))"
commit "c-speed U2.1: corpus records minted ($MINT_FILES in one mint call); the rebuilt kernel 1a625b5a the link's input; records.py check stale 0"
fi
[ "${PAIR_PHASE:-all}" = mint ] && { log "PAUSE after the mint (PAIR_PHASE=mint): the link waits for the review"; exit 0; }
[ "${PAIR_PHASE:-all}" = link ] && { step records-check python3 toolchain/records.py check $V/records; grep -qE 'stale 0 · doubled 0' $L/records-check.log || { log "STOP: records check not clean"; exit 1; }; }
SRC=$(git -C $R rev-parse HEAD)
# 3. the pair
rm -rf $W/stream $W/linkwork
step linkstream python3 toolchain/records.py linkstream $V/records $W/stream
step link bash toolchain/byform-link $W/linkwork $W/stream
grep -q 'BYFORM-LINK DONE' $L/link.log || { log "STOP: link not DONE"; exit 1; }
step land bash toolchain/byform-land $W/linkwork $SRC
grep -q 'BYFORM-LAND DONE' $L/land.log || { log "STOP: land not DONE"; exit 1; }
LAND=$W/linkwork/land
log "landed pair $(sha256sum < $LAND/valuescript.wasm | cut -c1-16) core $(sha256sum < $LAND/valuescript-core.wasm | cut -c1-16) · $(grep -E 'SPEED-GATE' $L/land.log | tail -1 | cut -c1-120)"
# 4. the unit's tests on the landed pair, before install
export VALUESCRIPT_PATH=$LAND/valuescript.wasm VALUESCRIPT_CORE_PATH=$LAND/valuescript-core.wasm
for t in step_protocol native_reduce builder_first_push_release lazy_carrier_custody_long par_dispatch_drain reduced_tag_tally \
         pmap_release pkt_c5_misc up1_value_model pkt_a4_lazy comp_transducers fin_u1_core_names injest pkt_b3_bodies \
         collate_a4a3dsl fold_fusion line_range_seq partition_all_slice carry_custody swap_escape retire_escape \
         gap_coll_parity_transients lazy_atom lazy_seq lazy_map_filter gap_value_def rung_range rung_minmax async_protocol_pins \
         pkt_a6c_regex pkt_c4_regex regex regex_char_class_s regex_n_name regex_refusals_supported replace_regex split_regex \
         fin_u6_semantics transient_owner lazy_carriers_outermost_scope rung_store_spill rung_door_long rung_scope_elide rung_undemote; do
  t0=$EPOCHREALTIME
  ( cd $V && VS_TEST_TIMEOUT=180 timeout 900 bash scripts/vs-wasm-leg --cli test $t ) > $L/tests/$t.log 2>&1; rc=$?
  log "TEST $t rc=$rc wall_ms=$(( (${EPOCHREALTIME/./} - ${t0/./}) / 1000 )) $(grep -E 'VS-TEST:|FAIL|WALLED' $L/tests/$t.log | head -3 | tr '\n' ' ' | cut -c1-200)"
done
for s in bench/1brc/vanilla_1brc.vs bench/1brc/bench_mmap.vs bench/runs-2026-11-06/u1/line_fold_probe.vs bench/xf/xf_bench.vs bench/xf/xf_bench2.vs bench/xf/xf_bench3.vs; do
  n=$(basename $s .vs); t0=$EPOCHREALTIME
  ( cd $V && timeout 600 bash scripts/vs-wasm-leg --cli compile $s -o $W/$n.wasm ) > $L/tests/compile-$n.log 2>&1; rc=$?
  log "COMPILE $n rc=$rc wall_ms=$(( (${EPOCHREALTIME/./} - ${t0/./}) / 1000 )) size=$(wc -c < $W/$n.wasm 2>/dev/null) gaps=$(grep -cE '^(V [0-9]+ 0 |G )' $L/tests/compile-$n.log)"
done
unset VALUESCRIPT_PATH VALUESCRIPT_CORE_PATH
# 5. K1's guard on the landed pair (3 of 3)
( cd $V && timeout 3000 bash bench/runs-2026-11-06/u2/k1-guard.sh $LAND --rebuild-dir $S/u2.1/krb/dir --rebuild-out $S/u2.1/krb/kernel.wat ) > $L/k1-guard.log 2>&1; log "K1-GUARD rc=$? $(grep -E '^GUARD' $L/k1-guard.log | tr '\n' ' ' | cut -c1-400)"
log "DONE U2.1 pair (not installed): $LAND"

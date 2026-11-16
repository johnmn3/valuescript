#!/bin/bash
# U2.2 COPY (L-TOOL, DRV row, PLAN SS8.3 TOOL-5): repointed from u2.1/drivers -- S= is durable ~/workspace scratch (override VS_U22_SCRATCH), R= is this repo (override VS_REPO, else script-relative); the dead session scratchpad and home paths are gone. Bodies are U2.1's, unchanged.
# c-speed U2.1: the unit's tests on the LANDED pair (pair.sh step 4's list), resumable — a test whose log already holds
# its VS-TEST line is not re-run — and every red one re-run at once on the INSTALLED pair (Unit 1's 3261508d) as its control,
# so each red reads INTRODUCED (green on the control) or PRE-EXISTING (red there too). The compiles and K1's guard run on
# the final pair, after the reds are fixed. Logs: vs/bench/runs-2026-11-06/u2/u2.2/pair/{driver.log,tests/}.
set -u -o pipefail
S=${VS_U22_SCRATCH:-$HOME/workspace/vs-1brc-u2.2-scratch}
R=${VS_REPO:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../../.." && pwd)}; V=$R/vs; W=$S/u2.2/pairwork; L=$V/bench/runs-2026-11-06/u2/u2.2/pair; LAND=$W/linkwork/land
export PATH=$HOME/.local/bin:$R/node_modules/.bin:$PATH
unset VALUESCRIPT_PATH VALUESCRIPT_CORE_PATH ARTIFACT
mkdir -p $L/tests
ts(){ TZ=America/New_York date '+%Y-%m-%d %H:%M:%S'; }
log(){ echo "$(ts) ET $*" | tee -a $L/driver.log; }
verdict(){ grep -E 'VS-TEST:|FAIL|WALLED' $1 | head -3 | tr '\n' ' ' | cut -c1-220; }
run(){ local t=$1 out=$2 pair=$3 t0=$EPOCHREALTIME rc
  if [ $pair = landed ]; then
    ( cd $V && VALUESCRIPT_PATH=$LAND/valuescript.wasm VALUESCRIPT_CORE_PATH=$LAND/valuescript-core.wasm VS_TEST_TIMEOUT=180 timeout 900 bash scripts/vs-wasm-leg --cli test $t ) > $out 2>&1; rc=$?
  else
    ( cd $V && VS_TEST_TIMEOUT=180 timeout 900 bash scripts/vs-wasm-leg --cli test $t ) > $out 2>&1; rc=$?
  fi
  echo "$rc $(( (${EPOCHREALTIME/./} - ${t0/./}) / 1000 ))"; }
log "RESUME U2.1 tests after the container restart · landed $(sha256sum < $LAND/valuescript.wasm | cut -c1-16) · installed (control) $(sha256sum < $V/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) · load $(cut -d' ' -f1-3 /proc/loadavg)"
for t in step_protocol native_reduce builder_first_push_release lazy_carrier_custody_long par_dispatch_drain reduced_tag_tally \
         pmap_release pkt_c5_misc up1_value_model pkt_a4_lazy comp_transducers fin_u1_core_names injest pkt_b3_bodies \
         collate_a4a3dsl fold_fusion line_range_seq partition_all_slice carry_custody swap_escape retire_escape \
         gap_coll_parity_transients lazy_atom lazy_seq lazy_map_filter gap_value_def rung_range rung_minmax async_protocol_pins \
         pkt_a6c_regex pkt_c4_regex regex regex_char_class_s regex_n_name regex_refusals_supported replace_regex split_regex \
         fin_u6_semantics transient_owner lazy_carriers_outermost_scope rung_store_spill rung_door_long rung_scope_elide rung_undemote; do
  if ! grep -q 'VS-TEST:' $L/tests/$t.log 2>/dev/null; then
    set -- $(run $t $L/tests/$t.log landed)
    log "TEST $t rc=$1 wall_ms=$2 $(verdict $L/tests/$t.log)"
  fi
  if ! grep -qE 'pass=1 fail=0 walled=0|pass=[0-9]+ fail=0 walled=0' $L/tests/$t.log && ! grep -q 'VS-TEST:' $L/tests/$t.control.log 2>/dev/null; then
    set -- $(run $t $L/tests/$t.control.log installed)
    if grep -qE 'fail=0 walled=0' $L/tests/$t.control.log; then cls=INTRODUCED; else cls=PRE-EXISTING; fi
    log "CONTROL $t rc=$1 wall_ms=$2 $cls · $(verdict $L/tests/$t.control.log)"
  fi
done
log "DONE U2.1 tests: $(grep -lE 'VS-TEST:.*(fail=[1-9]|walled=[1-9])' $L/tests/*.log 2>/dev/null | grep -vc control) red on the landed pair; INTRODUCED: $(grep -E ' CONTROL .* INTRODUCED' $L/driver.log | sed -E 's/.* CONTROL ([a-z0-9_]+) .*/\1/' | sort -u | tr '\n' ' ')"

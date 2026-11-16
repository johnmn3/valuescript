#!/usr/bin/env bash
# regates-fp1.sh — the FP1 regate set for the finisher lineage (coordinator, 2026-11-09), adapted from the finisher's
# pair4-gates.sh (HB40) with the audit's fixes and the FP1 probes. Pair 4 is void (entry 6): FP1 = the agg narrowing +
# wmulti-emit-arm + the strict-equal? body landed, these gates green.
#   regates-fp1.sh <tree> <gates-dir> <expected-nine-sums.txt>
# <tree> = a checkout (or scratch copy) with the CANDIDATE nine files installed; <gates-dir> = a checkout of
# claude/vs-1brc-u22-gateprep (pair2-gates.sh); <expected-nine-sums.txt> = "<file> <sha256>" per installed file, from
# the land dir (the identity leg COMPARES, it does not merely record — audit, entry 5 A).
# Legs: identity -> pair2 set whole -> fold-par, def-elision, canonical-form (rc 75 = ENV-WALL, recorded), rung-range
# (test/vs/rung_range_test.vs — the pre-merge lane path was wrong; absent = FAIL), f5-mesh -> five RECORD legs ->
# fin-u6 -> door-long + door-tuple (a01 + a02/a03 together) -> FP1 probes: (reduce 1 2 3) rc 0; vanilla_1brc 23 V rows
# and v1k output IDENTICAL to ref-v1k; agg-validate compiles (its run recorded); pscr_agg no compile wall (its run
# recorded); up1_value_model + async_protocol_pins no longer WALLED(run … strict-equal?); strict_equal_pins green.
set -u
TREE=$1; GATES=$2; EXPECT=$3
VS=$TREE/vs
OUT=$VS/.work/regates-fp1/$(date +%Y%m%d-%H%M%S); mkdir -p "$OUT"; SUM=$OUT/summary.txt; : > "$SUM"
WT="-W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864"
say() { echo "$1" | tee -a "$SUM"; }
fails=0
leg() { say "LEG $1: $2 ($3)"; [ "$2" = FAIL ] && fails=$((fails+1)); return 0; }
say "REGATES-FP1 tree=$TREE out=$OUT $(TZ=America/New_York date '+%Y-%m-%d %H:%M ET')"
say "tree HEAD: $(git -C "$TREE" rev-parse HEAD 2>/dev/null)"
# identity: every installed file's sum equals the expected list's
idf=0
for f in valuescript.wasm valuescript.names valuescript.symtab valuescript.manifest.json valuescript-core.wasm valuescript-core.names valuescript-core.symtab valuescript-core.manifest.json valuescript-core.modules; do
  got=$(sha256sum "$VS/src/vs/kernel/wasm/$f" | cut -d' ' -f1); want=$(awk -v f="$f" '$1==f{print $2}' "$EXPECT")
  echo "$f $got" >> "$OUT/installed.txt"
  [ -n "$want" ] && [ "$got" = "$want" ] || { idf=$((idf+1)); echo "MISMATCH $f got=$got want=${want:-<absent>}" | tee -a "$SUM"; }
done
[ "$idf" = 0 ] && leg identity PASS "nine files match $EXPECT" || leg identity FAIL "$idf file(s) differ from $EXPECT"
# pair2 set whole
if [ -f "$GATES/vs/bench/runs-2026-11-06/u2/u2.2-plan/lanes/gateprep/pair2-gates.sh" ]; then
  bash "$GATES/vs/bench/runs-2026-11-06/u2/u2.2-plan/lanes/gateprep/pair2-gates.sh" "$TREE" > "$OUT/pair2set.log" 2>&1
  grep -q "PAIR2-GATES RESULT: PASS" "$OUT/pair2set.log" && leg pair2set PASS "see pair2set.log" || leg pair2set FAIL "see pair2set.log"
else leg pair2set FAIL "pair2-gates.sh absent in $GATES"; fi
cd "$VS" || exit 2
tv() { timeout 1200 bin/vs test "$1" > "$OUT/$2.log" 2>&1; echo $?; }   # the installed launcher, never node bin/…
rc=$(tv test/vs/fold_par_test.vs fold-par); [ "$rc" = 0 ] && leg fold-par PASS "rc=0" || leg fold-par FAIL "rc=$rc"
rc=$(tv test/vs/def_elision_world_test.vs def-elision); [ "$rc" = 0 ] && leg def-elision PASS "rc=0" || leg def-elision FAIL "rc=$rc"
rc=$(tv test/vs/canonical_form_test.vs canonical-form)
if [ "$rc" = 75 ]; then leg canonical-form RECORD "rc=75 ENV-WALL (standing)"; elif [ "$rc" = 0 ]; then leg canonical-form PASS "rc=0"; else leg canonical-form FAIL "rc=$rc"; fi
if [ -f test/vs/rung_range_test.vs ]; then rc=$(tv test/vs/rung_range_test.vs rung-range); [ "$rc" = 0 ] && leg rung-range PASS "rc=0" || leg rung-range FAIL "rc=$rc"
else leg rung-range FAIL "test/vs/rung_range_test.vs absent"; fi
unset WASMTIME_BIN
if [ -f wasm-threads/tests/run.py ]; then (cd wasm-threads/tests && timeout 1200 python3 run.py f5-mesh-pscr-flat > "$OUT/f5-mesh.log" 2>&1); rc=$?; [ "$rc" = 0 ] && leg f5-mesh PASS "rc=0" || leg f5-mesh FAIL "rc=$rc"
else leg f5-mesh FAIL "wasm-threads/tests/run.py absent"; fi
for t in test/vs/auto-parallel/l06_c6_auto_explain_test.vs test/vs/auto-parallel/auto-par-fuse-tree-reduce-test.vs test/vs/auto-parallel/auto-par-thread-last-parallel-test.vs test/core-census/cc_auto_03_test.vs test/vs/core-census/auto_macros_test.vs; do
  n=$(basename "$t" .vs); rc=$(tv "$t" "rec-$n"); leg "record-$n" RECORD "rc=$rc $(grep -oE 'VS-TEST.*' "$OUT/rec-$n.log" | tail -1)"
done
rc=$(tv test/vs/fin_u6_semantics_test.vs fin-u6); [ "$rc" = 0 ] && leg fin-u6 PASS "rc=0 (F6-2(a))" || leg fin-u6 FAIL "rc=$rc"
rc=$(tv test/vs/rung_door_long_test.vs door-long); [ "$rc" = 0 ] && leg door-long PASS "rc=0" || leg door-long FAIL "rc=$rc"
rc=$(tv test/vs/door_tuple_test.vs door-tuple); [ "$rc" = 0 ] && leg door-tuple PASS "rc=0" || leg door-tuple FAIL "rc=$rc"
# FP1 probes
P=$OUT/probes; mkdir -p "$P"; export VS_COMPILE_CACHE=0
printf '(reduce 1 2 3)\n' > "$P/m.vs"; (cd "$P" && timeout 600 "$VS/bin/vs" compile m.vs -o m.wasm > m.log 2>&1); rc=$?
[ "$rc" = 0 ] && leg reduce-1-2-3 PASS "rc=0" || leg reduce-1-2-3 FAIL "rc=$rc $(grep -E '^X ' "$P/m.log" | head -1)"
cp bench/1brc/vanilla_1brc.vs "$P/"; (cd "$P" && timeout 900 "$VS/bin/vs" compile vanilla_1brc.vs -o vanilla_1brc.wasm > vanilla.log 2>&1); rc=$?
nv=$(grep -c '^V ' "$P/vanilla.log")
if [ "$rc" = 0 ] && [ -f bench/runs-2026-11-06/u2/data/v1k.txt ]; then
  D=$(cd bench/runs-2026-11-06/u2/data && pwd); (cd "$P" && timeout 600 wasmtime run $WT --dir "$D::/" vanilla_1brc.wasm /v1k.txt 250000 > vanilla.out 2> vanilla.err); rrc=$?
  got=$(sha256sum "$P/vanilla.out" | cut -c1-16); want=$(sha256sum "$D/ref-v1k.txt" 2>/dev/null | cut -c1-16)
  [ "$rrc" = 0 ] && [ "$got" = "$want" ] && leg vanilla-1brc PASS "compile rc=0 V=$nv run rc=0 out=$got IDENTICAL ref-v1k" || leg vanilla-1brc FAIL "compile rc=$rc V=$nv run rc=$rrc out=$got ref=$want"
else leg vanilla-1brc FAIL "compile rc=$rc V=$nv $(grep -E '^X ' "$P/vanilla.log" | head -1) (or v1k data absent)"; fi
AGG=$GATES/vs/bench/runs-2026-11-06/u2/u2.2-plan/lanes/gateprep/agg-validate.vs
if [ -f "$AGG" ]; then cp "$AGG" "$P/"; (cd "$P" && timeout 900 "$VS/bin/vs" compile agg-validate.vs -o agg-validate.wasm > aggv.log 2>&1); rc=$?
  if [ "$rc" = 0 ]; then (cd "$P" && timeout 600 wasmtime run $WT agg-validate.wasm > aggv.out 2>&1); rrc=$?; leg agg-validate PASS "compile rc=0; run rc=$rrc recorded: $(tail -1 "$P/aggv.out" | cut -c1-80)"
  else leg agg-validate FAIL "compile rc=$rc $(grep -E '^X ' "$P/aggv.log" | head -1)"; fi
else leg agg-validate FAIL "agg-validate.vs absent in $GATES"; fi
rc=$(tv test/vs/pscr_agg_test.vs pscr-agg); grep -q 'WALLED(compile' "$OUT/pscr-agg.log" && leg pscr-agg FAIL "compile wall: $(grep -oE 'WALLED\(compile[^)]*\)' "$OUT/pscr-agg.log" | head -1)" || leg pscr-agg RECORD "no compile wall; $(grep -oE 'VS-TEST.*|WALLED\(run[^)]*\)' "$OUT/pscr-agg.log" | tail -1)"
for t in up1_value_model_test async_protocol_pins_test; do rc=$(tv "test/vs/$t.vs" "$t"); grep -q 'strict-equal' "$OUT/$t.log" && leg "$t" FAIL "still reaches strict-equal?: $(grep -oE 'WALLED\([^)]*\)' "$OUT/$t.log" | head -1)" || leg "$t" PASS "rc=$rc $(grep -oE 'VS-TEST.*' "$OUT/$t.log" | tail -1)"; done
if [ -f test/vs/strict_equal_pins_test.vs ]; then rc=$(tv test/vs/strict_equal_pins_test.vs strict-equal-pins); [ "$rc" = 0 ] && leg strict-equal-pins PASS "rc=0 $(grep -oE 'VS-TEST.*' "$OUT/strict-equal-pins.log" | tail -1)" || leg strict-equal-pins FAIL "rc=$rc"
else leg strict-equal-pins FAIL "test absent (the strict-equal? unit adds it)"; fi
[ "$fails" = 0 ] && say "REGATES-FP1 RESULT: PASS" || say "REGATES-FP1 RESULT: FAIL ($fails leg(s); summary.txt + per-leg logs in $OUT)"

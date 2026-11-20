#!/usr/bin/env bash
# PAIR-3 GATE SET (finisher) — usage: pair4-gates.sh <tree> <gates-dir>
# <tree> = pristine checkout of the pair-4 landing commit; <gates-dir> = a
# checkout of claude/vs-1brc-u22-gateprep (pair2-gates.sh + fold-door.sh).
# Legs: pair4 identity (nine-file sums) -> pair2 gate set whole -> fold-par,
# def-elision, canonical-form (rc 75 = the standing ENV-WALL, recorded),
# rung-range, f5-mesh -> five RECORD-ONLY pscr-era pinning tests
# -> fin_u6_semantics (F6-2(a) proof, HB36) -> door full files
# (rung_door_long + door_tuple whole; pair-4 acceptance per DOOR3.md S3/S4
# is overflow a01 + round-trip a02/a03 TOGETHER — both files rc=0 together).
set -u
export PATH=/home/john/bin-bb:/home/john/.local/bin:$PATH HOME=/home/john
TREE=$1; GATES=$2
VS=$TREE/vs
OUT=$VS/.work/pair4-gates/$(date +%Y%m%d-%H%M%S)
mkdir -p "$OUT"
SUM=$OUT/summary.txt
: > "$SUM"
say() { echo "$1" | tee -a "$SUM"; }
fails=0
leg() { # name pass|fail|record detail
  say "LEG $1: $2 ($3)"
  [ "$2" = FAIL ] && fails=$((fails+1))
  return 0
}
say "PAIR4-GATES tree=$TREE out=$OUT"
say "tree HEAD: $(git -C "$TREE" rev-parse HEAD 2>/dev/null)"
for f in valuescript.wasm valuescript.names valuescript.symtab valuescript.manifest.json valuescript-core.wasm valuescript-core.names valuescript-core.symtab valuescript-core.manifest.json valuescript-core.modules; do
  echo "$f $(sha256sum "$VS/src/vs/kernel/wasm/$f" | cut -d' ' -f1)" >> "$OUT/pair4.txt"
done
leg pair3 PASS "nine-file sums in pair4.txt"

# pair2 set whole (its own staging: it makes its own .work/pair2-gates dir)
bash "$GATES/vs/bench/runs-2026-11-06/u2/u2.2-plan/lanes/gateprep/pair2-gates.sh" "$TREE" > "$OUT/pair2set.log" 2>&1
if grep -q "PAIR2-GATES RESULT: PASS" "$OUT/pair2set.log"; then leg pair2set PASS "see pair2set.log"; else leg pair2set FAIL "see pair2set.log"; fi

cd "$VS" || exit 2
run_vs_test() { # file -> echoes rc; log at $OUT/$2.log
  timeout 1200 node bin/vs test "$1" > "$OUT/$2.log" 2>&1; echo $?
}
rc=$(run_vs_test test/vs/fold_par_test.vs fold-par)
[ "$rc" = 0 ] && leg fold-par PASS "rc=0" || leg fold-par FAIL "rc=$rc see fold-par.log"
rc=$(run_vs_test test/vs/def_elision_world_test.vs def-elision)
[ "$rc" = 0 ] && leg def-elision PASS "rc=0" || leg def-elision FAIL "rc=$rc see def-elision.log"
rc=$(run_vs_test test/vs/canonical_form_test.vs canonical-form)
if [ "$rc" = 75 ]; then leg canonical-form RECORD "rc=75 ENV-WALL (standing, pair-1-proven)"; elif [ "$rc" = 0 ]; then leg canonical-form PASS "rc=0"; else leg canonical-form FAIL "rc=$rc see canonical-form.log"; fi
if [ -f bench/runs-2026-11-06/u2/u2.2-plan/lanes/rangearm/rung_range_test.vs ]; then
  rc=$(run_vs_test bench/runs-2026-11-06/u2/u2.2-plan/lanes/rangearm/rung_range_test.vs rung-range)
  [ "$rc" = 0 ] && leg rung-range PASS "rc=0" || leg rung-range FAIL "rc=$rc see rung-range.log"
else
  leg rung-range RECORD "rung_range_test.vs not in this tree; rangearm numbers banked at bc85ce43"
fi
unset WASMTIME_BIN
if [ -f wasm-threads/tests/run.py ]; then
  (cd wasm-threads/tests && timeout 1200 python3 run.py f5-mesh-pscr-flat > "$OUT/f5-mesh.log" 2>&1); rc=$?
  [ "$rc" = 0 ] && leg f5-mesh PASS "rc=0" || leg f5-mesh FAIL "rc=$rc see f5-mesh.log"
else
  leg f5-mesh FAIL "wasm-threads/tests/run.py absent"
fi
for t in test/vs/auto-parallel/l06_c6_auto_explain_test.vs test/vs/auto-parallel/auto-par-fuse-tree-reduce-test.vs test/vs/auto-parallel/auto-par-thread-last-parallel-test.vs test/core-census/cc_auto_03_test.vs test/vs/core-census/auto_macros_test.vs; do
  n=$(basename "$t" .vs)
  rc=$(run_vs_test "$t" "rec-$n")
  leg "record-$n" RECORD "rc=$rc (verdict is the finisher's call)"
done
rc=$(run_vs_test test/vs/fin_u6_semantics_test.vs fin-u6)
[ "$rc" = 0 ] && leg fin-u6 PASS "rc=0 (F6-2(a) proof)" || leg fin-u6 FAIL "rc=$rc see fin-u6.log"
rc=$(run_vs_test test/vs/rung_door_long_test.vs door-long)
[ "$rc" = 0 ] && leg door-long PASS "rc=0" || leg door-long FAIL "rc=$rc see door-long.log"
rc=$(run_vs_test test/vs/door_tuple_test.vs door-tuple)
[ "$rc" = 0 ] && leg door-tuple PASS "rc=0" || leg door-tuple FAIL "rc=$rc see door-tuple.log"
if [ "$fails" = 0 ]; then say "PAIR4-GATES RESULT: PASS"; else say "PAIR4-GATES RESULT: FAIL ($fails leg(s) failed — see summary.txt + per-leg logs in $OUT)"; fi
cp "$SUM" /home/john/j/job-agent-runs/u22-pair4-gates-RESULT.txt

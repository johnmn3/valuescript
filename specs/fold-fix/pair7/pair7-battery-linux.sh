#!/usr/bin/env bash
# pair7-battery-linux.sh — the pair-7 consumer battery (section 10 of pair7-delta-linux.sh), split out 2026-11-15 so a
# battery can be resumed on a landed pair WITHOUT rebuilding it. Sourced by the driver (BATTERY_SOURCED=1), or run alone:
#   PAIR7_W=/workspace/jobs/vol/1brc/w6k [BATTERY_SKIP="fold_par-original fold_site ..."] bash pair7-battery-linux.sh
# Standalone it asserts the banked pair ($D/pair7) is the one installed in the tree and prints the verdict.
# Fixes vs the in-driver section (box 2026-11-15): the ladder/edge/dt/idiom/loopcall rows were handed the REPO root
# ($T) where pair7-ladder.sh wants the vs dir (./bin/vs, src/vs/kernel/wasm, term/, wasm-threads/) -> rc=127
# "build-or-cfast failed"; base-tree likewise -> base-tree/vs. fails_of counted '^FAIL' only, missing '^ERROR' rows.
# hint m1/h2 probe paths were relative to vs/ but live under the repo's specs/.
if [ -z "${BATTERY_SOURCED:-}" ]; then
  set -uo pipefail
  W=${PAIR7_W:-/workspace/jobs/vol/1brc/w6k}; D=${PAIR7_D:-$W/pair7-delta}; T=$W/tree; V=$T/vs; K=$V/src/vs/kernel/wasm; S7=$T/specs/fold-fix/pair7
  PAIR7_BASE=${PAIR7_BASE:-6k}; LEASH_TEST=900
  PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
  export TMPDIR="$D/tmp" PAIR7_BENCH="$D/bench" VS_PROCEDURE_STALE_OK=1
  say() { echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" | tee -a "$D/logs/driver.log"; }
  die() { say "FAIL $*"; echo "PAIR7-VERDICT: FAILED - $*"; exit 1; }
  sha() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
  for f in $PAIR_FILES kernel.wasm runtime.wasm; do [ "$(sha "$K/$f")" = "$(sha "$D/pair7/$f")" ] || die "tree's $f is not the banked pair 7's"; done
  NEWB=$(sha "$D/pair7/valuescript.wasm"); NEWC=$(sha "$D/pair7/valuescript-core.wasm"); C_KERNEL=$(sha "$D/pair7/kernel.wasm")
  say "BATTERY (standalone resume) on banked pair 7: builder ${NEWB:0:16} core ${NEWC:0:16} kernel ${C_KERNEL:0:16}; skip: ${BATTERY_SKIP:-none}"
fi
# no errexit in the battery, sourced or standalone: each consumer row records its own rc (a designed trip is a
# row, never the end of the census)
set +e
want() { case " ${BATTERY_SKIP:-} " in *" $1 "*) say "CONSUMER $1: (skipped: done in an earlier pass on this pair)"; return 1;; esac; return 0; }
ladder_want() { want ladder; }
# ── 10. consumer battery on the landed pair (one CONSUMER line per consumer) ─
B=$D/bench; LAD=$S7/pair7-ladder.sh; PR=$T/specs/fold-fix/probes
export PATH="$T/node_modules/.bin:$PATH"
export VL_RUN_CAP=600 VL_COMPILE_CAP=900
CPASS=0; CTOTAL=0
cline() { CTOTAL=$((CTOTAL+1)); [ "$2" = 0 ] && CPASS=$((CPASS+1)); say "CONSUMER $1: $3"; }
ns_of() { echo "$1" | grep -o 'ns/row=[0-9]*' | head -1 | cut -d= -f2; }
hash_of() { echo "$1" | grep -o 'hash=[0-9a-f]*' | head -1 | cut -d= -f2; }
fails_of() { grep -acE '^(FAIL|ERROR)' "$1" 2>/dev/null || true; }
sumline_of() { grep -a 'passed' "$1" 2>/dev/null | tail -1 | cut -c1-120; }
run_tree_test() { TLOG=$D/logs/consumer-test-$1.log
  ( cd "$V" && VS_TEST_TIMEOUT=900 timeout $LEASH_TEST ./bin/vs run "test/vs/$1" ) > "$TLOG" 2>&1; TRC=$?
  TFAILS=$(fails_of "$TLOG"); TSUM=$(sumline_of "$TLOG"); }
run_orig_test() { mkdir -p "$D/rewritten-tests"; TLOG=$D/logs/consumer-orig-$2.log
  [ -f "$D/orig-tests/$2" ] || { say "run_orig_test: NO $D/orig-tests/$2 (the pair driver saves it pre-splice) - row not run"; TRC=99; TFAILS=missing; TSUM="orig test missing"; return; }
  cp -a "$V/test/vs/$2" "$D/rewritten-tests/$2"; cp -a "$D/orig-tests/$2" "$V/test/vs/$2"
  ( cd "$V" && VS_TEST_TIMEOUT=900 timeout $LEASH_TEST ./bin/vs run "test/vs/$2" ) > "$TLOG" 2>&1; TRC=$?
  cp -a "$D/rewritten-tests/$2" "$V/test/vs/$2"
  TFAILS=$(fails_of "$TLOG"); TSUM=$(sumline_of "$TLOG"); }
# FIXED INPUTS (box 2026-11-15): generate.js is unseeded, so a regenerated v500k/m5 is a different dataset and every
# hash differs from the last measurement. PAIR7_INPUTS (a dir holding v500k.txt + m5.txt) pins the inputs; the
# input shas are printed so every comparison names its file.
mkdir -p "$B" "$D/logs" "$TMPDIR" 2>/dev/null   # standalone runs on a fresh pair dir have no bench/ yet (pair 10c 11:13 PM ENOENT)
if [ -n "${PAIR7_INPUTS:-}" ]; then for d in v500k m5; do cmp -s "$PAIR7_INPUTS/$d.txt" "$B/$d.txt" 2>/dev/null || cp "$PAIR7_INPUTS/$d.txt" "$B/$d.txt" || die "copy pinned input $d"; done; fi
if [ ! -f "$B/v500k.txt" ]; then ( cd "$V" && node bench/1brc/generate.js --rows 500000 --output "$B/v500k.txt" ) > "$D/logs/gen-v500k.log" 2>&1 || die "generate v500k failed"; fi
if [ ! -f "$B/m5.txt" ]; then ( cd "$V" && node bench/1brc/generate.js --rows 5000000 --output "$B/m5.txt" ) > "$D/logs/gen-m5.log" 2>&1 || die "generate m5 failed"; fi
if [ ! -x "$B/cfast" ]; then if command -v cc >/dev/null 2>&1; then cc -O3 -o "$B/cfast" "$V/bench/1brc/cfast.c" 2> "$D/logs/cfast-build.log" || say "cfast build failed (see logs/cfast-build.log)"; else say "cc absent — cfast refs unavailable"; fi; fi
say "bench inputs: v500k $(sha256sum "$B/v500k.txt" 2>/dev/null | cut -c1-16) m5 $(sha256sum "$B/m5.txt" 2>/dev/null | cut -c1-16)"
ladder_want && { ok=0; detail=""
  bash "$LAD" build van7 "$V" "$PR/vanilla_main.vs" > "$D/logs/consumer-ladder-build7.log" 2>&1 || ok=1
  [ -d "$D/base-tree/vs" ] || say "ladder: NO BASELINE $D/base-tree/vs (the pair driver makes it; a standalone pair dir needs a real copy)"
  bash "$LAD" build van6 "$D/base-tree/vs" "$PR/vanilla_main.vs" > "$D/logs/consumer-ladder-build6.log" 2>&1 || ok=1
  if [ $ok = 0 ] && [ -x "$B/cfast" ]; then
    for d in v500k m5; do
      ref=$(bash "$LAD" ref "$B/$d.txt" 1); rh=$(hash_of "$ref")
      for w in 1 4; do
        r6=$(bash "$LAD" run van6 "$D/base-tree/vs" "$B/$d.txt" $w 250000 phases); r7=$(bash "$LAD" run van7 "$V" "$B/$d.txt" $w 250000 phases)
        # a row with rc != 0, empty output (the empty-input hash e3b0c442…) or a RUN-TRIP is a FAILED row, never a timing
        rowv(){ case "$1" in *" rc=0 "*) case "$(hash_of "$1")" in e3b0c44298fc1c14|"") echo FAILED-EMPTY;; *) echo "$(ns_of "$1")ns";; esac;; *) echo "FAILED($(echo "$1" | grep -o 'rc=[0-9]*'))";; esac; }
        detail="$detail $d/${w}w: pair7 $(rowv "$r7") pair6 $(rowv "$r6")"
        [ "$(hash_of "$r7")" = "$rh" ] || { ok=1; detail="$detail HASH-MISMATCH(pair7 vs cfast $rh)"; }
        [ "$(hash_of "$r6")" = "$rh" ] || detail="$detail NOTE(pair6 hash != cfast)"
      done
    done
  else ok=1; detail=" build-or-cfast failed (logs/consumer-ladder-build*.log)"; fi
  cline ladder $ok "vanilla$detail"; }
want fold_par-original && { run_orig_test x fold_par_test.vs;        [ "$TFAILS" = 6 ] && ok=0 || ok=1; cline fold_par-original $ok "rc=$TRC fails=$TFAILS (expect 6: the five with-redefs rows + s2 counter) | $TSUM"; }
want fold_par-rewrites && { run_tree_test fold_par_test.vs;          [ $TRC = 0 ] && [ "$TFAILS" = 0 ] && ok=0 || ok=1; cline fold_par-rewrites $ok "rc=$TRC fails=$TFAILS (expect 67/67) | $TSUM"; }
want fold_site && { run_tree_test fold_site_test.vs;         [ $TRC = 0 ] && [ "$TFAILS" = 0 ] && ok=0 || ok=1; cline fold_site $ok "rc=$TRC fails=$TFAILS (expect 30/30) | $TSUM"; }
want agg_splice_barrier-original && { run_orig_test x agg_splice_barrier_test.vs; [ "$TFAILS" = 1 ] && ok=0 || ok=1; cline agg_splice_barrier-original $ok "rc=$TRC fails=$TFAILS (expect 1: the {:tag long} row VS shares with real Clojure) | $TSUM"; }
want agg_splice_barrier-p4 && { run_tree_test agg_splice_barrier_test.vs;   [ $TRC = 0 ] && [ "$TFAILS" = 0 ] && ok=0 || ok=1; cline agg_splice_barrier-p4 $ok "rc=$TRC fails=$TFAILS (expect 27/27) | $TSUM"; }
{ ( cd "$V" && timeout 300 ./bin/vs run "$S7/fragments/defects/pscr_cce_probe.vs" ) > "$D/logs/consumer-pscr-probe.log" 2>&1; prc=$?
  # The probe's answer is FIXED by CLOSEOUT-3B.md (probe A): the seven behaviour forms answer OK, then the OLD-surface
  # 4-arg (vs.ThreadUnsafePscr/open! ...) stops it: RUN-TRIP form 106 at the unserved arity, rc=1 BY DESIGN. The row
  # read rc=0, which this probe can never give; it now checks the documented census.
  pok=$(grep -ac '"FORM" .* "OK"' "$D/logs/consumer-pscr-probe.log" || true)
  pstop=$(grep -ac 'RUN-TRIP form 106 vs.ThreadUnsafePscr/open!' "$D/logs/consumer-pscr-probe.log" || true)
  cline pscr_cce_probe $([ "$pok" = 7 ] && [ "$pstop" = 1 ] && echo 0 || echo 1) "rc=$prc FORM-OK=$pok (expect 7) stop-at-106=$pstop (expect 1: CLOSEOUT-3B probe A)"; }
run_tree_test pscr_agg_test.vs;          [ $TRC = 0 ] && [ "$TFAILS" = 0 ] && ok=0 || ok=1; cline pscr_agg-removals $ok "rc=$TRC fails=$TFAILS (collision deftest removed; traps row on the new surface) | $TSUM"
run_tree_test split_lines_contract_test.vs; [ $TRC = 0 ] && [ "$TFAILS" = 0 ] && ok=0 || ok=1; cline split_lines_contract $ok "rc=$TRC fails=$TFAILS (expect 92/0) | $TSUM"
run_tree_test file_range_test.vs;        [ $TRC = 0 ] && [ "$TFAILS" = 0 ] && ok=0 || ok=1; cline file_range $ok "rows 1-13 (w7-1..w7-13 deftests) rc=$TRC fails=$TFAILS | $TSUM"
# row 14 by name: the VS_F6_FWD=why env row (Landing E's design §9) — the forward-count
# measurement owed since Landing E; the count is reported verbatim on this line.
{ ( cd "$V" && VS_F6_FWD=why VS_TEST_TIMEOUT=900 timeout $LEASH_TEST ./bin/vs run "test/vs/file_range_test.vs" ) > "$D/logs/consumer-file-range-row14.log" 2>&1; frc=$?
  fwd=$(grep -ac 'FWD' "$D/logs/consumer-file-range-row14.log" || true); ff=$(fails_of "$D/logs/consumer-file-range-row14.log")
  ok=1; [ $frc = 0 ] && [ "$ff" = 0 ] && [ "${fwd:-0}" -ge 1 ] && ok=0
  cline file_range_row14 $ok "row 14 forward-count (VS_F6_FWD=why): FWD lines=$fwd rc=$frc fails=$ff | $(grep -a 'FWD' "$D/logs/consumer-file-range-row14.log" | head -1 | cut -c1-160)"; }
# D2SEMI's owed pair-level confirmation (its STATUS): the semi rewrite takes the
# byte-window suite from 114/126 to 126/126, the corpus deftest to 34/34.
run_tree_test bytewin_d_test.vs;         [ $TRC = 0 ] && [ "$TFAILS" = 0 ] && ok=0 || ok=1; cline bytewin_d $ok "rc=$TRC fails=$TFAILS (expect corpus 34/34, suite 126/126; was 114/126 on the carried expectation) | $TSUM"
{ ok=1; p1=0; p4=0
  python3 "$S7/fragments/edge/make_edge_fixtures.py" "$B/edge" > "$D/logs/consumer-edge-fixtures.log" 2>&1
  sed "s#/home/user/build/bench/edge/#$B/edge/#g" "$PR/edge_probe.vs" > "$B/edge_probe_box.vs"
  if bash "$LAD" build edge7 "$V" "$B/edge_probe_box.vs" > "$D/logs/consumer-edge-build.log" 2>&1; then
    bash "$LAD" run edge7 "$V" "$B/v500k.txt" 1 > /dev/null 2>&1; bash "$LAD" run edge7 "$V" "$B/v500k.txt" 4 > /dev/null 2>&1
    p1=$(grep -ac '^PASS' "$B/runs/edge7-v500k-1w.out" 2>/dev/null || true); p4=$(grep -ac '^PASS' "$B/runs/edge7-v500k-4w.out" 2>/dev/null || true)
    [ "$p1" = 64 ] && [ "$p4" = 64 ] && ok=0
  fi
  cline edge_probe $ok "pass 1w=$p1 4w=$p4 (expect 64/64) | $(grep -a '^EDGE' "$B/runs/edge7-v500k-1w.out" 2>/dev/null | head -1 | cut -c1-120)"; }
{ ok=1; dtl=""
  if bash "$LAD" build dt7 "$V" "$PR/dt_probe.vs" > "$D/logs/consumer-dt-build.log" 2>&1; then
    bash "$LAD" run dt7 "$V" "$B/v500k.txt" 1 > /dev/null 2>&1
    dtl=$(grep -a '^DT ' "$B/runs/dt7-v500k-1w.out" 2>/dev/null | tr '\n' ' ' | cut -c1-220)
    # SLURPEAGER: the W7 machinery is still reached (fd, stamp, file-range-of) but slurp answers TEXT and split-lines
    # a vector; PAIR7_SLURPEAGER=0 keeps the old (deferred, FileRange) expectation.
    if [ "${PAIR7_SLURPEAGER:-0}" = 1 ]; then
      echo "$dtl" | grep -q 'file-range-of nil? false' && echo "$dtl" | grep -q 'deferred? false string? true' && echo "$dtl" | grep -q 'vector? true' && ok=0
    else
      echo "$dtl" | grep -q 'deferred? true' && echo "$dtl" | grep -q 'string? false' && ok=0
    fi
  fi
  cline dt_probe $ok "$dtl"; }
{ ( cd "$V" && timeout 300 ./bin/vs run "$T/specs/fold-fix/probes/hint/m1.vs" ) > "$D/logs/consumer-hint-m1.log" 2>&1; m1rc=$?
  ( cd "$V" && timeout 300 ./bin/vs run "$S7/probes/m7_spell.vs" ) > "$D/logs/consumer-hint-m7.log" 2>&1; m7rc=$?
  spell=$(grep -a 'M7 xf-spell' "$D/logs/consumer-hint-m7.log" | head -1 | cut -c1-140)
  units=$(grep -a 'M7 chained' "$D/logs/consumer-hint-m7.log" | tr '\n' ' ' | cut -c1-200)
  ok=1; [ $m7rc = 0 ] && grep -aq 'M7 DONE' "$D/logs/consumer-hint-m7.log" && ! echo "$spell" | grep -q 'refuse' && ok=0
  cline hint_census $ok "m1 rc=$m1rc | $spell | $units"; }
{ ( cd "$V" && timeout 300 ./bin/vs run "$T/specs/fold-fix/probes/hint/h2.vs" ) > "$D/logs/consumer-hint-h2.log" 2>&1; hrc=$?
  cline hint_h2 $([ $hrc = 0 ] && echo 0 || echo 1) "rc=$hrc | $(grep -a '^H2' "$D/logs/consumer-hint-h2.log" | tr '\n' ' ' | cut -c1-220)"; }
{ ( cd "$V" && timeout 300 ./bin/vs run "$S7/probes/h4_hints.vs" ) > "$D/logs/consumer-hint-h4.log" 2>&1; hrc=$?
  ok=1; [ $hrc = 0 ] && grep -aq 'H4 DONE' "$D/logs/consumer-hint-h4.log" && ok=0
  cline hint_h4 $ok "rc=$hrc | $(grep -a '^H4 r' "$D/logs/consumer-hint-h4.log" | tr '\n' ' ' | cut -c1-300)"; }
{ ok=1; idl=""
  # REFERENCE (parent 11:24 PM ET): cfast stays the reference. idiomatic_1brc_fold.vs sorts by station NAME (sort-by first,
  # Java/Clojure order: "Porto" < "Porto Alegre"); cfast and vanilla sort the formatted ENTRY strings ("Porto Alegre=" <
  # "Porto="). So the idiomatic answer is compared with cfast's answer re-sorted by name; both hashed over the {...} line
  # (idiomatic prints its stations count inside a timing line, not as a 'stations=' line). Neither bench nor cfast changes.
  brace_hash() { grep -aE '^\{' "$1" 2>/dev/null | shasum -a 256 | cut -c1-16; }
  name_sorted_ref() { python3 - "$1" <<'PYX' | shasum -a 256 | cut -c1-16
import re, sys
line = next((l.rstrip('\n') for l in open(sys.argv[1], encoding='utf-8', errors='surrogateescape') if l.startswith('{')), '')
ents = re.findall(r'(.*?)=(-?[0-9.]+/-?[0-9.]+/-?[0-9.]+)(?:, |\}$)', line[1:])
print('{' + ', '.join(f'{n}={v}' for n, v in sorted(ents, key=lambda e: e[0])) + '}')
PYX
  }
  if bash "$LAD" build idio7 "$V" "$V/bench/1brc/idiomatic_1brc_fold.vs" > "$D/logs/consumer-idio-build.log" 2>&1; then
    bash "$LAD" ref "$B/v500k.txt" 1 > "$D/logs/consumer-idio-ref.log" 2>&1   # the cfast answer for THIS input (no ladder dependency)
    i1=$(bash "$LAD" run idio7 "$V" "$B/v500k.txt" 1); i4=$(bash "$LAD" run idio7 "$V" "$B/v500k.txt" 4)
    rh=$(name_sorted_ref "$B/runs/cfast-v500k-1w.out"); h1=$(brace_hash "$B/runs/idio7-v500k-1w.out"); h4=$(brace_hash "$B/runs/idio7-v500k-4w.out")
    idl="500k 1w $(ns_of "$i1")ns 4w $(ns_of "$i4")ns name-sorted hash 1w $h1 4w $h4 (cfast name-sorted $rh; cfast as printed $(hash_of "$(grep -a 'ROW cfast' "$D/logs/consumer-idio-ref.log" | tail -1)"))"
    [ -n "$rh" ] && [ "$h1" = "$rh" ] && [ "$h4" = "$rh" ] && ok=0
  fi
  cline idiomatic_fold $ok "$idl"; }
{ ok=1; lcs=""; why=""; od=""
  if bash "$LAD" build lc7 "$V" "$S7/probes/probe_loopcall.vs" > "$D/logs/consumer-lc-build.log" 2>&1; then
    bash "$LAD" run lc7 "$V" "$B/v500k.txt" 1 > /dev/null 2>&1
    lcs=$(grep -a '^LC ' "$B/runs/lc7-v500k-1w.out" 2>/dev/null | tr '\n' ' ' | cut -c1-300)
    echo "$lcs" | grep -q 'b==c true' && echo "$lcs" | grep -q 'b==d true' && echo "$lcs" | grep -q 'a==-b true' && ok=0
    VS_RUNG=why bash "$LAD" build lc7why "$V" "$S7/probes/probe_loopcall.vs" > /dev/null 2>&1
    why=$(grep -ai 'rung' "$B/runs/build-lc7why.log" 2>/dev/null | head -2 | tr '\n' ' ' | cut -c1-200)
    if command -v wasm-objdump >/dev/null 2>&1; then
      od="num-sub imports=$(wasm-objdump -x "$B/bin/lc7.wasm" 2>/dev/null | grep -c 'num-sub') i64.sub=$(wasm-objdump -d "$B/bin/lc7.wasm" 2>/dev/null | grep -c 'i64.sub')"
    else od="wasm-objdump absent"; fi
  fi
  cline loopcall $ok "$lcs | WHY: $why | objdump: $od"; }
{ ( cd "$T" && VS_F5=0 VS_COMPILE_CACHE=0 timeout 600 ./vs/bin/vs compile "$PR/vanilla_main.vs" -o "$B/bin/van-f5off.wasm" ) > "$D/logs/consumer-f5off.log" 2>&1; frc=$?
  cline vs_f5_off $([ $frc = 0 ] && echo 0 || echo 1) "VS_F5=0 vanilla compile rc=$frc"; }
run_tree_test fold_fusion_test.vs;       [ $TRC = 0 ] && [ "$TFAILS" = 0 ] && ok=0 || ok=1; cline fold_fusion $ok "rc=$TRC fails=$TFAILS | $TSUM"
run_tree_test comp_transducers_test.vs;  [ $TRC = 0 ] && [ "$TFAILS" = 0 ] && ok=0 || ok=1; cline comp_transducers $ok "rc=$TRC fails=$TFAILS | $TSUM"
run_tree_test canonical_form_test.vs;    [ $TRC = 0 ] && [ "$TFAILS" = 0 ] && ok=0 || ok=1; cline canonical_form $ok "rc=$TRC fails=$TFAILS | $TSUM"

# CTIME v4: the RUN-CHECK (banked wasms, vs-mesh). Compile-time rows are the
# ctime4 results already on the branch; this is the line they left open.
# Linux: run the Linux original directly (run-ctime-v4.sh is the macOS wrapper). It clones into
# $CTIME_WORK/repo unless present. It gets its OWN copy of the base tree, never a link to it: run-ctime5.sh installs
# pair 6 (pair6/tree + pair6/pair) into $CTIME_WORK/repo, and through the old symlink that overwrote base-tree's
# lineage pair (6K -> pair 6) at every battery's end (found 2026-11-15 5:30 PM ET: the 4:51 PM ET 6K bars ran pair 6).
{ mkdir -p "$D/ctime"; [ -L "$D/ctime/repo" ] && rm -f "$D/ctime/repo"; [ -d "$D/ctime/repo" ] || cp -a "$D/base-tree" "$D/ctime/repo"; CTIME_WORK="$D/ctime" CTIME_RESULTS="$D/ctime/results5" bash "$T/specs/fold-fix/ctime/ctime4/run-ctime5.sh" > "$D/logs/consumer-ctime-v4.log" 2>&1; crc=$?
  grep -q "RUN-CHECK PASS" "$D/ctime/results5/SUMMARY.txt" 2>/dev/null || crc=1
  cline ctime-v4 $([ $crc = 0 ] && echo 0 || echo 1) "rc=$crc | $(grep -a 'RUN-CHECK' "$D/logs/consumer-ctime-v4.log" "$D/ctime/results5/SUMMARY.txt" 2>/dev/null | tail -1 | cut -c1-200)"; }
# DOOR §5 second pass only when the fragment was applied.
if [ "$(cat "$D/door-status.txt" 2>/dev/null)" = present ]; then
  { ( cd "$V" && VS_DOOR_CLS=1 VS_F6_FWD=why timeout $LEASH_TEST ./bin/vs run "$S7/probes/fwd_why.vs" ) > "$D/logs/consumer-door-pass2.log" 2>&1; drc=$?
    cens=$(grep -ac '^CENSUS-' "$D/logs/consumer-door-pass2.log" || true)
    cline door-second-pass $([ $drc = 0 ] && [ "${cens:-0}" -ge 1 ] && echo 0 || echo 1) "rc=$drc CENSUS lines=$cens"; }
else
  cline door 1 "DOOR-ABSENT: no fragments/door in this stage (hatch lanes/DOOR was not in the handoff push). §5 second pass not run. Splice not invented."
fi

# ── W12 dev image: separately gated. Off unless PAIR7_W12_DEVIMG=1. ────────
# Does not run inside the pair-7 link. The roster row above is the source
# splice; this section unpacks specs/fold-fix/w12-devimg and runs run-local.sh.
if [ "${PAIR7_W12_DEVIMG:-}" = 1 ]; then
  say "W12 dev image: gate open. Unpacking specs/fold-fix/w12-devimg."
  PKG=$HOME/workspace/1brc-pickup
  mkdir -p "$PKG"
  cat "$T/specs/fold-fix/w12-devimg/parts/part-"* > "$D/w12-devimg.tar.gz"
  tar -xzf "$D/w12-devimg.tar.gz" -C "$PKG"
  got=$(sha "$PKG/impl-tests/vs/src/vs/core.vs" | cut -c1-16)
  [ "$got" = "4cd60f90edbc1279" ] || die "W12 package core.vs is $got, want 4cd60f90edbc1279"
  fc=$(grep -c fold-cache "$PKG/impl-tests/vs/src/vs/core.vs")
  [ "$fc" = 10 ] || die "W12 package fold-cache count is $fc, want 10"
  say "W12 identity holds. Starting run-local.sh (this is the long pole; it is not the pair-7 link)."
  step w12-run-local 20000 bash "$PKG/impl-tests/run-local.sh"
  cline w12-devimg 0 "run-local.sh rc=0 | $(grep -a 'dev image:' "$PKG/impl-tests/local-devimg/link.log" 2>/dev/null | tail -1 | cut -c1-160)"
else
  say "W12 dev image: gated off. Set PAIR7_W12_DEVIMG=1 to unpack w12-devimg and run run-local.sh."
  cline w12-devimg 1 "gated off (PAIR7_W12_DEVIMG unset). core_vars roster row is spliced; it is not in this link's kernel template. Do not treat a silent program_runtime re-encode as progress."
fi


if [ -z "${BATTERY_SOURCED:-}" ]; then
  say "CONSUMERS (this pass): $CPASS/$CTOTAL pass"
  echo "PAIR7-BATTERY-VERDICT: builder $NEWB core $NEWC kernel ${C_KERNEL:0:16} | consumers this pass $CPASS/$CTOTAL | skipped: ${BATTERY_SKIP:-none}"
fi

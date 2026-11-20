#!/usr/bin/env bash
# pair9-delta-linux.sh — pair 9 (2026-11-15): pair7-delta-linux.sh with the race lane's ROW v2 + DEFER in place of
# ROW v1 / SLURP / LITERAL / S2ALLSITES; base 6K (kernel b8e2bf4c); FRRANGE off. Run with PAIR7_BASE=6k PAIR7_FRRANGE=0.
# pair7-delta-linux.sh — derived mechanically from pair7-delta-mac.sh for the Grok Bot box
# (Linux x86_64, 8 cores): shims dropped, load1 from /proc/loadavg, W=${PAIR7_W:-/workspace/1brc/w}.
# pair7-delta-mac.sh — BUILD pair 7 on John's Mac as a DELTA on the finished pair-6
# repro run. NOT a from-scratch build: W (default ~/1brc-jobs/repro-pair6-mac) already
# holds the repro run's state — the fermi-branch clone in tree/ (pair-6 sources,
# committed locally there by the repro run), pair-6 records in records/ and installed
# at tree/vs/records, pair 6 landed in link/land, warm tool cache in link/tools.
# This script: pulls specs/fold-fix/pair7/ into that tree, splices the batch onto the
# pair-6 sources, mints exactly the changed files with pair 6 as the lineage builder,
# links, lands into NEW dirs (link7/ — the repro run's link/land stays untouched),
# and runs the consumer battery. Helpers (say/sha/run_leashed/step/shims) are copied
# verbatim from repro-pair6-mac.sh. Run it from a copy OUTSIDE the tree (the staging
# pull refreshes the in-tree copy):  cp <tree>/specs/fold-fix/pair7/pair7-delta-mac.sh
# ~/pair7-delta-run.sh && bash ~/pair7-delta-run.sh
#
# THE BATCH (ride order; each applier anchor-checked + idempotent, hashes printed):
#   ROW       fragments/row/apply_row.py           analyzer.vs
#   HINTS     fragments/hints/apply_hints.py       macros.vs + analyzer.vs
#   SLURP     fragments/slurp/apply_slurp_fix.py   analyzer.vs (required fragment)
#   LITERAL   the same applier with --literal      analyzer.vs (after SLURP)
#   LOOPCALL  fragments/loopcall/apply_loopcall.py jit_wasm.vs + wasm/backend.vs
#   DEFECTS   fragments/defects/apply_defects.py   test files only (no mint)
#   D2SEMI    fragments/d2semi/apply_d2semi_fix.py bytewin_d_test.vs only
#   PSCRFIX   fragments/pscrfix/apply_pscr_rewrite.py  AFTER DEFECTS (the NEW_TRAPS
#                                                 assertion hard-traps the process)
#   CTIME     fragments/ctime/apply_fix.py         scripts/vs-wasm-leg (not minted)
#   (mint of macros, analyzer, jit_wasm, backend — records check stale 0)
#   SCAN      fragments/scan/apply_scan_fix.py     AFTER the mint check, then that
#                                                 port's re-encode. The check hashes
#                                                 program_runtime.vs whole.
#   W12       w12/apply_roster.py                  AFTER the mint check. core_vars.vs
#                                                 is the vars roster source and is
#                                                 never minted; the row waits for
#                                                 the vars bake.
#   DOOR      fragments/door/apply_door.py         ONLY if that file is in the stage.
#                                                 It is not in the handoff push
#                                                 (JOINS.md: hatch lanes/DOOR).
#                                                 The §5 second compile is skipped
#                                                 with a loud DOOR-ABSENT line.
#                                                 The splice is not invented.
# MINT: the standard per-form mint (procedure.md §1 step 3) — session started from the
# pair-6 pair (installed from link/land first), mint-records --into-existing --serial
# over exactly the changed corpus files in records.py CORPUS_ORDER (macros, analyzer,
# jit_wasm, wasm/backend), seeded from the repro run's records/. Expected output: the
# four units' records rewritten; the records check after reads "stale 0 · doubled 0".
# core.vs / wasm/encode.vs / core_vars / kernel ports are census-asserted unchanged.
# ── PAIR 10 (box 2026-11-15): pair 9v + pair10/apply_core10.py (core.vs: vs-first/vs-seq hamt by index, str fast
# paths; core.vs JOINS the mint, scoped — never core_vars) + pair10/apply_kernel10.py (program_runtime.vs: pstr1 INT32,
# pcompare short-string leaf path; rides after SCAN, so the SCAN re-encode carries it). FRRANGE stays off.
# ── pair9v (valuescript port, 2026-11-15): pair9-delta-linux.sh re-laid for the johnmn3/valuescript layout.
# The repo root IS the old vs/ dir. The toolchain itself (mint-records, records.py, byform-link/land, ...) finds
# its repo as <toolchain>/../.. and reads <that>/vs/..., so the clone must sit at a real path $W/tree/vs: $T is a
# plain dir holding the clone (vs/) and `specs -> vs/specs`. Git runs in $GITD (= $V); every path handed to git is
# prefixed with $VSP ("" here, "vs/" for atom.broker, where GITD = $T). BR = grok/1brc-fold-fix.
# Everything else (ride order, pins, mint, SCAN re-encode, link, land, battery) is pair 9's, unchanged.
set -uo pipefail
# SNAPSHOT (box 2026-11-15): step 1 checks specs/fold-fix/pair7 out of FETCH_HEAD — over THIS script while bash is
# still reading it (pair 7b died at line 341, 'syntax error', after the link). The driver runs from a private copy.
if [ -z "${PAIR7_SNAPSHOT:-}" ]; then
  snap=$(mktemp "${TMPDIR:-/tmp}/pair7-driver.XXXXXX.sh") && cp "$0" "$snap" && PAIR7_SNAPSHOT=1 exec bash "$snap" "$@"
fi
W=${PAIR7_W:-/workspace/jobs/vol/1brc/wvs}
D=${PAIR7_D:-$W/pair10-delta}
BR=${PAIR7_BR:-grok/1brc-fold-fix}
VSP=${PAIR7_VSP:-}
BYFORM_LEASH=3000; GUARD_PRICE=$((BYFORM_LEASH/2))
LEASH_MINT=3600; LEASH_TEST=900; LEASH_CENSUS=3600; LEASH_REF_EMIT=1800; CENSUS_CHUNK=16
C_KERNEL=2a4912a5e198658c7ba5dc3a2df46c94aee61d07aad856c3a86e163a54373264
MINT_SET="src/vs/macros.vs src/vs/analyzer.vs src/vs/jit_wasm.vs src/vs/wasm/backend.vs"
# FRRANGE (box 2026-11-15, default on): core.vs joins the mint (its FileRange reads become ranged preads) — the
# set stays in records.py CORPUS_ORDER (macros, analyzer, core, jit_wasm, backend); core.vs leaves the unchanged census.
PAIR7_FRRANGE=${PAIR7_FRRANGE:-1}
UNCHANGED_CORE="src/vs/core.vs"
# PAIR 10: core.vs is minted (apply_core10)
PAIR10_CORE=1
if [ "$PAIR7_FRRANGE" = 1 ]; then
  MINT_SET="src/vs/macros.vs src/vs/analyzer.vs src/vs/core.vs src/vs/jit_wasm.vs src/vs/wasm/backend.vs"; UNCHANGED_CORE=""
fi
if [ "$PAIR10_CORE" = 1 ]; then
  MINT_SET="src/vs/macros.vs src/vs/analyzer.vs src/vs/core.vs src/vs/jit_wasm.vs src/vs/wasm/backend.vs"; UNCHANGED_CORE=""
fi
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
mkdir -p "$D/logs" "$D/stamps" "$D/tmp" "$D/bench"
export VS_PROCEDURE_STALE_OK=1
export TMPDIR="$D/tmp"
export PAIR7_BENCH="$D/bench"
say() { echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" | tee -a "$D/logs/driver.log"; }
die() { say "FAIL $*"; echo "PAIR7-VERDICT: FAILED - $*"; exit 1; }
sha() { shasum -a 256 "$1" 2>/dev/null | cut -d' ' -f1; }
# PAIR7_BASE=6k: the delta base is PAIR 6K (repro-pair6k-linux.sh): pair-6 sources + TALLYFIX, landed over the
# kernel rebuilt from them. Every pin is pair 6's MANIFEST except tally.vs (TALLYFIX) and the lineage pair/kernel
# (the 6K land and its kernel, read from $W).
PAIR7_BASE=${PAIR7_BASE:-6}
TALLY_6K=827fe7eb0efeeea81308dcb2ff78f7a6d257b03935d0f66fcd8c2ec7ac2206d7
pin() { if [ "$PAIR7_BASE" = 6k ] && [ "$1" = src/vs/kernel/wasm/tally.vs ]; then echo "$TALLY_6K"; else grep -F "./tree/vs/$1" "$P6/MANIFEST.sha256" | cut -d' ' -f1; fi; }
hcat() { printf '%s\n' "$@" | shasum -a 256 | cut -d' ' -f1; }
recagg() { python3 -c 'import os,sys,hashlib
r=sys.argv[1]; hs=[]
for dp,dn,fn in os.walk(r):
  for f in sorted(fn):
    p=os.path.join(dp,f); hs.append(hashlib.sha256(open(p,"rb").read()).hexdigest()+"  "+os.path.relpath(p,r))
print(hashlib.sha256("\n".join(sorted(hs)).encode()).hexdigest())' "$1"; }
run_leashed() { local leash=$1; shift; "$@" & local pid=$! t=0
  while kill -0 $pid 2>/dev/null; do sleep 2; t=$((t+2))
    if [ $t -ge $leash ]; then kill -TERM $pid 2>/dev/null; sleep 5; kill -KILL $pid 2>/dev/null; wait $pid 2>/dev/null; return 124; fi
  done
  wait $pid; return $?; }
step() { local name=$1 leash=$2; shift 2; local log="$D/logs/$name.log" s rc; s=$(date +%s)
  say "STEP $name (leash ${leash}s): $*"; { echo "+ $*"; } > "$log"
  run_leashed "$leash" "$@" 2>&1 | tee -a "$log" | sed -u "s/^/[$name] /"; rc=${PIPESTATUS[0]}
  say "STEP $name rc=$rc wall=$(( $(date +%s) - s ))s (log $log)"
  [ "$rc" = 0 ] || { say "FAILED COMMAND: $*"; exit 1; }; }

# Linux: GNU stat/timeout are native; no shims.

# ── 0. the repro run's state must be the delta base ──────────────────────────
T=$W/tree; V=$T/vs; K=$V/src/vs/kernel/wasm; P6=$T/specs/fold-fix/pair6
GITD=${PAIR7_GITD:-$V}
[ -d "$GITD/.git" ] || die "no repro clone at $GITD (W=$W)"
[ -d "$T/specs/fold-fix" ] || die "valuescript layout: $T/specs must reach the clone's specs (setup-wvs.sh)"
[ -d "$W/records/vs.macros" ] || die "pair-6 records missing at $W/records"
[ -d "$V/records" ] || die "pair-6 records not installed at tree/vs/records"
for f in $PAIR_FILES; do [ -s "$W/link/land/$f" ] || die "pair-6 landed file missing: $W/link/land/$f"; done
[ -f "$P6/MANIFEST.sha256" ] || die "tree lacks specs/fold-fix/pair6/MANIFEST.sha256"
free_k=$(df -k "$HOME" | tail -1 | awk '{print $4}'); [ "${free_k:-0}" -ge 10000000 ] || die "disk: ${free_k}K free in HOME < 10000000K (base-tree copy + records7 + link7)"
for t in python3 node git wasmtime shasum; do command -v $t >/dev/null 2>&1 || die "toolchain: $t not on PATH"; done
say "toolchain: python3 $(python3 --version 2>&1) - node $(node --version) - wasmtime $(wasmtime --version)"
say "delta base: repro tree HEAD $(git -C "$GITD" rev-parse HEAD 2>/dev/null) (pair-6 sources, repro run's local commit)"

# ── 1. pull the pair7 staging from the branch ────────────────────────────────
step git-fetch 600 git -C "$GITD" fetch origin "$BR"
git -C "$GITD" checkout FETCH_HEAD -- specs/fold-fix/pair7 specs/fold-fix/pair9 specs/fold-fix/pair10 || die "checkout specs/fold-fix/pair7 + pair9 from FETCH_HEAD failed"
S7=$T/specs/fold-fix/pair7; S9=$T/specs/fold-fix/pair9; S10=$T/specs/fold-fix/pair10
for f in rowdefer/apply_rowdefer.py rowdefer/analyzer_rowdefer.vs rowdefer/row2_helpers.vs rowdefer/apply_frtest.py; do
  [ -f "$S9/$f" ] || die "pair9 staging incomplete: specs/fold-fix/pair9/$f missing"
done
for f in fragments/row/apply_row.py fragments/hints/apply_hints.py fragments/slurp/apply_slurp_fix.py \
         fragments/slurp/analyzer_java_io_lit.vs \
         fragments/loopcall/apply_loopcall.py fragments/defects/apply_defects.py fragments/defects/pscr_cce_probe.vs \
         fragments/d2semi/apply_d2semi_fix.py fragments/d2semi/bytewin_d_test_semi_fix.vs \
         fragments/slurp/check_slurp_anchors.py \
         fragments/pscrfix/apply_pscr_rewrite.py \
         fragments/ctime/apply_fix.py fragments/scan/apply_scan_fix.py \
         w12/apply_roster.py w12/impl_w12_cache_direct_test.vs \
         run-ctime-v4.sh \
         fragments/s2allsites/apply_s2_allsites.py fragments/slurpeager/apply_slurp_eager.py fragments/frrange/apply_frrange.py fragments/frrange/core_frrange.vs fragments/frrange/repl_core.vs fragments/edge/make_edge_fixtures.py pair7-battery-linux.sh \
         probes/probe_loopcall.vs probes/h4_hints.vs probes/m7_spell.vs pair7-ladder.sh; do
  [ -f "$S7/$f" ] || die "staging incomplete after pull: specs/fold-fix/pair7/$f missing"
done
say "staging pulled: specs/fold-fix/pair7 at FETCH_HEAD $(git -C "$GITD" rev-parse FETCH_HEAD)"

# ── 2. tree must sit at pair-6 source state; install pair 6 as the lineage pair
# A failed mint leaves the splices in the working tree. Put the committed
# pair-6 sources back before the pin check so a re-run starts from the pins.
say "restoring pair-6 source pins before the splice"
# the pins come from the repro run's own source commit (a previous pair-7 run's local commit sits on top of it and
# carries SPLICED sources: restoring from the index then fails the drift check below — 7c, 13:58 ET)
SRC_BASE=${PAIR7_SRC_BASE:-$(git -C "$GITD" log --format=%H --grep='^repro-pair6' -1)}
[ -n "$SRC_BASE" ] || die "no repro-pair6 source commit in $T"
say "pin restore from source commit $SRC_BASE"
git -C "$GITD" checkout "$SRC_BASE" -- \
  ${VSP}src/vs/analyzer.vs ${VSP}src/vs/macros.vs ${VSP}src/vs/jit_wasm.vs ${VSP}src/vs/wasm/backend.vs \
  ${VSP}src/vs/core.vs ${VSP}src/vs/core_vars.vs ${VSP}src/vs/kernel/wasm/program_runtime.vs \
  ${VSP}scripts/vs-wasm-leg \
  ${VSP}test/vs/fold_par_test.vs ${VSP}test/vs/agg_splice_barrier_test.vs \
  ${VSP}test/vs/pscr_agg_test.vs ${VSP}test/vs/bytewin_d_test.vs ${VSP}test/vs/file_range_test.vs \
  || die "could not restore pair-6 source pins"
for f in $MINT_SET src/vs/core.vs src/vs/wasm/encode.vs src/vs/core_vars.vs src/vs/kernel/wasm/atom.vs src/vs/kernel/wasm/boot.vs src/vs/kernel/wasm/eve.vs src/vs/kernel/wasm/program_runtime.vs src/vs/kernel/wasm/runtime.vs src/vs/kernel/wasm/tally.vs src/vs/kernel/wasm/thread_word.vs; do
  [ "$(sha "$V/$f")" = "$(pin "$f")" ] || die "delta base drift: $f is not at its pair-6 pin (the delta applies to pair-6 sources only)"
done
say "delta base verified: compiler sources at pair-6 pins"
for f in $PAIR_FILES; do cp -a "$W/link/land/$f" "$K/" || die "install pair6 $f"; done
if [ "$PAIR7_BASE" = 6k ]; then
  cp -a "$W/pair6k/kernel.wasm" "$W/pair6k/runtime.wasm" "$K/" || die "install pair-6K kernel/runtime"
  C_KERNEL=$(sha "$W/pair6k/kernel.wasm"); P6B=$(sha "$W/pair6k/valuescript.wasm"); P6C=$(sha "$W/pair6k/valuescript-core.wasm")
else
  cp -a "$P6/pair/kernel.wasm" "$P6/pair/runtime.wasm" "$K/" || die "install pair6 kernel/runtime"
  P6B=$(grep -F './pair/valuescript.wasm' "$P6/MANIFEST.sha256" | cut -d' ' -f1); P6C=$(grep -F './pair/valuescript-core.wasm' "$P6/MANIFEST.sha256" | cut -d' ' -f1)
fi
[ "$(sha "$K/valuescript.wasm")" = "$P6B" ] || die "lineage builder is not pair 6's"
[ "$(sha "$K/valuescript-core.wasm")" = "$P6C" ] || die "lineage core is not pair 6's"
[ "$(sha "$K/kernel.wasm")" = "$C_KERNEL" ] || die "kernel install mismatch"
say "lineage pair installed (base $PAIR7_BASE): builder ${P6B:0:16} - core ${P6C:0:16} - kernel ${C_KERNEL:0:16}"
# ladder baseline: a copy of this tree (pair-6 sources + pair-6 pair), taken pre-splice
if [ ! -f "$D/base-tree/.pair6-installed" ]; then
  rm -rf "$D/base-tree"; cp -a "$T" "$D/base-tree" || die "base-tree copy failed"
  touch "$D/base-tree/.pair6-installed"
fi
say "base-tree: pair 6 (sources + pair) as the ladder baseline"

# ── 3. the batch: fragments in lane order, then the changed-file census ──────
mkdir -p "$D/orig-tests"
for f in fold_par_test.vs agg_splice_barrier_test.vs pscr_agg_test.vs bytewin_d_test.vs; do cp -a "$V/test/vs/$f" "$D/orig-tests/" || die "save original $f"; done
# root conventions differ per applier (their code is authoritative): ROW/HINTS/SLURP/
# LOOPCALL splice <root>/src/vs/... (root = the vs dir); DEFECTS loads <root>/vs/test/...
# (root = the repo root).
# PAIR 9: ROW v1 is NOT applied (ROW v2 + DEFER from the race lane replaces it, below)
step apply-hints 300 python3 "$S7/fragments/hints/apply_hints.py" "$V"
# SLURP anchor re-verification (the DOOR lane's ride-order hazard): SLURP's fragments
# were proven against the impl-build analyzer, and the pair-6 analyzer (9b68e6ff)
# differs from it by fermi's fix set (~808 diff lines). The anchors are re-verified
# here, by name, against the live analyzer text at this point in the ride order. A
# miss stops the run by name and the fragment gets re-based — never forced; the
# applier's own anchor/preflight aborts are the backstop.
# PAIR 9: SLURP / LITERAL are NOT applied; DEFER (race lane, apply_rowdefer.py) lowers the one armed slurp instead.
# ROW v2 + DEFER: the race lane's applier (claude/fermi-race-4xc6x4 af80d16009) with pair 9's helper text (the
# scope-free loop, race/proto/row2_helpers_c.vs) and the quoted-param fix in rd-reads?; then its file_range test rows.
step apply-rowdefer 300 python3 "$S9/rowdefer/apply_rowdefer.py" "$V"
grep -q '(= hn "quote") false' "$V/src/vs/analyzer.vs" || die "pair 9 quoted-param fix absent from analyzer.vs"
step apply-frtest 120 python3 "$S9/rowdefer/apply_frtest.py" "$V"
# LITERAL after the required splice. One --literal run re-applies the required
# region (idempotent) and then the literal arm.
step apply-loopcall 300 python3 "$S7/fragments/loopcall/apply_loopcall.py" "$V"
step apply-defects 300 python3 "$S7/fragments/defects/apply_defects.py" "$T"
# D2SEMI's applier takes the test FILE's path (not a root) and pins the pair-6 file hash
step apply-d2semi 300 python3 "$S7/fragments/d2semi/apply_d2semi_fix.py" "$V/test/vs/bytewin_d_test.vs"
# PSCRFIX after DEFECTS. DEFECTS' NEW_TRAPS assertion hard-traps the test process.
step apply-pscrfix 300 python3 "$S7/fragments/pscrfix/apply_pscr_rewrite.py" "$T"
# CTIME is a launcher change (scripts/vs-wasm-leg). Not a minted file.
step apply-ctime 120 python3 "$S7/fragments/ctime/apply_fix.py" "$V"
# PAIR 10 CORE (before the census + mint: core.vs is in the MINT_SET)
step apply-core10 120 python3 "$S10/apply_core10.py" "$V"
# IDXOF (battery red idiomatic_fold): analyzer.vs, before the mint
step apply-idxof 120 python3 "$S10/apply_idxof.py" "$V"
# FRFOLD (battery red file_range): core.vs, before the mint
step apply-frfold 120 python3 "$S10/apply_frfold.py" "$V"
grep -q 'FRFOLD (box 2026-11-15)' "$V/src/vs/core.vs" || die "FRFOLD splice absent from core.vs"
grep -q 'IDXOF (box 2026-11-15)' "$V/src/vs/analyzer.vs" || die "IDXOF splice absent from analyzer.vs"
grep -q ';; ══ PAIR10-CORE' "$V/src/vs/core.vs" || die "PAIR10-CORE splice absent from core.vs"
# S2ALLSITES (box 2026-11-15): f6-pb-subst rewrites every ^{:combiner} reduce in a form, not the first (fold_par s2 row).
# PAIR 9: S2ALLSITES is superseded by apply_rowdefer.py item 4 (f6-subst-hinted-all, the same walk, also after a
# fused non-hinted site); applying both would double-anchor f6-pb-subst.
grep -q "(defn f6-subst-hinted-all" "$V/src/vs/analyzer.vs" || die "every-hinted-reduce fusion absent from analyzer.vs"
# SLURPEAGER (box 2026-11-15): after SLURP/LITERAL — slurp answers text (materialise-text!), never a lazy FileRange
# (the 3.4x vanilla slowdown + 5M slab OOM of pair 7a). PAIR7_SLURPEAGER=0 rides without it (pair 7a's batch).
# John 2026-11-15 13:24 ET: SLURPEAGER is a stopgap (every reader pays the whole file) — default OFF; FRRANGE is the fix.
if [ "${PAIR7_SLURPEAGER:-0}" = 1 ]; then
  step apply-slurpeager 120 python3 "$S7/fragments/slurpeager/apply_slurp_eager.py" "$V"
  grep -q "SLURPEAGER (2026-11-15)" "$V/src/vs/analyzer.vs" || die "SLURPEAGER splice absent from analyzer.vs"
fi
# SCAN and the W12 roster row ride AFTER the mint. The mint's own records
# check reads program_runtime.vs (a kernel port) and core_vars.vs (the vars
# roster source). Splicing either before the mint makes that check stale,
# and core_vars is never minted or re-encoded on this link. See section 4c.
# DOOR §5. The producer (door-finalize! + the second compile) is not in the
# handoff push. JOINS.md names hatch lanes/DOOR; that directory is absent.
if [ "$PAIR7_FRRANGE" = 1 ]; then
  step apply-frrange 120 python3 "$S7/fragments/frrange/apply_frrange.py" "$V"
  grep -q ';; ══ FRRANGE' "$V/src/vs/core.vs" || die "FRRANGE splice absent from core.vs"
fi
if [ -f "$S7/fragments/door/apply_door.py" ]; then
  step apply-door 300 python3 "$S7/fragments/door/apply_door.py" "$V"
  echo present > "$D/door-status.txt"
  say "DOOR: fragment applied. Battery runs the second compile (VS_DOOR_CLS=1)."
else
  echo absent > "$D/door-status.txt"
  say "DOOR-ABSENT: fragments/door/apply_door.py is not in this stage. The §5 producer was not in commit 499f9e69. Not invented. Pair-7 link continues without it."
fi
for f in $MINT_SET; do
  [ "$(sha "$V/$f")" != "$(pin "$f")" ] || die "batch census: $f UNCHANGED — a lane's splice did not land"
done
for f in $UNCHANGED_CORE src/vs/wasm/encode.vs src/vs/core_vars.vs src/vs/kernel/wasm/atom.vs src/vs/kernel/wasm/boot.vs src/vs/kernel/wasm/eve.vs src/vs/kernel/wasm/program_runtime.vs src/vs/kernel/wasm/runtime.vs src/vs/kernel/wasm/tally.vs src/vs/kernel/wasm/thread_word.vs; do
  [ "$(sha "$V/$f")" = "$(pin "$f")" ] || die "batch census: $f CHANGED but the mint's records check reads it"
done
grep -q 'w5-emit-rung-neg' "$V/src/vs/jit_wasm.vs" && grep -q '(>= argc 1) (w5-rung-fold-mt node argc env)' "$V/src/vs/jit_wasm.vs" && grep -q 'd-rung-neg' "$V/src/vs/wasm/backend.vs" || die "LOOPCALL land-together violated in the spliced sources"
grep -q '(vs.reader-host/sym "prog--slurp--1" "vs.core")' "$V/src/vs/analyzer.vs" || die "SLURP splice marker absent from analyzer.vs"
say "batch applied: core $(sha "$V/src/vs/core.vs" | cut -c1-16) - analyzer $(sha "$V/src/vs/analyzer.vs" | cut -c1-16) - macros $(sha "$V/src/vs/macros.vs" | cut -c1-16) - jit_wasm $(sha "$V/src/vs/jit_wasm.vs" | cut -c1-16) - backend $(sha "$V/src/vs/wasm/backend.vs" | cut -c1-16)"

# ── 4. MINT (named step; procedure.md §1 step 3; session from the pair-6 pair) ─
say "STEP mint is the standard per-form mint: mint-records --into-existing --serial over $MINT_SET, lineage builder = pair 6 (${P6B:0:16}), seed = the repro run's records/; expected: records check stale 0 · doubled 0"
mintkey=$(hcat "$(sha "$V/src/vs/macros.vs")" "$(sha "$V/src/vs/analyzer.vs")" "$(sha "$V/src/vs/jit_wasm.vs")" "$(sha "$V/src/vs/wasm/backend.vs")" "$(sha "$V/src/vs/core.vs")" "$(recagg "$W/records")" "$P6B")
if [ -f "$D/stamps/mint.ok" ] && [ "$(cat "$D/stamps/mint.ok")" = "$mintkey" ] && [ -d "$D/records7" ]; then
  say "mint: stamp verifies — skipped (records7 kept)"
else
  rm -rf "$D/records7"; cp -a "$W/records" "$D/records7" || die "copy the mint seed"
  specs=""; for f in $MINT_SET; do specs="$specs $f=$f"; done
  mkdir -p "$D/mint-work"
  # shellcheck disable=SC2086
  set +e
  run_leashed "$LEASH_MINT" bash -c 'cd "$1" && python3 toolchain/mint-records "$2" "$3" --into-existing --serial '"$specs" _ "$V" "$D/mint-work" "$D/records7" \
    2>&1 | tee "$D/logs/mint.log" | sed -u 's/^/[mint] /'
  mrc=${PIPESTATUS[0]}
  # (was `set -e`: it turned errexit ON for the rest of the driver, which never ran under -e, so the battery's
  # first designed non-zero rc (pscr_cce_probe's RUN-TRIP form 106, rc=1 by design) killed the driver silently
  # after its log line, pair 9 2026-11-15 7:48 PM ET. Every consumer records its own rc.)
  say "STEP mint rc=$mrc (log $D/logs/mint.log)"
  if [ "$mrc" != 0 ]; then
    say "MINT E ROWS (from serial ses.out; the summary line does not carry them):"
    found=0
    for ses in "$D/mint-work"/serial/*/ses.out; do
      [ -f "$ses" ] || continue
      say "  $ses"
      # E rows are the session's error records. Print every one.
      grep -a '^E ' "$ses" | tee -a "$D/logs/driver.log" || true
      if grep -aq '^E ' "$ses"; then found=1; fi
    done
    [ "$found" = 1 ] || say "  no E rows found in ses.out — see $D/logs/mint.log"
    die "mint failed (rc=$mrc)"
  fi
  step records-check-7 300 python3 "$V/toolchain/records.py" check "$D/records7"
  grep -a -q "stale 0" "$D/logs/records-check-7.log" && grep -a -q "doubled 0" "$D/logs/records-check-7.log" || die "minted records check not clean: $(grep -a 'RECORDS-CHECK:' "$D/logs/records-check-7.log" | cut -c1-200)"
  printf '%s\n' "$mintkey" > "$D/stamps/mint.ok"
  say "mint: four units re-minted over the pair-6 records; check clean"
fi
rm -rf "$V/records"; cp -a "$D/records7" "$V/records" || die "install minted records into tree"
say "records installed: tree/vs/records = records7"

# ── 4b. SCAN, then its kernel re-encode ─────────────────────────────────────
# Applied here, after the mint check: program_runtime.vs is a kernel port the
# check hashes whole. The re-encode below rewrites that port's records.
step apply-scan 300 python3 "$S7/fragments/scan/apply_scan_fix.py" "$V/src/vs/kernel/wasm/program_runtime.vs"
# PAIR 10 KERNEL (after SCAN, before its re-encode: the re-encode carries both)
step apply-kernel10 120 python3 "$S10/apply_kernel10.py" "$V/src/vs/kernel/wasm/program_runtime.vs"
grep -q ';; PAIR10-KERNEL' "$V/src/vs/kernel/wasm/program_runtime.vs" || die "PAIR10-KERNEL splice absent"
[ "$(sha "$V/src/vs/kernel/wasm/program_runtime.vs")" != "$(grep -F "./tree/vs/src/vs/kernel/wasm/program_runtime.vs" "$P6/MANIFEST.sha256" | cut -d' ' -f1)" ] || die "SCAN did not change program_runtime.vs"
# ── 4b2. re-encode program_runtime.vs into the records ──────────────────────
# Not the analyzer mint set. Logs are the progress signal (the census is
# quiet on the terminal otherwise — tail $D/logs/renc-census-program_runtime.log).
# One port, not a whole-kernel bake-cut.
say "SCAN re-encode: program_runtime.vs only. Follow $D/logs/renc-census-program_runtime.log"
NS_PR=vs.kernel.wasm.program-runtime
# wabt: the toolchain's byte parity is against npm wabt 1.0.39 (bake-cut, kernel-encode-parity).
# A PATH wat2wasm of another version may reject --enable-exceptions (Mac run 2026-11-15:
# "wat2wasm: unknown option --enable-exceptions"). Probe each candidate for the version and
# for every flag the re-encode passes; install the pin into $D/wabt139 if none has it; as a
# last resort take any wat2wasm and pass only the flags it accepts (the parity step judges).
w2w_flags() { local b=$1 f out=""; for f in --enable-threads --enable-exceptions --enable-multi-memory; do
  "$b" --help 2>&1 | grep -q -- "$f" && out="$out $f"; done; echo "$out"; }
w2w_pin_ok() { [ -x "$1/wat2wasm" ] && [ "$("$1/wat2wasm" --version 2>/dev/null)" = 1.0.39 ] \
  && [ "$(w2w_flags "$1/wat2wasm")" = " --enable-threads --enable-exceptions --enable-multi-memory" ]; }
WABT_DIR=""
for c in "$(dirname "$(command -v wat2wasm 2>/dev/null || echo /nonexistent/x)")" "$W/link/tools" "$T/node_modules/.bin" "$V/node_modules/.bin" \
         "$D/wabt139/node_modules/.bin" "$HOME/ctime5-mac/wabt139/node_modules/.bin" "$HOME/.local/bin"; do
  w2w_pin_ok "$c" && { WABT_DIR=$c; break; }
done
if [ -z "$WABT_DIR" ] && command -v npm >/dev/null 2>&1; then
  say "wabt: no wat2wasm 1.0.39 with threads/exceptions/multi-memory found; installing wabt@1.0.39 into $D/wabt139"
  npm --prefix "$D/wabt139" install --no-audit --no-fund wabt@1.0.39 > "$D/logs/wabt-install.log" 2>&1 || say "wabt: npm install failed (logs/wabt-install.log)"
  w2w_pin_ok "$D/wabt139/node_modules/.bin" && WABT_DIR="$D/wabt139/node_modules/.bin"
fi
if [ -n "$WABT_DIR" ]; then export PATH="$WABT_DIR:$PATH"; W2W_FLAGS="--enable-threads --enable-exceptions --enable-multi-memory"
else command -v wat2wasm >/dev/null 2>&1 || die "wat2wasm not on PATH and wabt@1.0.39 could not be installed. The SCAN re-encode needs it."
  W2W_FLAGS=$(w2w_flags "$(command -v wat2wasm)"); say "wabt: WARNING no 1.0.39 pin; using $(command -v wat2wasm) $(wat2wasm --version) with flags:$W2W_FLAGS (parity step decides)"; fi
say "wabt: $(command -v wat2wasm) $(wat2wasm --version) flags: $W2W_FLAGS"
w=".work/pair-program_runtime"
rm -rf "$V/$w"; mkdir -p "$V/$w" "$D"
step renc-compile-encode 900 bash -c 'cd "$1" && vs/bin/vs compile vs/toolchain/kernel-encode.vs -o "$2"' _ "$T" "$D/kernel-encode.wasm"
cp "$D/kernel-encode.wasm" "$V/$w/kernel-encode.wasm"
step renc-census-program_runtime "$LEASH_CENSUS" bash -c 'cd "$1" && KERNEL_CENSUS_CHUNK=$2 bash toolchain/kernel-census "src/vs/kernel/wasm/program_runtime.vs" k1 "$3/kernel-encode.wasm" "$3/plan"' _ "$V" "$CENSUS_CHUNK" "$w"
grep -a -q "refused 0 · failed 0" "$D/logs/renc-census-program_runtime.log" || die "SCAN census did not read 'refused 0 · failed 0': $(tail -1 "$D/logs/renc-census-program_runtime.log")"
step renc-ref-emit-program_runtime "$LEASH_REF_EMIT" bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 bash toolchain/dsl-emit "$2/plan/wat-port.wasm" "src/vs/kernel/wasm/program_runtime.vs" "$2/ref.wat" "$2/emitw"' _ "$V" "$w"
# dsl-emit guard. "windows 0 emitted, 0 of N defns" alone is the emit cache serving every
# fragment (dsl-emit's design: keys = driver · KS · context · defn text), not a failure. What
# must hold: dsl-emit's defn total is the census's defns (+1 for K1's synthesized ks_lowered),
# the stitched ref.wat is non-trivial, and it carries one func per defn.
ncen=$(wc -l < "$V/$w/plan/defns"); emitl=$(grep -a '^windows=' "$D/logs/renc-ref-emit-program_runtime.log" | tail -1)
nall=$(echo "$emitl" | sed -n 's|.*defns=[0-9]*/\([0-9]*\).*|\1|p'); nfunc=$(grep -ao '(func ' "$V/$w/ref.wat" 2>/dev/null | wc -l)
say "SCAN ref-emit: $emitl · census defns $ncen · ref.wat $(wc -c < "$V/$w/ref.wat" 2>/dev/null) B, $nfunc funcs"
[ -n "$nall" ] && [ "$nall" -ge 1 ] || die "SCAN ref-emit reported 0 defns in total ($emitl)"
[ "$nall" = "$ncen" ] || [ "$nall" = "$((ncen + 1))" ] || die "SCAN ref-emit defns $nall != census $ncen (+1 K1) — stale plan for program_runtime.vs; clear $V/.work/emit-cache/plan-last and re-run"
[ "$nfunc" -ge "$ncen" ] || die "SCAN ref-emit wrote $nfunc funcs for $ncen defns — fragments missing or stale"
step renc-ref-wasm-program_runtime 300 bash -c 'cd "$1" && wat2wasm $3 "$2/ref.wat" -o "$2/ref.wasm"' _ "$V" "$w" "$W2W_FLAGS"
step renc-parity-program_runtime 600 bash -c 'cd "$1" && python3 toolchain/kernel-encode-parity "$2/ref.wasm" "$2/plan/encode.out"' _ "$V" "$w"
rm -rf "$D/renc-tmp"
step renc-records-program_runtime 600 python3 "$V/toolchain/kernel-records" "$K/program_runtime.vs" "$NS_PR" "$V/$w/plan" "$V/$w/plan/encode.out" "$P6B" "$D/renc-tmp"
[ -d "$D/renc-tmp/$NS_PR" ] || die "SCAN re-encode wrote no $NS_PR records"
rm -rf "$V/records/$NS_PR"; cp -a "$D/renc-tmp/$NS_PR" "$V/records/$NS_PR" || die "install re-encoded program_runtime records"
say "SCAN records installed: $NS_PR"

# ── 4c. W12 roster row, after the mint check ────────────────────────────────
# core_vars.vs is the vars port's roster source. The mint check hashes it.
# It is never minted, and this link does not re-encode vars. The row is in
# the tree for the vars bake; it is not an input to the pair-7 link stream
# (kernel-port records are left to the bake).
step apply-w12 120 python3 "$S7/w12/apply_roster.py" "$V"
grep -q 'fold-cache-arm!' "$V/src/vs/core_vars.vs" || die "W12 roster row absent"
[ "$(sha "$V/src/vs/core_vars.vs")" != "$(grep -F "./tree/vs/src/vs/core_vars.vs" "$P6/MANIFEST.sha256" | cut -d' ' -f1)" ] || die "W12 roster did not change core_vars.vs"

# ── 5. reprice: the repro run already repriced the tree; assert, don't redo ──
awk -F'\t' -v p="$GUARD_PRICE" '$1=="link"&&$2==p{l=1} $1=="land"&&$2==p{d=1} END{exit !(l&&d)}' "$V/toolchain/prices.tsv" || die "prices.tsv not at the repriced state (link/land != ${GUARD_PRICE}) — the repro run's reprice is part of the delta base"
say "prices.tsv: link/land = ${GUARD_PRICE} (repriced by the repro run; guard stop = BYFORM_LEASH = ${BYFORM_LEASH})"

# ── 6. source commit (pair-build2 st_commit recipe; binaries reset out) ──────
cd "$GITD" || die "cd GITD"
git add -A -- ${VSP}src ${VSP}test ${VSP}scripts
for f in $PAIR_FILES kernel.wasm runtime.wasm; do git reset -q -- "${VSP}src/vs/kernel/wasm/$f" 2>/dev/null; done
if git diff --cached --quiet; then C=$(git rev-parse HEAD); else git -c user.name=pair7 -c user.email=pair7@local commit -q -m "pair7: pair6 sources + ROW/HINTS/SLURP/LITERAL/LOOPCALL/DEFECTS/D2SEMI/PSCRFIX/CTIME/SCAN/W12 splices (local, not pushed)" || die "git commit failed"; C=$(git rev-parse HEAD); fi
say "source commit: $C"

# ── 7. calm-window gate before the link: load1 < 10 (Mac venue rule) ─────────
s=0; waited=0; L=99
while [ $s -lt 3 ]; do L=$(cut -d' ' -f1 /proc/loadavg); if awk "BEGIN{exit !($L < 10)}"; then s=$((s+1)); else s=0; fi; if [ $s -lt 3 ]; then sleep 20; waited=$((waited+20)); fi; [ $waited -gt 3600 ] && die "calm-window gate not met in 3600 s (last load1 $L)"; done
say "calm-window gate green after ${waited}s (load1 $L)"

# ── 8. link into NEW dirs (the repro run's link/ and land stay untouched) ────
rm -rf "$D/stream" "$D/link7"
step linkstream 300 bash -c 'cd "$1" && python3 toolchain/records.py linkstream "$1/records" "$2"' _ "$V" "$D/stream"
step byform-link "$BYFORM_LEASH" bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 toolchain/byform-link "$2" "$3"' _ "$V" "$D/link7" "$D/stream"
[ -s "$D/link7/byform.wasm" ] || die "byform-link wrote no byform.wasm"
say "byform.wasm: $(sha "$D/link7/byform.wasm") (the pair-7 builder, pre-land)"

# ── 9. land; bank the nine files; install them into the tree for the battery ─
lrc=0; ( step byform-land "$BYFORM_LEASH" bash -c 'cd "$1" && toolchain/byform-land "$2" "$3"' _ "$V" "$D/link7" "$C" ) || lrc=$?
grep -aE 'SPEED-GATE: ' "$D/logs/byform-land.log" | tail -1 > "$D/land-speed-gate.txt"; cat "$D/land-speed-gate.txt" | tee -a "$D/logs/driver.log"
if [ $lrc != 0 ]; then grep -aq "THE SPEED GATE rc=" "$D/logs/byform-land.log" || die "byform-land failed before its speed gate (rc=$lrc)"; say "land stopped at its speed gate alone - pair taken from the land output"; fi
L=$D/link7/land
for f in $PAIR_FILES; do [ -s "$L/$f" ] || die "landed file missing or EMPTY: $L/$f (half-pair signature)"; done
rm -rf "$D/pair7"; mkdir -p "$D/pair7"
for f in $PAIR_FILES; do cp -a "$L/$f" "$D/pair7/" && cp -a "$L/$f" "$K/" || die "bank/install $f"; done
cp -a "$K/kernel.wasm" "$K/runtime.wasm" "$D/pair7/"
NEWB=$(sha "$D/pair7/valuescript.wasm"); NEWC=$(sha "$D/pair7/valuescript-core.wasm")
say "PAIR 7 LANDED: builder $NEWB - core $NEWC - kernel $(sha "$D/pair7/kernel.wasm" | cut -c1-16) (banked $D/pair7, installed in the tree)"

# ── 10. consumer battery on the landed pair: pair7-battery-linux.sh (sourced; also runnable alone to resume) ─
BATTERY_SOURCED=1 . "$S7/pair7-battery-linux.sh"

# ── 11. verdict ──────────────────────────────────────────────────────────────
say "CONSUMERS: $CPASS/$CTOTAL pass"
echo "PAIR7-VERDICT: builder $NEWB core $NEWC kernel ${C_KERNEL:0:16} (lineage kernel, base $PAIR7_BASE) | $(cat "$D/land-speed-gate.txt") | consumers $CPASS/$CTOTAL pass | pair banked at $D/pair7"
say "DONE — pair 7 banked at $D/pair7 (nine files + kernel + runtime); the repro run's link/land untouched"

#!/usr/bin/env bash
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
#   SLURP     fragments/slurp/apply_slurp_fix.py   analyzer.vs (REQUIRED fragment only)
#   LOOPCALL  fragments/loopcall/apply_loopcall.py jit_wasm.vs + wasm/backend.vs
#   DEFECTS   fragments/defects/apply_defects.py   test files only (no mint)
#   D2SEMI    fragments/d2semi/apply_d2semi_fix.py bytewin_d_test.vs only (the semi
#                                                 expectation searches the replaced
#                                                 string; 12 reds were TEST-WRONG)
# MINT: the standard per-form mint (procedure.md §1 step 3) — session started from the
# pair-6 pair (installed from link/land first), mint-records --into-existing --serial
# over exactly the changed corpus files in records.py CORPUS_ORDER (macros, analyzer,
# jit_wasm, wasm/backend), seeded from the repro run's records/. Expected output: the
# four units' records rewritten; the records check after reads "stale 0 · doubled 0".
# core.vs / wasm/encode.vs / core_vars / kernel ports are census-asserted unchanged.
set -uo pipefail
W=${PAIR7_W:-$HOME/1brc-jobs/repro-pair6-mac}
D=$W/pair7-delta
BR=claude/upbeat-fermi-4xc6x4
BYFORM_LEASH=3000; GUARD_PRICE=$((BYFORM_LEASH/2))
LEASH_MINT=3600; LEASH_TEST=900
C_KERNEL=2a4912a5e198658c7ba5dc3a2df46c94aee61d07aad856c3a86e163a54373264
MINT_SET="src/vs/macros.vs src/vs/analyzer.vs src/vs/jit_wasm.vs src/vs/wasm/backend.vs"
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
mkdir -p "$D/logs" "$D/stamps" "$D/tmp" "$D/bench"
export VS_PROCEDURE_STALE_OK=1
export TMPDIR="$D/tmp"
export PAIR7_BENCH="$D/bench"
say() { echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" | tee -a "$D/logs/driver.log"; }
die() { say "FAIL $*"; echo "PAIR7-VERDICT: FAILED - $*"; exit 1; }
sha() { shasum -a 256 "$1" 2>/dev/null | cut -d' ' -f1; }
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

# macOS shims for the toolchain's GNU-isms (verbatim from repro-pair6-mac.sh)
SHIMS=$W/shims; mkdir -p "$SHIMS"
cat > "$SHIMS/stat" <<'SHIM'
#!/usr/bin/env bash
Lflag=""; fmt=""; files=()
while [ $# -gt 0 ]; do case "$1" in
  -L) Lflag="-L"; shift;;
  -c) fmt=$2; shift 2;;
  --) shift;;
  *) files+=("$1"); shift;;
esac; done
if [ -n "$fmt" ]; then
  bsd=$(printf '%s' "$fmt" | sed -e 's/%n/%N/g' -e 's/%s/%z/g' -e 's/%y/%m/g')
  exec /usr/bin/stat $Lflag -f "$bsd" "${files[@]}"
fi
exec /usr/bin/stat "$@"
SHIM
cat > "$SHIMS/timeout" <<'SHIM'
#!/usr/bin/env bash
if [ "$1" = "-k" ]; then shift 2; fi
case "$1" in --signal=*) shift;; esac
secs=$1; shift
"$@" & pid=$!; t=0
while kill -0 $pid 2>/dev/null; do sleep 1; t=$((t+1))
  if [ $t -ge $secs ]; then kill -TERM $pid 2>/dev/null; sleep 3; kill -KILL $pid 2>/dev/null; wait $pid 2>/dev/null; exit 124; fi
done
wait $pid; exit $?
SHIM
chmod +x "$SHIMS/stat" "$SHIMS/timeout"
export PATH="$SHIMS:$PATH"
say "shims: GNU stat/timeout translations at $SHIMS"

# ── 0. the repro run's state must be the delta base ──────────────────────────
T=$W/tree; V=$T/vs; K=$V/src/vs/kernel/wasm; P6=$T/specs/fold-fix/pair6
[ -d "$T/.git" ] || die "no repro clone at $T (W=$W)"
[ -d "$W/records/vs.macros" ] || die "pair-6 records missing at $W/records"
[ -d "$V/records" ] || die "pair-6 records not installed at tree/vs/records"
for f in $PAIR_FILES; do [ -s "$W/link/land/$f" ] || die "pair-6 landed file missing: $W/link/land/$f"; done
[ -f "$P6/MANIFEST.sha256" ] || die "tree lacks specs/fold-fix/pair6/MANIFEST.sha256"
free_k=$(df -k "$HOME" | tail -1 | awk '{print $4}'); [ "${free_k:-0}" -ge 10000000 ] || die "disk: ${free_k}K free in HOME < 10000000K (base-tree copy + records7 + link7)"
for t in python3 node git wasmtime shasum; do command -v $t >/dev/null 2>&1 || die "toolchain: $t not on PATH"; done
say "toolchain: python3 $(python3 --version 2>&1) - node $(node --version) - wasmtime $(wasmtime --version)"
say "delta base: repro tree HEAD $(git -C "$T" rev-parse HEAD 2>/dev/null) (pair-6 sources, repro run's local commit)"

# ── 1. pull the pair7 staging from the branch ────────────────────────────────
step git-fetch 600 git -C "$T" fetch origin "$BR"
git -C "$T" checkout FETCH_HEAD -- specs/fold-fix/pair7 || die "checkout specs/fold-fix/pair7 from FETCH_HEAD failed (coordinator push landed?)"
S7=$T/specs/fold-fix/pair7
for f in fragments/row/apply_row.py fragments/hints/apply_hints.py fragments/slurp/apply_slurp_fix.py \
         fragments/loopcall/apply_loopcall.py fragments/defects/apply_defects.py fragments/defects/pscr_cce_probe.vs \
         fragments/d2semi/apply_d2semi_fix.py fragments/d2semi/bytewin_d_test_semi_fix.vs \
         fragments/slurp/check_slurp_anchors.py \
         probes/probe_loopcall.vs probes/h4_hints.vs probes/m7_spell.vs pair7-ladder.sh; do
  [ -f "$S7/$f" ] || die "staging incomplete after pull: specs/fold-fix/pair7/$f missing"
done
say "staging pulled: specs/fold-fix/pair7 at FETCH_HEAD $(git -C "$T" rev-parse FETCH_HEAD)"

# ── 2. tree must sit at pair-6 source state; install pair 6 as the lineage pair
for f in $MINT_SET src/vs/core.vs src/vs/wasm/encode.vs src/vs/core_vars.vs src/vs/kernel/wasm/atom.vs src/vs/kernel/wasm/boot.vs src/vs/kernel/wasm/eve.vs src/vs/kernel/wasm/program_runtime.vs src/vs/kernel/wasm/runtime.vs src/vs/kernel/wasm/tally.vs src/vs/kernel/wasm/thread_word.vs; do
  [ "$(sha "$V/$f")" = "$(grep -F "./tree/vs/$f" "$P6/MANIFEST.sha256" | cut -d' ' -f1)" ] || die "delta base drift: $f is not at its pair-6 pin (the delta applies to pair-6 sources only)"
done
say "delta base verified: compiler sources at pair-6 pins"
for f in $PAIR_FILES; do cp -a "$W/link/land/$f" "$K/" || die "install pair6 $f"; done
cp -a "$P6/pair/kernel.wasm" "$P6/pair/runtime.wasm" "$K/" || die "install pair6 kernel/runtime"
P6B=$(grep -F './pair/valuescript.wasm' "$P6/MANIFEST.sha256" | cut -d' ' -f1); P6C=$(grep -F './pair/valuescript-core.wasm' "$P6/MANIFEST.sha256" | cut -d' ' -f1)
[ "$(sha "$K/valuescript.wasm")" = "$P6B" ] || die "lineage builder is not pair 6's"
[ "$(sha "$K/valuescript-core.wasm")" = "$P6C" ] || die "lineage core is not pair 6's"
[ "$(sha "$K/kernel.wasm")" = "$C_KERNEL" ] || die "kernel install mismatch"
say "lineage pair installed: builder ${P6B:0:16} - core ${P6C:0:16} - kernel 2a4912a5"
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
step apply-row 300 python3 "$S7/fragments/row/apply_row.py" "$V"
step apply-hints 300 python3 "$S7/fragments/hints/apply_hints.py" "$V"
# SLURP anchor re-verification (the DOOR lane's ride-order hazard): SLURP's fragments
# were proven against the impl-build analyzer, and the pair-6 analyzer (9b68e6ff)
# differs from it by fermi's fix set (~808 diff lines). The anchors are re-verified
# here, by name, against the live analyzer text at this point in the ride order. A
# miss stops the run by name and the fragment gets re-based — never forced; the
# applier's own anchor/preflight aborts are the backstop.
step slurp-anchor-check 120 python3 "$S7/fragments/slurp/check_slurp_anchors.py" "$V"
grep -a 'SLURP-ANCHOR-CHECK:' "$D/logs/slurp-anchor-check.log" | tail -1 | tee -a "$D/logs/driver.log"
step apply-slurp 300 python3 "$S7/fragments/slurp/apply_slurp_fix.py" "$V"
step apply-loopcall 300 python3 "$S7/fragments/loopcall/apply_loopcall.py" "$V"
step apply-defects 300 python3 "$S7/fragments/defects/apply_defects.py" "$T"
# D2SEMI's applier takes the test FILE's path (not a root) and pins the pair-6 file hash
step apply-d2semi 300 python3 "$S7/fragments/d2semi/apply_d2semi_fix.py" "$V/test/vs/bytewin_d_test.vs"
for f in $MINT_SET; do
  [ "$(sha "$V/$f")" != "$(grep -F "./tree/vs/$f" "$P6/MANIFEST.sha256" | cut -d' ' -f1)" ] || die "batch census: $f UNCHANGED — a lane's splice did not land"
done
for f in src/vs/core.vs src/vs/wasm/encode.vs src/vs/core_vars.vs src/vs/kernel/wasm/atom.vs src/vs/kernel/wasm/boot.vs src/vs/kernel/wasm/eve.vs src/vs/kernel/wasm/program_runtime.vs src/vs/kernel/wasm/runtime.vs src/vs/kernel/wasm/tally.vs src/vs/kernel/wasm/thread_word.vs; do
  [ "$(sha "$V/$f")" = "$(grep -F "./tree/vs/$f" "$P6/MANIFEST.sha256" | cut -d' ' -f1)" ] || die "batch census: $f CHANGED but is outside the batch (kernel ports / core / encode / core_vars must stay at their pair-6 pins)"
done
grep -q 'w5-emit-rung-neg' "$V/src/vs/jit_wasm.vs" && grep -q '(>= argc 1) (w5-rung-fold-mt node argc env)' "$V/src/vs/jit_wasm.vs" && grep -q 'd-rung-neg' "$V/src/vs/wasm/backend.vs" || die "LOOPCALL land-together violated in the spliced sources"
grep -q '(vs.reader-host/sym "prog--slurp--1" "vs.core")' "$V/src/vs/analyzer.vs" || die "SLURP splice marker absent from analyzer.vs"
say "batch applied: analyzer $(sha "$V/src/vs/analyzer.vs" | cut -c1-16) - macros $(sha "$V/src/vs/macros.vs" | cut -c1-16) - jit_wasm $(sha "$V/src/vs/jit_wasm.vs" | cut -c1-16) - backend $(sha "$V/src/vs/wasm/backend.vs" | cut -c1-16)"

# ── 4. MINT (named step; procedure.md §1 step 3; session from the pair-6 pair) ─
say "STEP mint is the standard per-form mint: mint-records --into-existing --serial over $MINT_SET, lineage builder = pair 6 (${P6B:0:16}), seed = the repro run's records/; expected: records check stale 0 · doubled 0"
mintkey=$(hcat "$(sha "$V/src/vs/macros.vs")" "$(sha "$V/src/vs/analyzer.vs")" "$(sha "$V/src/vs/jit_wasm.vs")" "$(sha "$V/src/vs/wasm/backend.vs")" "$(recagg "$W/records")" "$P6B")
if [ -f "$D/stamps/mint.ok" ] && [ "$(cat "$D/stamps/mint.ok")" = "$mintkey" ] && [ -d "$D/records7" ]; then
  say "mint: stamp verifies — skipped (records7 kept)"
else
  rm -rf "$D/records7"; cp -a "$W/records" "$D/records7" || die "copy the mint seed"
  specs=""; for f in $MINT_SET; do specs="$specs $f=$f"; done
  mkdir -p "$D/mint-work"
  # shellcheck disable=SC2086
  step mint "$LEASH_MINT" bash -c 'cd "$1" && python3 toolchain/mint-records "$2" "$3" --into-existing --serial '"$specs" _ "$V" "$D/mint-work" "$D/records7"
  step records-check-7 300 python3 "$V/toolchain/records.py" check "$D/records7"
  grep -a -q "stale 0" "$D/logs/records-check-7.log" && grep -a -q "doubled 0" "$D/logs/records-check-7.log" || die "minted records check not clean: $(grep -a 'RECORDS-CHECK:' "$D/logs/records-check-7.log" | cut -c1-200)"
  printf '%s\n' "$mintkey" > "$D/stamps/mint.ok"
  say "mint: four units re-minted over the pair-6 records; check clean"
fi
rm -rf "$V/records"; cp -a "$D/records7" "$V/records" || die "install minted records into tree"
say "records installed: tree/vs/records = records7"

# ── 5. reprice: the repro run already repriced the tree; assert, don't redo ──
awk -F'\t' -v p="$GUARD_PRICE" '$1=="link"&&$2==p{l=1} $1=="land"&&$2==p{d=1} END{exit !(l&&d)}' "$V/toolchain/prices.tsv" || die "prices.tsv not at the repriced state (link/land != ${GUARD_PRICE}) — the repro run's reprice is part of the delta base"
say "prices.tsv: link/land = ${GUARD_PRICE} (repriced by the repro run; guard stop = BYFORM_LEASH = ${BYFORM_LEASH})"

# ── 6. source commit (pair-build2 st_commit recipe; binaries reset out) ──────
cd "$T" || die "cd T"
git add -A -- vs/src vs/test vs/scripts
for f in $PAIR_FILES kernel.wasm runtime.wasm; do git reset -q -- "vs/src/vs/kernel/wasm/$f" 2>/dev/null; done
if git diff --cached --quiet; then C=$(git rev-parse HEAD); else git -c user.name=pair7 -c user.email=pair7@local commit -q -m "pair7: pair6 sources + ROW/HINTS/SLURP/LOOPCALL splices + DEFECTS test rewrites (local, not pushed)" || die "git commit failed"; C=$(git rev-parse HEAD); fi
say "source commit: $C"

# ── 7. calm-window gate before the link: load1 < 10 (Mac venue rule) ─────────
s=0; waited=0; L=99
while [ $s -lt 3 ]; do L=$(sysctl -n vm.loadavg | awk '{print $2}'); if awk "BEGIN{exit !($L < 10)}"; then s=$((s+1)); else s=0; fi; if [ $s -lt 3 ]; then sleep 20; waited=$((waited+20)); fi; [ $waited -gt 3600 ] && die "calm-window gate not met in 3600 s (last load1 $L)"; done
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

# ── 10. consumer battery on the landed pair (one CONSUMER line per consumer) ─
B=$D/bench; LAD=$S7/pair7-ladder.sh; PR=$T/specs/fold-fix/probes
export PATH="$T/node_modules/.bin:$PATH"
export VL_RUN_CAP=600 VL_COMPILE_CAP=900
CPASS=0; CTOTAL=0
cline() { CTOTAL=$((CTOTAL+1)); [ "$2" = 0 ] && CPASS=$((CPASS+1)); say "CONSUMER $1: $3"; }
ns_of() { echo "$1" | grep -o 'ns/row=[0-9]*' | head -1 | cut -d= -f2; }
hash_of() { echo "$1" | grep -o 'hash=[0-9a-f]*' | head -1 | cut -d= -f2; }
fails_of() { grep -ac '^FAIL' "$1" 2>/dev/null || true; }
sumline_of() { grep -a 'passed' "$1" 2>/dev/null | tail -1 | cut -c1-120; }
run_tree_test() { TLOG=$D/logs/consumer-test-$1.log
  ( cd "$V" && VS_TEST_TIMEOUT=900 timeout $LEASH_TEST ./bin/vs run "test/vs/$1" ) > "$TLOG" 2>&1; TRC=$?
  TFAILS=$(fails_of "$TLOG"); TSUM=$(sumline_of "$TLOG"); }
run_orig_test() { mkdir -p "$D/rewritten-tests"; TLOG=$D/logs/consumer-orig-$2.log
  cp -a "$V/test/vs/$2" "$D/rewritten-tests/$2"; cp -a "$D/orig-tests/$2" "$V/test/vs/$2"
  ( cd "$V" && VS_TEST_TIMEOUT=900 timeout $LEASH_TEST ./bin/vs run "test/vs/$2" ) > "$TLOG" 2>&1; TRC=$?
  cp -a "$D/rewritten-tests/$2" "$V/test/vs/$2"
  TFAILS=$(fails_of "$TLOG"); TSUM=$(sumline_of "$TLOG"); }
if [ ! -f "$B/v500k.txt" ]; then ( cd "$V" && node bench/1brc/generate.js --rows 500000 --output "$B/v500k.txt" ) > "$D/logs/gen-v500k.log" 2>&1 || die "generate v500k failed"; fi
if [ ! -f "$B/m5.txt" ]; then ( cd "$V" && node bench/1brc/generate.js --rows 5000000 --output "$B/m5.txt" ) > "$D/logs/gen-m5.log" 2>&1 || die "generate m5 failed"; fi
if [ ! -x "$B/cfast" ]; then if command -v cc >/dev/null 2>&1; then cc -O3 -o "$B/cfast" "$V/bench/1brc/cfast.c" 2> "$D/logs/cfast-build.log" || say "cfast build failed (see logs/cfast-build.log)"; else say "cc absent — cfast refs unavailable"; fi; fi
{ ok=0; detail=""
  bash "$LAD" build van7 "$T" "$PR/vanilla_main.vs" > "$D/logs/consumer-ladder-build7.log" 2>&1 || ok=1
  bash "$LAD" build van6 "$D/base-tree" "$PR/vanilla_main.vs" > "$D/logs/consumer-ladder-build6.log" 2>&1 || ok=1
  if [ $ok = 0 ] && [ -x "$B/cfast" ]; then
    for d in v500k m5; do
      ref=$(bash "$LAD" ref "$B/$d.txt" 1); rh=$(hash_of "$ref")
      for w in 1 4; do
        r6=$(bash "$LAD" run van6 "$D/base-tree" "$B/$d.txt" $w); r7=$(bash "$LAD" run van7 "$T" "$B/$d.txt" $w)
        detail="$detail $d/${w}w: pair7 $(ns_of "$r7")ns pair6 $(ns_of "$r6")ns"
        [ "$(hash_of "$r7")" = "$rh" ] || { ok=1; detail="$detail HASH-MISMATCH(pair7 vs cfast $rh)"; }
        [ "$(hash_of "$r6")" = "$rh" ] || detail="$detail NOTE(pair6 hash != cfast)"
      done
    done
  else ok=1; detail=" build-or-cfast failed (logs/consumer-ladder-build*.log)"; fi
  cline ladder $ok "vanilla$detail"; }
run_orig_test x fold_par_test.vs;        [ "$TFAILS" = 6 ] && ok=0 || ok=1; cline fold_par-original $ok "rc=$TRC fails=$TFAILS (expect 6: the five with-redefs rows + s2 counter) | $TSUM"
run_tree_test fold_par_test.vs;          [ $TRC = 0 ] && [ "$TFAILS" = 0 ] && ok=0 || ok=1; cline fold_par-rewrites $ok "rc=$TRC fails=$TFAILS (expect 67/67) | $TSUM"
run_tree_test fold_site_test.vs;         [ $TRC = 0 ] && [ "$TFAILS" = 0 ] && ok=0 || ok=1; cline fold_site $ok "rc=$TRC fails=$TFAILS (expect 30/30) | $TSUM"
run_orig_test x agg_splice_barrier_test.vs; [ "$TFAILS" = 1 ] && ok=0 || ok=1; cline agg_splice_barrier-original $ok "rc=$TRC fails=$TFAILS (expect 1: the {:tag long} row VS shares with real Clojure) | $TSUM"
run_tree_test agg_splice_barrier_test.vs;   [ $TRC = 0 ] && [ "$TFAILS" = 0 ] && ok=0 || ok=1; cline agg_splice_barrier-p4 $ok "rc=$TRC fails=$TFAILS (expect 27/27) | $TSUM"
{ ( cd "$V" && timeout 300 ./bin/vs run "$S7/fragments/defects/pscr_cce_probe.vs" ) > "$D/logs/consumer-pscr-probe.log" 2>&1; prc=$?
  cline pscr_cce_probe $([ $prc = 0 ] && echo 0 || echo 1) "rc=$prc | $(grep -a 'THREW FORM' "$D/logs/consumer-pscr-probe.log" | head -2 | tr '\n' ' ' | cut -c1-200)"; }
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
  if bash "$LAD" build edge7 "$T" "$PR/edge_probe.vs" > "$D/logs/consumer-edge-build.log" 2>&1; then
    bash "$LAD" run edge7 "$T" "$B/v500k.txt" 1 > /dev/null 2>&1; bash "$LAD" run edge7 "$T" "$B/v500k.txt" 4 > /dev/null 2>&1
    p1=$(grep -ac '^PASS' "$B/runs/edge7-v500k-1w.out" 2>/dev/null || true); p4=$(grep -ac '^PASS' "$B/runs/edge7-v500k-4w.out" 2>/dev/null || true)
    [ "$p1" = 64 ] && [ "$p4" = 64 ] && ok=0
  fi
  cline edge_probe $ok "pass 1w=$p1 4w=$p4 (expect 64/64) | $(grep -a '^EDGE' "$B/runs/edge7-v500k-1w.out" 2>/dev/null | head -1 | cut -c1-120)"; }
{ ok=1; dtl=""
  if bash "$LAD" build dt7 "$T" "$PR/dt_probe.vs" > "$D/logs/consumer-dt-build.log" 2>&1; then
    bash "$LAD" run dt7 "$T" "$B/v500k.txt" 1 > /dev/null 2>&1
    dtl=$(grep -a '^DT ' "$B/runs/dt7-v500k-1w.out" 2>/dev/null | tr '\n' ' ' | cut -c1-220)
    echo "$dtl" | grep -q 'deferred? true' && echo "$dtl" | grep -q 'string? false' && ok=0
  fi
  cline dt_probe $ok "$dtl"; }
{ ( cd "$V" && timeout 300 ./bin/vs run "specs/fold-fix/probes/hint/m1.vs" ) > "$D/logs/consumer-hint-m1.log" 2>&1; m1rc=$?
  ( cd "$V" && timeout 300 ./bin/vs run "$S7/probes/m7_spell.vs" ) > "$D/logs/consumer-hint-m7.log" 2>&1; m7rc=$?
  spell=$(grep -a 'M7 xf-spell' "$D/logs/consumer-hint-m7.log" | head -1 | cut -c1-140)
  units=$(grep -a 'M7 chained' "$D/logs/consumer-hint-m7.log" | tr '\n' ' ' | cut -c1-200)
  ok=1; [ $m7rc = 0 ] && grep -aq 'M7 DONE' "$D/logs/consumer-hint-m7.log" && ! echo "$spell" | grep -q 'refuse' && ok=0
  cline hint_census $ok "m1 rc=$m1rc | $spell | $units"; }
{ ( cd "$V" && timeout 300 ./bin/vs run "specs/fold-fix/probes/hint/h2.vs" ) > "$D/logs/consumer-hint-h2.log" 2>&1; hrc=$?
  cline hint_h2 $([ $hrc = 0 ] && echo 0 || echo 1) "rc=$hrc | $(grep -a '^H2' "$D/logs/consumer-hint-h2.log" | tr '\n' ' ' | cut -c1-220)"; }
{ ( cd "$V" && timeout 300 ./bin/vs run "$S7/probes/h4_hints.vs" ) > "$D/logs/consumer-hint-h4.log" 2>&1; hrc=$?
  ok=1; [ $hrc = 0 ] && grep -aq 'H4 DONE' "$D/logs/consumer-hint-h4.log" && ok=0
  cline hint_h4 $ok "rc=$hrc | $(grep -a '^H4 r' "$D/logs/consumer-hint-h4.log" | tr '\n' ' ' | cut -c1-300)"; }
{ ok=1; idl=""
  if bash "$LAD" build idio7 "$T" "$V/bench/1brc/idiomatic_1brc_fold.vs" > "$D/logs/consumer-idio-build.log" 2>&1; then
    i1=$(bash "$LAD" run idio7 "$T" "$B/v500k.txt" 1); i4=$(bash "$LAD" run idio7 "$T" "$B/v500k.txt" 4)
    rh=$(grep -aE '^\{|^stations=' "$B/runs/cfast-v500k-1w.out" 2>/dev/null | shasum -a 256 | cut -d' ' -f1 | cut -c1-16)
    idl="500k 1w $(ns_of "$i1")ns 4w $(ns_of "$i4")ns hash $(hash_of "$i1") (cfast $rh)"
    [ "$(hash_of "$i1")" = "$rh" ] && [ "$(hash_of "$i4")" = "$rh" ] && ok=0
  fi
  cline idiomatic_fold $ok "$idl"; }
{ ok=1; lcs=""; why=""; od=""
  if bash "$LAD" build lc7 "$T" "$S7/probes/probe_loopcall.vs" > "$D/logs/consumer-lc-build.log" 2>&1; then
    bash "$LAD" run lc7 "$T" "$B/v500k.txt" 1 > /dev/null 2>&1
    lcs=$(grep -a '^LC ' "$B/runs/lc7-v500k-1w.out" 2>/dev/null | tr '\n' ' ' | cut -c1-300)
    echo "$lcs" | grep -q 'a==c true' && echo "$lcs" | grep -q 'b==d true' && echo "$lcs" | grep -q 'a==-b true' && ok=0
    VS_RUNG=why bash "$LAD" build lc7why "$T" "$S7/probes/probe_loopcall.vs" > /dev/null 2>&1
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

# ── 11. verdict ──────────────────────────────────────────────────────────────
say "CONSUMERS: $CPASS/$CTOTAL pass"
echo "PAIR7-VERDICT: builder $NEWB core $NEWC kernel 2a4912a5e198658c (pair6 kernel, unchanged) | $(cat "$D/land-speed-gate.txt") | consumers $CPASS/$CTOTAL pass | pair banked at $D/pair7"
say "DONE — pair 7 banked at $D/pair7 (nine files + kernel + runtime); the repro run's link/land untouched"

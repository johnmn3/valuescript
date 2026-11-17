#!/bin/bash
# build15-venue.sh — pair 15 = pair 14 + race-nk R1 (ROWMAP + ROWK1) + R2 (ROWMMAP) + R3 (ROWLET), the race lane's
# appliers verbatim (specs/fold-fix/pair15/, copied from 1brc-race-nice-keller specs/fold-fix/race-nk/{r1,r2,r3}).
# Base tree: pair14-build tip (pair 14 installed: builder 4c6b0ec5, core d485c624, kernel 533eb891, runtime 7173432c).
# ONE log: .pair15/logs/pair15.log (step logs alongside; every DIE lands in the one log).
# Resumable: MINT15-DONE / LAND15-DONE markers; re-running skips finished sections.
set -uo pipefail
T=$(cd "$(dirname "$0")/../../.." && pwd); R=$T; D=$T/.pair15; K=$T/src/vs/kernel/wasm; P15=$T/specs/fold-fix/pair15
export PATH=$T/node_modules/.bin:/home/hatch/.local/bin:$PATH
export TMPDIR=$D/tmp; mkdir -p $TMPDIR $D/logs
LOG=$D/logs/pair15.log
say(){ echo "[$(date +%H:%M:%S)] $*" | tee -a $LOG; }
die(){ say "DIE: $*"; exit 1; }
step(){ local n="$1" l="$2"; shift 2; say "== $n"; "$@" >$l 2>&1 || { tail -n 8 $l | tee -a $LOG; die "$n failed (log $l)"; }; say "   ok"; }

# ---------- 0. sanity ----------
grep -q 'PAIR14-SEQFIX' $T/src/vs/core.vs || die "core.vs lacks PAIR14-SEQFIX (wrong base tree?)"
grep -q 'PAIR13-ROWF1' $T/src/vs/analyzer.vs || die "analyzer.vs lacks PAIR13-ROWF1 (wrong tree?)"
grep -qE '^link\	1500\	' $T/toolchain/prices.tsv || die "prices.tsv link row is not 1500 (guard would kill the link at 2x533)"
KH=$(sha256sum $K/kernel.wasm | cut -c1-8); RH=$(sha256sum $K/runtime.wasm | cut -c1-8)
[ "$KH" = 533eb891 ] && [ "$RH" = 7173432c ] || die "installed kernel/runtime lineage unexpected: $KH/$RH"
BUILDER_SHA=$(sha256sum $K/valuescript.wasm | cut -d' ' -f1)
[ "${BUILDER_SHA:0:8}" = 4c6b0ec5 ] || die "installed builder is not pair 14's (4c6b0ec5): ${BUILDER_SHA:0:8}"
say "sanity ok; lineage builder ${BUILDER_SHA:0:8} (pair 14), kernel $KH, runtime $RH"

# ---------- 0.5 the race lane's appliers, verbatim, in their order ----------
if grep -q 'RACE-NK-R3' $T/src/vs/analyzer.vs; then
  say "appliers already applied (RACE-NK-R3 present) — skipping"
else
  step APPLY-ROWMAP-RT $D/logs/apply-rowmap-rt.log python3 $P15/apply_rowmap_rt.py $T/src/vs/kernel/wasm/program_runtime.vs
  step APPLY-ROWMAP-CORE $D/logs/apply-rowmap-core.log python3 $P15/apply_rowmap_core.py $T
  step APPLY-ROW-AN $D/logs/apply-row-an.log python3 $P15/apply_row_an.py $T
  step APPLY-ROWMAP-AN $D/logs/apply-rowmmap-an.log python3 $P15/apply_rowmmap_an.py $T
  step APPLY-ROWLET-AN $D/logs/apply-rowlet-an.log python3 $P15/apply_rowlet_an.py $T
fi
grep -q 'RACE-NK-ROWMAP' $T/src/vs/kernel/wasm/program_runtime.vs || die "program_runtime.vs lacks RACE-NK-ROWMAP"
grep -q 'RACE-NK-ROWMAP' $T/src/vs/core.vs || die "core.vs lacks RACE-NK-ROWMAP declare"
grep -q 'RACE-NK-R1' $T/src/vs/analyzer.vs || die "analyzer.vs lacks RACE-NK-R1"
grep -q 'RACE-NK-R2' $T/src/vs/analyzer.vs || die "analyzer.vs lacks RACE-NK-R2"
grep -q 'RACE-NK-R3' $T/src/vs/analyzer.vs || die "analyzer.vs lacks RACE-NK-R3"
say "appliers ok: ROWMAP (rt+core+an) + ROWK1 + ROWMMAP + ROWLET all marked"

# ---------- 1. mint loop (value side) ----------
FILES="src/vs/reader.vs=src/vs/reader.vs src/vs/ir.vs=src/vs/ir.vs src/vs/analyzer_scope.vs=src/vs/analyzer_scope.vs src/vs/macros.vs=src/vs/macros.vs src/vs/analyzer.vs=src/vs/analyzer.vs src/vs/core.vs=src/vs/core.vs src/vs/jit/wasm_numtype.vs=src/vs/jit/wasm_numtype.vs src/vs/jit/wasm_builder.vs=src/vs/jit/wasm_builder.vs src/vs/jit/runtime_abi.vs=src/vs/jit/runtime_abi.vs src/vs/wasm/backend.vs=src/vs/wasm/backend.vs src/vs/wasm/encode.vs=src/vs/wasm/encode.vs src/vs/compiler_utils.vs=src/vs/compiler_utils.vs src/vs/jit_wasm.vs=src/vs/jit_wasm.vs"
if [ -f $D/MINT15-DONE ]; then
  say "mint already banked (MINT15-DONE) — skipping"
else
  [ -d $D/records15 ] || cp -a $T/records $D/records15
  ok=0
  for round in 1 2 3 4; do
    rm -rf $D/mint-work$round
    ( cd $T && python3 toolchain/mint-records $D/mint-work$round $D/records15 --into-existing --serial $FILES ) >$D/logs/mint$round.log 2>&1 || true
    grep -q 'RECORDS-CHECK: definitions' $D/logs/mint$round.log || { tail -n 8 $D/logs/mint$round.log | tee -a $LOG; die "mint round $round produced no records check"; }
    DB=$(grep -oE '· doubled [0-9]+' $D/logs/mint$round.log | grep -oE '[0-9]+' | tail -n1)
    NK=$(grep 'RECORDS-STALE' $D/logs/mint$round.log | grep -vc 'vs\.kernel\.wasm\.')
    say "mint round $round: doubled=$DB non-kernel-stale-lines=$NK"
    [ "$DB" = 0 ] || die "mint gate: doubled=$DB (want 0)"
    if [ "$NK" = 0 ]; then ok=1; break; fi
  done
  [ "$ok" = 1 ] || die "mint did not settle in 4 rounds (non-kernel stales remain)"
  rm -rf $T/records && cp -a $D/records15 $T/records
  touch $D/MINT15-DONE
  say "mint settled; records installed"
fi

# ---------- 2. final records gate (+ kernel re-encode; program_runtime source changed) ----------
gate(){
  ( cd $T && python3 toolchain/records.py check records ) >$D/logs/records-gate.log 2>&1 || true
  GATE_ST=$(grep -oE '· stale [0-9]+' $D/logs/records-gate.log | grep -oE '[0-9]+' | head -n1)
  GATE_DB=$(grep -oE '· doubled [0-9]+' $D/logs/records-gate.log | grep -oE '[0-9]+' | head -n1)
  GATE_NK=$(grep 'RECORDS-STALE' $D/logs/records-gate.log | grep -vc 'vs\.kernel\.wasm\.')
  GATE_ST=${GATE_ST:-999}; GATE_DB=${GATE_DB:-999}
  echo "[$(date +%H:%M:%S)] records gate: stale=$GATE_ST doubled=$GATE_DB non-kernel-stale-lines=$GATE_NK" >> $LOG
  [ "$GATE_DB" = 0 ] && [ "$GATE_NK" = 0 ]
}
gate; ST=$GATE_ST
[ "$GATE_NK" = 0 ] || die "records gate: non-kernel stales after mint (re-encode cannot fix those)"
if [ "$ST" != 0 ]; then
  say "kernel stales present ($ST) — running the SCAN re-encode (parity is the judge)"
  W2W=""
  for cand in "$T/node_modules/.bin/wat2wasm" /tmp/wabt139/node_modules/.bin/wat2wasm "$(command -v wat2wasm || true)"; do
    [ -n "$cand" ] && [ -x "$cand" ] && { W2W=$cand; break; }
  done
  [ -n "$W2W" ] || die "wat2wasm not found (clone node_modules, /tmp/wabt139, PATH all missed)"
  FLAGS=""; for f in --enable-exceptions --enable-threads --enable-bulk-memory --enable-saturating-float-to-int --enable-sign-extension --enable-mutable-globals; do
    $W2W --help 2>&1 | grep -q -- "$f" && FLAGS="$FLAGS $f"; done
  step KERNEL-ENCODE-COMPILE $D/logs/enc-compile.log bash -c "cd $T && bin/vs compile toolchain/kernel-encode.vs -o $D/kernel-encode.wasm"
  reencode(){
    local RW=.work/pair15-$3 W=$T/.work/pair15-$3; rm -rf $W; mkdir -p $W
    step "CENSUS-$3" $D/logs/census-$3.log bash -c "cd $T && KERNEL_CENSUS_CHUNK=16 bash toolchain/kernel-census $1 k1 $D/kernel-encode.wasm $RW/plan"
    step "DSL-EMIT-$3" $D/logs/emit-$3.log bash -c "cd $T && KERNEL_KEYSTREAM=1 bash toolchain/dsl-emit $RW/plan/wat-port.wasm $1 $RW/ref.wat $RW/emitw"
    step "WAT2WASM-$3" $D/logs/wat2wasm-$3.log $W2W $FLAGS -o $W/rt.wasm $W/ref.wat
    step "PARITY-$3" $D/logs/parity-$3.log bash -c "cd $T && python3 toolchain/kernel-encode-parity $RW/rt.wasm $RW/plan/encode.out"
    rm -rf $W/krec
    step "KERNEL-RECORDS-$3" $D/logs/kernel-records-$3.log bash -c "cd $T && python3 toolchain/kernel-records $1 $2 $RW/plan $RW/plan/encode.out $BUILDER_SHA $RW/krec"
    grep -q 'KERNEL-RECORDS:' $D/logs/kernel-records-$3.log || die "kernel-records for $3 printed no KERNEL-RECORDS line"
    rm -rf $T/records/$2 && cp -a $W/krec/$2 $T/records/$2 || die "kernel-records install failed for $3"
    say "kernel records installed for $2"
  }
  reencode src/vs/kernel/wasm/program_runtime.vs vs.kernel.wasm.program-runtime program_runtime
  reencode src/vs/kernel/wasm/boot.vs vs.kernel.wasm.boot boot
  reencode src/vs/kernel/wasm/vars.vs vs.kernel.wasm.vars vars
  gate || die "records gate has non-kernel stales or doubled after re-encode"
  [ "$GATE_ST" = 0 ] || die "records gate still stale=$GATE_ST after re-encode (want 0)"
fi
say "records gate settled: stale 0 / doubled 0"

# ---------- 3. source commit ----------
( cd $T && git add -A -- src/vs/analyzer.vs src/vs/core.vs src/vs/kernel/wasm/program_runtime.vs specs/fold-fix/pair15 && (git diff --cached --quiet || git commit -q -m "pair15 build: race-nk R1 ROWMAP+ROWK1, R2 ROWMMAP, R3 ROWLET over pair 14 (heron)") ) >$D/logs/git.log 2>&1 \
  || { tail -n 5 $D/logs/git.log | tee -a $LOG; die "source commit failed"; }
C=$(cd $T && git rev-parse HEAD); say "source commit: ${C:0:9}"

# ---------- 4. link + land ----------
if [ -f $D/LAND15-DONE ]; then
  say "link+land already banked (LAND15-DONE) — skipping"
else
  step LINKSTREAM $D/logs/linkstream.log bash -c "cd $T && python3 toolchain/records.py linkstream records $D/stream"
  step BYFORM-LINK $D/logs/byform-link.log bash -c "cd $T && KERNEL_KEYSTREAM=1 bash toolchain/byform-link $D/link $D/stream"
  ( cd $T && bash toolchain/byform-land $D/link $C ) >$D/logs/byform-land.log 2>&1 \
    || { tail -n 8 $D/logs/byform-land.log | tee -a $LOG; die "byform-land failed"; }
  grep -qE 'SPEED-GATE:.*-> PASS' $D/logs/byform-land.log || { grep 'SPEED-GATE' $D/logs/byform-land.log | tee -a $LOG; die "speed gate did not pass"; }
  say "$(grep 'SPEED-GATE' $D/logs/byform-land.log | head -n1)"
  touch $D/LAND15-DONE
fi

# ---------- 5. install pair 15 ----------
mkdir -p $D/pair15
cp $D/link/land/valuescript.wasm $D/link/land/valuescript.symtab $D/link/land/valuescript.names $D/link/land/valuescript.manifest.json \
   $D/link/land/valuescript-core.wasm $D/link/land/valuescript-core.symtab $D/link/land/valuescript-core.names \
   $D/link/land/valuescript-core.manifest.json $D/link/land/valuescript-core.modules $D/pair15/
cp $K/kernel.wasm $K/runtime.wasm $D/pair15/
( cd $D/pair15 && sha256sum * > MANIFEST.sha256 )
cp $D/pair15/valuescript.wasm $D/pair15/valuescript.symtab $D/pair15/valuescript.names $D/pair15/valuescript.manifest.json \
   $D/pair15/valuescript-core.wasm $D/pair15/valuescript-core.symtab $D/pair15/valuescript-core.names \
   $D/pair15/valuescript-core.manifest.json $D/pair15/valuescript-core.modules $K/
say "pair15 installed: $(cd $D/pair15 && sha256sum valuescript.wasm valuescript-core.wasm kernel.wasm runtime.wasm | awk '{print substr($1,1,8), $2}' | tr '\n' ' ')"

# ---------- 6. verify: vanilla ROW armed + ROWMAP referenced ----------
step COMPILE-VANILLA $D/logs/compile-vanilla.log bash -c "cd $T && bin/vs compile specs/fold-fix/probes/vanilla_stream.vs -o $D/vanilla15.wasm"
grep -aq '__row-run' $D/vanilla15.wasm || die "ROW did not arm on vanilla with pair 15"
grep -aq 'rt-row-map' $D/vanilla15.names || die "rt-row-map not referenced in compiled vanilla (ROWMAP not live)"
say "vanilla compiles with pair 15: ROW ARMED, rt-row-map referenced"
say "PAIR15 BUILD COMPLETE"

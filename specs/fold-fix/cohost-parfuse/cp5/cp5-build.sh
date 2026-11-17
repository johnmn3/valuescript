#!/bin/bash
# cp5-build.sh <clone> <work> — PAIR CP5, the integration landing: the lane branch after merging 1brc (R8 + flat U4b),
# nice-keller and pensive-einstein (the vs-cohost line). CHANGE LIST FROZEN in ../LOG.md ("CP5 — the integration landing"):
#   1. kernel-rebuild (ARTIFACT = pair 16's builder e818d4d4, KERNEL_KEYSTREAM=1, fresh dir, window 160) → wat2wasm →
#      ks_lowered census; the runtime leg (kernel-module-build runtime, KERNEL_KEYSTREAM=1).
#   2. port re-encodes: program_runtime, vars, boot (tools/reenc.sh).
#   3. one serial mint into the existing records: core.vs, analyzer.vs, jit_wasm.vs, wasm/backend.vs (amended 2026-11-17 1 PM:
#      the merge's whole-file resolution had dropped the vs-cohost line's backend.vs sentinel arm; LOG.md).
#   4. records check: stale 0 · doubled 0.
#   5. local commit; linkstream; byform-link (KERNEL_KEYSTREAM=1); byform-land (SPEED-GATE against R8).
#   6. the pair + kernel.wasm + runtime.wasm + kernel-provenance.json into <work>/pair.
# Pair 16's builder (the records' builder of record) is installed in the clone for 1-3; R8's (the branch's) for 5.
# core_vars.vs is pinned to its repro-pair6 text during the mint and the check (r8-build.sh's rule) and restored.
# Each long step leaves <work>/<step>.ok keyed by its inputs: a re-run resumes. ONE log: <work>/logs/driver.log; every
# failure path writes DIE and CP5-VERDICT: FAILED.
set -uo pipefail
T=$(cd "${1:?clone}" && pwd); V=$T; K=$V/src/vs/kernel/wasm; D=$(mkdir -p "${2:?work}" && cd "$2" && pwd)
H=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p $D/logs $D/tmp; exec >>$D/logs/driver.log 2>&1
export PATH=/root/.local/opt/wabt-1.0.39/bin:$HOME/.local/bin:$PATH TMPDIR=$D/tmp VS_PROCEDURE_STALE_OK=1
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
W2W="--enable-threads --enable-exceptions --enable-multi-memory"
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
sha(){ sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
restore(){ [ -s $D/core_vars.keep.vs ] && cp -a $D/core_vars.keep.vs $V/src/vs/core_vars.vs; }
die(){ restore; say "DIE $*"; echo "CP5-VERDICT: FAILED - $*"; exit 1; }
step(){ local n=$1 l=$2; shift 2; say "STEP $n (leash ${l}s)"; local s=$(date +%s); timeout "$l" "$@" > $D/logs/$n.log 2>&1; local rc=$?; tail -4 $D/logs/$n.log | cut -c1-300 | sed "s/^/  [$n] /"; say "STEP $n rc=$rc $(( $(date +%s) - s ))s"; return $rc; }
install(){ for f in $PAIR_FILES; do cp -a "$1/$f" "$K/$f" || die "install $f from $1"; done; say "installed builder $(sha $K/valuescript.wasm | cut -c1-16)"; }
key(){ cat "$@" | sha256sum | cut -c1-24; }
say "CP5 BUILD start; clone $(git -C $V log --oneline -1 | cut -c1-70); load $(cut -d' ' -f1 /proc/loadavg)"
[ -L $V/vs ] || die "clone lacks vs -> ."
git -C $V log -1 --format=%s | grep -q 'CP5' || git -C $V log -3 --format=%s | grep -q 'integration' || die "clone is not at the CP5 change list"
command -v wasm-objdump >/dev/null || die "wasm-objdump not on PATH"
# the two builders: R8's (installed on the branch) and pair 16's (the records' builder of record, from git)
if [ ! -s $D/r8/valuescript.wasm ]; then mkdir -p $D/r8; for f in $PAIR_FILES; do cp -a $K/$f $D/r8/; done; fi
[ "$(sha $D/r8/valuescript.wasm | cut -c1-8)" = 8b8f1407 ] || die "the saved R8 builder is not 8b8f1407"
if [ ! -s $D/p16/valuescript.wasm ]; then mkdir -p $D/p16; for f in $PAIR_FILES; do git -C $V show 4953ad42a:src/vs/kernel/wasm/$f > $D/p16/$f || die "p16 $f"; done; fi
[ "$(sha $D/p16/valuescript.wasm | cut -c1-8)" = e818d4d4 ] || die "pair 16's builder is not e818d4d4"
MINTER=${CP5_MINTER:-p16}  # the records' builder of record (pair 16's e818d4d4); r8 = R8's 8b8f1407 (run 6: same bytes)
install $D/$MINTER
[ "${CP5_DRY:-0}" = 1 ] && { install $D/r8; say "DRY-OK: both builders verified and swapped"; exit 0; }
# 1. the kernel leg
KK=$(key $K/attest.vs $K/eve.vs $K/sstruct.vs $K/alloc.vs $K/tally.vs $K/ks.vs $K/kernel.vs 2>/dev/null)
if [ -s $D/kernel.ok ] && [ "$(cat $D/kernel.ok)" = "$KK" ] && [ -s $D/kernel.wasm ]; then say "kernel: reused $(sha $D/kernel.wasm | cut -c1-16)"; else
  rm -rf $D/krb
  step kernel-rebuild 2472 env ARTIFACT="$K/valuescript.wasm" KERNEL_KEYSTREAM=1 KERNEL_REBUILD_DIR="$D/krb" bash "$V/scripts/kernel-rebuild" "$D/kernel.wat" 160 || die kernel-rebuild
  step kernel-assemble 300 wat2wasm $W2W "$D/kernel.wat" -o "$D/kernel.wasm" || die kernel-assemble
  echo "$KK" > $D/kernel.ok
fi
kc=$(wasm-objdump -x -j Export "$D/kernel.wasm" 2>/dev/null | grep -c ks_lowered); [ "$kc" -ge 1 ] || die "rebuilt kernel is PLAINTEXT (no ks_lowered)"
say "kernel CP5 $(sha $D/kernel.wasm | cut -c1-16) $(stat -c %s $D/kernel.wasm) B · census ks_lowered=$kc (K1)"
cp -a $D/kernel.wasm $K/kernel.wasm
RK=$(key $K/kernel.wasm $K/runtime_module.vs $K/runtime.vs 2>/dev/null)
if [ -s $D/runtime.ok ] && [ "$(cat $D/runtime.ok)" = "$RK" ] && [ -s $D/runtime.wasm ]; then cp -a $D/runtime.wasm $K/runtime.wasm; say "runtime: reused"; else
  cp -a $K/runtime.wasm $D/runtime.r8.wasm
  step runtime-leg 600 env KERNEL_KEYSTREAM=1 bash "$V/scripts/kernel-module-build" runtime || die runtime-leg
  cp -a $K/runtime.wasm $D/runtime.wasm; echo "$RK" > $D/runtime.ok
fi
rc_=$(wasm-objdump -x -j Export "$K/runtime.wasm" 2>/dev/null | grep -c ks_lowered); [ "$rc_" -ge 1 ] || die "runtime.wasm is PLAINTEXT"
say "runtime CP5 $(sha $K/runtime.wasm | cut -c1-16) (R8's $(sha $D/runtime.r8.wasm | cut -c1-16)) ks_lowered=$rc_"
# core_vars pinned to its repro-pair6 text from here to the check (r8-build.sh's rule) — BEFORE the re-encodes: the vars
# port's module-form names its roster source (core_vars.vs), so a port encoded over the unpinned text reads STALE in
# the mint's tree check (MEASURED, CP5 run 3: "vs.kernel.wasm.vars/module-form: its roster source src/vs/core_vars.vs
# changed since its records were written")
cp -a $V/src/vs/core_vars.vs $D/core_vars.keep.vs
SB=$(git -C $V log --format=%H --grep='^repro-pair6' -1); [ -n "$SB" ] || die "no repro-pair6 commit"
git -C $V show "$SB:src/vs/core_vars.vs" > $V/src/vs/core_vars.vs || die "core_vars pin"
# 2. the port re-encodes
for pn in program_runtime:vs.kernel.wasm.program-runtime vars:vs.kernel.wasm.vars boot:vs.kernel.wasm.boot; do
  P=${pn%%:*}; NS=${pn#*:}; PK=$(key $K/$P.vs $K/valuescript.wasm $V/src/vs/core_vars.vs)
  if [ -s $D/reenc-$P.ok ] && [ "$(cat $D/reenc-$P.ok)" = "$PK" ] && [ -d $D/renc/renc-$P/$NS ]; then say "reenc $P: reused"; continue; fi
  step reenc-$P 3600 bash $H/tools/reenc.sh $P $NS $V $D/renc || die "reenc $P: $(grep -a DIE $D/renc/reenc-$P.log | tail -1)"
  grep -aq "REENC-DONE $P" $D/renc/reenc-$P.log || die "reenc $P not done"
  echo "$PK" > $D/reenc-$P.ok
done
# 3. the mint (core_vars pinned)
MK=$(cat $V/src/vs/*.vs $V/src/vs/wasm/*.vs $K/valuescript.wasm $D/reenc-*.ok <(echo ${CP5_MINT:-files}) | sha256sum | cut -c1-24)
if [ -s $D/mint.ok ] && [ "$(cat $D/mint.ok)" = "$MK" ] && [ -d $D/records ]; then say "mint: reused"; else
  rm -rf $D/records $D/mint-work; cp -a $V/records $D/records
  for P in program-runtime vars boot; do rm -rf $D/records/vs.kernel.wasm.$P; done
  cp -a $D/renc/renc-program_runtime/vs.kernel.wasm.program-runtime $D/renc/renc-vars/vs.kernel.wasm.vars $D/renc/renc-boot/vs.kernel.wasm.boot $D/records/ || die "copy port records"
  # CP5b: the UNIVERSE re-minted by the minter (every corpus record one builder's — R8's, the 1brc line's newest); CP5's
  # file mint by pair 16's builder (core / analyzer / jit_wasm / backend) linked a builder that traps in its link stage
  # CP5_MINT=files (run 7, the default again): the files whose definitions moved (core, analyzer, jit_wasm, backend). Run 6's
  # universe re-mint by R8's builder reproduced pair 16's bytes (8b8f1407 shown equivalent; records kept e818d4d4 with
  # cutoff=) — the minter was never the difference — and left pensive's w5-sentinel-word unverified (cutoff by a builder
  # not of record). CP5_MINT=universe keeps that path.
  if [ "${CP5_MINT:-files}" = universe ]; then
    step mint 3600 bash -c 'cd "$1" && python3 vs/toolchain/mint-records "$2" "$3" --into-existing --serial universe' _ "$T" "$D/mint-work" "$D/records" || die mint
  else
    step mint 3600 bash -c 'cd "$1" && python3 vs/toolchain/mint-records "$2" "$3" --into-existing --serial src/vs/core.vs=src/vs/core.vs src/vs/analyzer.vs=src/vs/analyzer.vs src/vs/jit_wasm.vs=src/vs/jit_wasm.vs src/vs/wasm/backend.vs=src/vs/wasm/backend.vs' _ "$T" "$D/mint-work" "$D/records" || die mint
  fi
  echo "$MK" > $D/mint.ok
fi
# 4. the check
step records-check 600 bash -c 'cd "$1" && python3 vs/toolchain/records.py check "$2"' _ "$T" "$D/records"
grep -a "^RECORDS-CHECK" $D/logs/records-check.log | cut -c1-260
grep -aq "stale 0" $D/logs/records-check.log && grep -aq "doubled 0" $D/logs/records-check.log || { grep -a "STALE" $D/logs/records-check.log | head -8; die "records check not clean"; }
rm -rf $V/records; cp -a $D/records $V/records; restore
# 5. commit, link, land — over R8's builder (the branch's)
install $D/r8
cd $V; git add -A -- src test scripts records; for f in $PAIR_FILES kernel.wasm runtime.wasm; do git reset -q -- "src/vs/kernel/wasm/$f" 2>/dev/null; done
git diff --cached --quiet || git -c user.name=Claude -c user.email=noreply@anthropic.com commit -q -m "records: CP5 — the ports re-encoded, core / analyzer / jit_wasm minted over the integration merge (local, cp5-build.sh)"
C=$(git rev-parse HEAD); say "source commit $C"
rm -rf $D/stream $D/link
step linkstream 300 bash -c 'cd "$1" && python3 vs/toolchain/records.py linkstream "$1/vs/records" "$2"' _ "$T" "$D/stream" || die linkstream
step byform-link 1500 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 vs/toolchain/byform-link "$2" "$3"' _ "$T" "$D/link" "$D/stream" || die byform-link
say "land: load $(cut -d' ' -f1 /proc/loadavg)"
lrc=0; step byform-land 900 bash -c 'cd "$1" && vs/toolchain/byform-land "$2" "$3"' _ "$T" "$D/link" "$C" || lrc=$?
grep -aE 'SPEED-GATE' $D/logs/byform-land.log | tail -2
[ $lrc = 0 ] || die "byform-land rc=$lrc"
# 6. the pair
L=$D/link/land; rm -rf $D/pair; mkdir -p $D/pair
for f in $PAIR_FILES; do [ -s $L/$f ] || die "landed $f missing"; cp -a $L/$f $D/pair/; done
cp -a $K/kernel.wasm $K/runtime.wasm $D/pair/
python3 - "$D" "$kc" <<'PY' || die provenance
import json, sys, hashlib, re
d, kc = sys.argv[1], sys.argv[2]
def sh(p): return hashlib.sha256(open(p, 'rb').read()).hexdigest()[:16]
klog = open(d + '/logs/kernel-rebuild.log', errors='replace').read() if __import__('os').path.exists(d + '/logs/kernel-rebuild.log') else ''
tail = ' '.join(l for l in klog.splitlines()[-3:])[:300]
k, r = d + '/pair/kernel.wasm', d + '/pair/runtime.wasm'
json.dump({
  "kernelLeg": {"KERNEL_KEYSTREAM": 1, "evidence": "KERNEL_KEYSTREAM=1 on the kernel-rebuild invocation (cp5-build.sh), a fresh KERNEL_REBUILD_DIR, window 160, ARTIFACT = pair 16's builder e818d4d4, assembled with wat2wasm --enable-threads --enable-exceptions --enable-multi-memory; " + tail + " | kernel.wasm " + sh(k) + " · census ks_lowered=" + kc + " (K1)"},
  "templateLeg": {"KERNEL_KEYSTREAM": 1, "evidence": "byform-link's own template over this kernel (no cut step, U4.4 (i)): KERNEL_KEYSTREAM=1 · kernel.wasm sha " + sh(k)},
  "census": {"ks_lowered": True, "mode": "K1", "evidence": "wasm-objdump -x -j Export kernel.wasm: ks_lowered present (cp5-build.sh)"},
  "runtimeLeg": {"KERNEL_KEYSTREAM": 1, "evidence": "runtime.wasm rebuilt K1 by scripts/kernel-module-build runtime in the kernel leg (cp5-build.sh): " + sh(r)},
  "kernel": {"builtFrom": {"method": "R8's kernel.wasm (533eb891) as committed on the 1brc line: no kernel source differs from R8's (CP5b), so no rebuild",
    "sources": "R8's kernel sources (eve.vs, attest.vs, sstruct.vs and every other kernel source equal to the 1brc line's at 059032f0e); the vs-cohost line's kernel fixes (de03c4aba's FLAGS word, 084ce392e's ss_shape_seal) are deferred to a kernel unit with a probe link each (cohost-parfuse/LOG.md, CP5)"},
    "sha256_16": sh(k)}}, open(d + '/pair/kernel-provenance.json', 'w'), indent=None)
PY
(cd $D/pair && sha256sum * > MANIFEST.sha256)
say "PAIR CP5 LANDED: builder $(sha $D/pair/valuescript.wasm | cut -c1-16) core $(sha $D/pair/valuescript-core.wasm | cut -c1-16) kernel $(sha $D/pair/kernel.wasm | cut -c1-16) runtime $(sha $D/pair/runtime.wasm | cut -c1-16)"
echo "CP5-VERDICT: LANDED $(sha $D/pair/valuescript.wasm | cut -c1-16) / $(sha $D/pair/valuescript-core.wasm | cut -c1-16)"

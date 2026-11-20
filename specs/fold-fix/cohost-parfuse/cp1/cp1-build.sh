#!/bin/bash
# cp1-build.sh — PAIR CP1 = pair 16 (1brc trunk; race-nk R4's builder e818d4d4, core 49fd72fe, kernel 533eb891) + U1
# (analyzer: THE CORE NAMESPACES — cohost.core reads as clojure.core in F1's walk and the ROW site).
#
# The branch's records/ are not pair 16's lineage (records.py check: stale 121, the same 121 race-nk measured at
# 4b90c246; 1brc and this branch carry identical records, last written at the seed 6ef1d7ca0). So the records are
# refreshed by race-nk's recipe (the dispatch's "refresh recipe"; race-nk r1/r1-build.sh + tools/reenc.sh): a universe
# mint of the 13 corpus files with the installed pair-16 builder (U1's analyzer.vs included — one mint carries both),
# the stale kernel ports re-encoded (boot, program_runtime, vars; vars with core_vars at its repro-pair6 pin), the
# records check stale 0 · doubled 0, the local source commit, linkstream, byform-link (KERNEL_KEYSTREAM=1), byform-land
# (its SPEED-GATE against the committed pair 16 — run alone on an idle box).
#
# FROZEN CHANGE LIST (rule 22): records refresh + U1 (fe2e2a544, amended 770fc7da4: cohost.string) + the :vs reader feature (f484f35dd, cherry-picked; restart 8:33 PM ET). Nothing else.
#
# usage: cp1-build.sh <clone> <work>      (clone: a worktree of the branch at fe2e2a544 or later, with vs -> .)
#        CP1_MINI=1 cp1-build.sh …        the miniature: preconditions, the pins, a one-file mint (reader.vs), one
#                                         re-encode's first step — every section's commands once, ~1-2 min
# ONE log: <work>/logs/driver.log. Every failure path writes `DIE …` and `CP1-VERDICT: FAILED`.
set -uo pipefail
T=$(cd "${1:?clone}" && pwd); V=$T; K=$V/src/vs/kernel/wasm; D=$(mkdir -p "${2:?work}" && cd "$2" && pwd)
MINI=${CP1_MINI:-0}
mkdir -p $D/logs $D/tmp; exec >>$D/logs/driver.log 2>&1
export PATH=/root/.local/opt/wabt-1.0.39/bin:$PATH TMPDIR=$D/tmp VS_PROCEDURE_STALE_OK=1
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
die(){ restore 2>/dev/null; say "DIE $*"; echo "CP1-VERDICT: FAILED - $*"; exit 1; }
sha(){ sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
step(){ local n=$1 l=$2; shift 2; say "STEP $n (leash ${l}s)"; timeout "$l" "$@" > $D/logs/$n.log 2>&1; local rc=$?; tail -4 $D/logs/$n.log | cut -c1-300 | sed "s/^/  [$n] /"; say "STEP $n rc=$rc"; return $rc; }
say "CP1 BUILD start (mini=$MINI); clone $(git -C $V log --oneline -1 | cut -c1-70); load $(cut -d' ' -f1 /proc/loadavg)"
# 0. preconditions
[ -L $V/vs ] || die "clone lacks vs -> ."
[ "$(sha $K/valuescript.wasm | cut -c1-8)" = e818d4d4 ] || die "installed builder is not pair 16's"
[ "$(sha $K/valuescript-core.wasm | cut -c1-8)" = 49fd72fe ] || die "installed core is not pair 16's"
[ "$(sha $K/kernel.wasm | cut -c1-8)" = 533eb891 ] || die "installed kernel is not pair 16's"
grep -q '(defn f1-core-ns-name? ' $V/src/vs/analyzer.vs || die "U1 absent from the clone's analyzer.vs"
command -v wat2wasm >/dev/null && [ "$(wat2wasm --version)" = 1.0.39 ] || die "wabt 1.0.39 not on PATH"
[ -x $V/term/hosts/c/vs-embed ] || cp -a /home/user/valuescript/term/hosts/c/vs-embed $V/term/hosts/c/vs-embed || die "no vs-embed"
# 1. core_vars at its repro-pair6 pin for the mint, the vars re-encode and the check
cp -a $V/src/vs/core_vars.vs $D/core_vars.keep.vs
SB=$(git -C $V log --format=%H --grep='^repro-pair6' -1); [ -n "$SB" ] || die "no repro-pair6 commit"
git -C $V show "$SB:src/vs/core_vars.vs" > $V/src/vs/core_vars.vs || die "core_vars pin"
restore(){ cp -a $D/core_vars.keep.vs $V/src/vs/core_vars.vs; }
say "core_vars pinned to repro-pair6 ${SB:0:9}"
# 2. the universe mint (serial, the reference path), reused when its inputs are unchanged
MK="$(cat $V/src/vs/{reader,ir,analyzer_scope,macros,analyzer,core,jit_wasm,compiler_utils}.vs $V/src/vs/jit/*.vs $V/src/vs/wasm/{backend,encode}.vs $V/src/vs/core_vars.vs | sha256sum | cut -c1-16) $(sha $K/valuescript.wasm | cut -c1-16)"
if [ "$MINI" = 1 ]; then
  rm -rf $D/mini-root; step mint-mini 900 bash -c 'cd "$1" && python3 vs/toolchain/mint-records "$2" "$3" --serial src/vs/reader.vs=src/vs/reader.vs' _ "$T" "$D/mini-work" "$D/mini-root" || die mint-mini
elif [ -s $D/mint.ok ] && [ "$(cat $D/mint.ok)" = "$MK" ]; then say "universe mint: reused ($MK)"; else
  rm -rf $D/root $D/mint.ok
  step mint-universe 3600 bash -c 'cd "$1" && python3 vs/toolchain/mint-records "$2" "$3" --serial universe' _ "$T" "$D/mint-work" "$D/root" || die mint-universe
  echo "$MK" > $D/mint.ok
fi
# 3. the kernel-port re-encodes (race-nk tools/reenc.sh's recipe, verbatim steps), each reused when its source is unchanged
W2W="--enable-threads --enable-exceptions --enable-multi-memory"
B=$(sha $K/valuescript.wasm)
reenc(){ local P=$1 NS=$2 w=".work/cp1-$1" k="$(sha $V/src/vs/kernel/wasm/$1.vs | cut -c1-16) $(sha $V/src/vs/core_vars.vs | cut -c1-16) ${B:0:16}"
  if [ -s $D/renc-$P.ok ] && [ "$(cat $D/renc-$P.ok)" = "$k" ]; then say "reenc $P: reused"; return 0; fi
  rm -rf "$V/$w"; mkdir -p "$V/$w"
  if [ ! -s $D/kernel-encode.wasm ]; then
    step compile-encode 900 bash -c 'cd "$1" && vs/bin/vs compile vs/toolchain/kernel-encode.vs -o "$2"' _ "$T" "$D/kernel-encode.wasm" || die compile-encode
  fi
  [ "$MINI" = 1 ] && { say "mini: reenc $P stops after compile-encode"; return 0; }
  cp $D/kernel-encode.wasm "$V/$w/kernel-encode.wasm"
  step census-$P 3600 bash -c 'cd "$1" && KERNEL_CENSUS_CHUNK=16 bash toolchain/kernel-census "src/vs/kernel/wasm/$2.vs" k1 "$3/kernel-encode.wasm" "$3/plan"' _ "$V" "$P" "$w" || die census-$P
  grep -a -q "refused 0 · failed 0" $D/logs/census-$P.log || die "census $P not clean: $(tail -1 $D/logs/census-$P.log)"
  step ref-emit-$P 1800 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 bash toolchain/dsl-emit "$2/plan/wat-port.wasm" "src/vs/kernel/wasm/$3.vs" "$2/ref.wat" "$2/emitw"' _ "$V" "$w" "$P" || die ref-emit-$P
  local ncen nfunc; ncen=$(wc -l < "$V/$w/plan/defns"); nfunc=$(grep -ao '(func ' "$V/$w/ref.wat" | wc -l); say "reenc $P: census defns $ncen, ref.wat funcs $nfunc"
  [ "$nfunc" -ge "$ncen" ] || die "ref-emit $P wrote $nfunc funcs for $ncen defns"
  step ref-wasm-$P 300 bash -c 'cd "$1" && wat2wasm $3 "$2/ref.wat" -o "$2/ref.wasm"' _ "$V" "$w" "$W2W" || die ref-wasm-$P
  step parity-$P 600 bash -c 'cd "$1" && python3 toolchain/kernel-encode-parity "$2/ref.wasm" "$2/plan/encode.out"' _ "$V" "$w" || die parity-$P
  rm -rf $D/renc-$P; step records-$P 600 python3 $V/toolchain/kernel-records "$V/src/vs/kernel/wasm/$P.vs" "$NS" "$V/$w/plan" "$V/$w/plan/encode.out" "$B" "$D/renc-$P" || die records-$P
  [ -d "$D/renc-$P/$NS" ] || die "no $NS records written"
  echo "$k" > $D/renc-$P.ok; say "reenc $P: $(ls $D/renc-$P/$NS | wc -l) records"; }
reenc boot vs.kernel.wasm.boot
[ "$MINI" = 1 ] && { restore; say "MINI DONE: every section's first command ran"; echo "CP1-VERDICT: MINI-OK"; exit 0; }
reenc program_runtime vs.kernel.wasm.program-runtime
reenc vars vs.kernel.wasm.vars
# 4. the records tree: the universe + the three re-encoded ports + the tree's closures / slab-io; check stale 0 · doubled 0
rm -rf $D/records; cp -a $D/root $D/records
for ns in vs.kernel.wasm.closures vs.kernel.wasm.slab-io; do cp -a $V/records/$ns $D/records/ || die "copy $ns"; done
cp -a $D/renc-boot/vs.kernel.wasm.boot $D/renc-program_runtime/vs.kernel.wasm.program-runtime $D/renc-vars/vs.kernel.wasm.vars $D/records/ || die "copy re-encoded ports"
step records-check 900 bash -c 'cd "$1" && python3 vs/toolchain/records.py check "$2"' _ "$T" "$D/records"
grep -a "^RECORDS-CHECK" $D/logs/records-check.log | cut -c1-220
grep -aq "stale 0" $D/logs/records-check.log && grep -aq "doubled 0" $D/logs/records-check.log || { grep -a "STALE" $D/logs/records-check.log | head -8; die "records check not clean"; }
rm -rf $V/records; cp -a $D/records $V/records; restore
grep -q 'fold-cache-arm!' $V/src/vs/core_vars.vs || die "core_vars not restored"
# 5. the source commit (local to the clone): the refreshed records over fe2e2a544's sources
cd $V; git add -A -- records; git diff --cached --quiet || git -c user.name=Claude -c user.email=noreply@anthropic.com commit -q -m "records: the 1brc lineage refreshed (universe mint with pair-16 builder e818d4d4 + boot/program_runtime/vars re-encoded) and U1 minted (local, cp1-build.sh)"
C=$(git rev-parse HEAD); say "source commit $C"
# 6. link and land
rm -rf $D/stream $D/link
step linkstream 300 bash -c 'cd "$1" && python3 vs/toolchain/records.py linkstream "$1/vs/records" "$2"' _ "$T" "$D/stream" || die linkstream
step byform-link 3000 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 vs/toolchain/byform-link "$2" "$3"' _ "$T" "$D/link" "$D/stream" || die byform-link
say "land: load $(cut -d' ' -f1 /proc/loadavg) (the SPEED-GATE wants an idle box)"
lrc=0; step byform-land 3000 bash -c 'cd "$1" && vs/toolchain/byform-land "$2" "$3"' _ "$T" "$D/link" "$C" || lrc=$?
grep -aE 'SPEED-GATE' $D/logs/byform-land.log | tail -2
[ $lrc = 0 ] || die "byform-land rc=$lrc"
L=$D/link/land; rm -rf $D/pair; mkdir -p $D/pair
for f in $PAIR_FILES; do [ -s $L/$f ] || die "landed $f missing"; cp -a $L/$f $D/pair/; done
cp -a $K/kernel.wasm $K/runtime.wasm $D/pair/; (cd $D/pair && sha256sum * > MANIFEST.sha256)
say "PAIR CP1 LANDED: builder $(sha $D/pair/valuescript.wasm | cut -c1-16) core $(sha $D/pair/valuescript-core.wasm | cut -c1-16) kernel $(sha $D/pair/kernel.wasm | cut -c1-16) runtime $(sha $D/pair/runtime.wasm | cut -c1-16)"
echo "CP1-VERDICT: LANDED $(sha $D/pair/valuescript.wasm | cut -c1-16) / $(sha $D/pair/valuescript-core.wasm | cut -c1-16)"

#!/bin/bash
# cp4-build.sh <clone> <work> — PAIR CP4 = CP3 + DOSEQ HYGIENE (macros.vs build-for-loops: the loop temp doseq_seq__<d>, not
# seq__<d>, which the & destructuring walk also binds — (doseq [[k & a] coll] …) recurred on the item). Records-only:
# macros.vs minted serially over CP3's records; a stale dependent stops the build, named.
# as 06ad18b14: vs.reader's #vs/dialect directive arm learns "vs", so a VS_HOST_ROOTS source reads :vs and :default,
# never :clj). A records-only landing (procedure.md §3): reader.vs minted serially into CP1's records (this branch's
# records/, c327685f9 + the CP1 landing), the check, the local commit, linkstream, byform-link, byform-land (SPEED-GATE vs
# CP1). FROZEN CHANGE LIST (rule 22): that one form. The launcher halves (06ad18b14's read_dialect, 413296292's
# session-compile pieces) need no pair.
# Why: the cohost boot program's compile on CP1 stopped `the macro cohost.io/on-frame-host is not loaded` (rc 75, 1011 s,
# 9:38 PM ET) — cohost.io's #?(:clj …) block, the JVM's own code, read because a .cljc reads :clj; the collation lane
# measured the same on ce1145cd and landed this fix there (81635ea82).
# ONE log: <work>/logs/driver.log; every failure path writes DIE and CP4-VERDICT: FAILED.
set -uo pipefail
T=$(cd "${1:?clone}" && pwd); V=$T; K=$V/src/vs/kernel/wasm; D=$(mkdir -p "${2:?work}" && cd "$2" && pwd)
mkdir -p $D/logs $D/tmp; exec >>$D/logs/driver.log 2>&1
export PATH=/root/.local/opt/wabt-1.0.39/bin:$PATH TMPDIR=$D/tmp VS_PROCEDURE_STALE_OK=1
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
restore(){ [ -s $D/core_vars.keep.vs ] && cp -a $D/core_vars.keep.vs $V/src/vs/core_vars.vs; }
die(){ restore; say "DIE $*"; echo "CP4-VERDICT: FAILED - $*"; exit 1; }
sha(){ sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
step(){ local n=$1 l=$2; shift 2; say "STEP $n (leash ${l}s)"; timeout "$l" "$@" > $D/logs/$n.log 2>&1; local rc=$?; tail -4 $D/logs/$n.log | cut -c1-300 | sed "s/^/  [$n] /"; say "STEP $n rc=$rc"; return $rc; }
say "CP4 BUILD start; clone $(git -C $V log --oneline -1 | cut -c1-70); load $(cut -d' ' -f1 /proc/loadavg)"
[ -L $V/vs ] || die "clone lacks vs -> ."
[ "$(sha $K/valuescript.wasm | cut -c1-8)" = 6b1f181a ] || die "installed builder is not CP3's"
grep -q 'tmp-sym "doseq_seq__" depth' $V/src/vs/macros.vs || die "the doseq hygiene fix is absent from the clone"
cp -a $V/src/vs/core_vars.vs $D/core_vars.keep.vs
SB=$(git -C $V log --format=%H --grep='^repro-pair6' -1); [ -n "$SB" ] || die "no repro-pair6 commit"
git -C $V show "$SB:src/vs/core_vars.vs" > $V/src/vs/core_vars.vs || die "core_vars pin"
rm -rf $D/records; cp -a $V/records $D/records
step mint-macros 2400 bash -c 'cd "$1" && python3 vs/toolchain/mint-records "$2" "$3" --into-existing --serial src/vs/macros.vs=src/vs/macros.vs' _ "$T" "$D/mint-work" "$D/records" || die mint-macros
step records-check 900 bash -c 'cd "$1" && python3 vs/toolchain/records.py check "$2"' _ "$T" "$D/records"
grep -a "^RECORDS-CHECK" $D/logs/records-check.log | cut -c1-220
grep -aq "stale 0" $D/logs/records-check.log && grep -aq "doubled 0" $D/logs/records-check.log || { grep -a "STALE" $D/logs/records-check.log | head -8; die "records check not clean"; }
rm -rf $V/records; cp -a $D/records $V/records; restore
cd $V; git add -A -- records; git diff --cached --quiet || git -c user.name=Claude -c user.email=noreply@anthropic.com commit -q -m "records: macros.vs minted with doseq hygiene (CP4, local, cp4-build.sh)"
C=$(git rev-parse HEAD); say "source commit $C"
rm -rf $D/stream $D/link
step linkstream 300 bash -c 'cd "$1" && python3 vs/toolchain/records.py linkstream "$1/vs/records" "$2"' _ "$T" "$D/stream" || die linkstream
step byform-link 3000 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 vs/toolchain/byform-link "$2" "$3"' _ "$T" "$D/link" "$D/stream" || die byform-link
say "land: load $(cut -d' ' -f1 /proc/loadavg)"
lrc=0; step byform-land 3000 bash -c 'cd "$1" && vs/toolchain/byform-land "$2" "$3"' _ "$T" "$D/link" "$C" || lrc=$?
grep -aE 'SPEED-GATE' $D/logs/byform-land.log | tail -2
[ $lrc = 0 ] || die "byform-land rc=$lrc"
L=$D/link/land; rm -rf $D/pair; mkdir -p $D/pair
for f in $PAIR_FILES; do [ -s $L/$f ] || die "landed $f missing"; cp -a $L/$f $D/pair/; done
cp -a $K/kernel.wasm $K/runtime.wasm $D/pair/; (cd $D/pair && sha256sum * > MANIFEST.sha256)
say "PAIR CP4 LANDED: builder $(sha $D/pair/valuescript.wasm | cut -c1-16) core $(sha $D/pair/valuescript-core.wasm | cut -c1-16)"
echo "CP4-VERDICT: LANDED $(sha $D/pair/valuescript.wasm | cut -c1-16) / $(sha $D/pair/valuescript-core.wasm | cut -c1-16)"

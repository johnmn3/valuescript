#!/bin/bash
# r9d-build.sh — R9c with the split helper text: analyzer.vs re-minted over R9 run 2's records (in the clone at
# f2a551adee), everything else as run 2 built it (kernel 73d0e46c, runtime 7173432c, the re-encoded program_runtime,
# analyzer's records). Then linkstream → byform-link → byform-land. A land that passes convicts (a) (LOG 2026-11-17).
set -uo pipefail
T=/home/user/w/wt/tree; V=$T; K=$V/src/vs/kernel/wasm; D=/home/user/w/wt/r9d; B=/home/user/valuescript
mkdir -p $D/logs $D/tmp; exec >>$D/logs/driver.log 2>&1
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH TMPDIR=$D/tmp VS_PROCEDURE_STALE_OK=1
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
die(){ say "DIE $*"; echo "R9D-VERDICT: FAILED - $*"; exit 1; }
sha(){ sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
step(){ local n=$1 l=$2; shift 2; say "STEP $n (leash ${l}s): $*"; timeout "$l" "$@" > $D/logs/$n.log 2>&1; local rc=$?; tail -4 $D/logs/$n.log | cut -c1-300 | sed "s/^/  [$n] /"; say "STEP $n rc=$rc"; return $rc; }
say "R9D BUILD start; clone $(git -C $V log --oneline -1 | cut -c1-60); branch $(git -C $B log --oneline -1 | cut -c1-60)"
git -C $V log -1 --format=%s | grep -q '^R9c: ' || die "clone is not at R9 run 2's source commit"
[ "$(sha $K/valuescript.wasm | cut -c1-8)" = b35b5bb0 ] || die "clone's builder is not the records' minter"
[ "$(sha $K/kernel.wasm | cut -c1-16)" = 73d0e46ccd993205 ] || die "clone's kernel is not R9's"
cp -a $B/src/vs/analyzer.vs $V/src/vs/analyzer.vs || die "copy analyzer.vs"
for f in analyzer.vs core.vs kernel/wasm/program_runtime.vs kernel/wasm/eve.vs; do cmp -s $V/src/vs/$f $B/src/vs/$f || die "clone $f differs from the branch's"; done
cp -a $V/src/vs/core_vars.vs $D/core_vars.keep.vs
SB=$(git -C $V log --format=%H --grep='^repro-pair6' -1); [ -n "$SB" ] || die "no repro-pair6 commit"
git -C $V show "$SB:src/vs/core_vars.vs" > $V/src/vs/core_vars.vs || die "core_vars pin"
restore(){ cp -a $D/core_vars.keep.vs $V/src/vs/core_vars.vs; }
rm -rf $D/records $D/mint-work; cp -a $V/records $D/records
step mint-analyzer 3600 bash -c 'cd "$1" && python3 vs/toolchain/mint-records "$2" "$3" --into-existing --serial src/vs/analyzer.vs=src/vs/analyzer.vs' _ "$T" "$D/mint-work" "$D/records" || { restore; die "mint analyzer"; }
step records-check 600 bash -c 'cd "$1" && python3 vs/toolchain/records.py check "$2"' _ "$T" "$D/records"
grep -a "^RECORDS-CHECK:" $D/logs/records-check.log | cut -c1-200
grep -aq "stale 0" $D/logs/records-check.log && grep -aq "doubled 0" $D/logs/records-check.log || { restore; die "records check not clean"; }
rm -rf $V/records; cp -a $D/records $V/records; restore
grep -q 'fold-cache-arm!' $V/src/vs/core_vars.vs || die "W12 roster row not restored"
cd $V; git add -A -- src test scripts records; for f in $PAIR_FILES; do git reset -q -- "src/vs/kernel/wasm/$f" 2>/dev/null; done
git diff --cached --quiet || git -c user.name=Claude -c user.email=noreply@anthropic.com commit -q -m "R9d: R9c + the split helper text (local)"; C=$(git rev-parse HEAD); say "source commit $C"
rm -rf $D/stream $D/link
step linkstream 300 bash -c 'cd "$1" && python3 vs/toolchain/records.py linkstream "$1/vs/records" "$2"' _ "$T" "$D/stream" || die linkstream
step byform-link 3000 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 vs/toolchain/byform-link "$2" "$3"' _ "$T" "$D/link" "$D/stream" || die byform-link
lrc=0; step byform-land 3000 bash -c 'cd "$1" && vs/toolchain/byform-land "$2" "$3"' _ "$T" "$D/link" "$C" || lrc=$?
grep -aE 'SPEED-GATE|FATAL' $D/logs/byform-land.log | tail -2
[ $lrc = 0 ] || die "byform-land rc=$lrc"
L=$D/link/land; rm -rf $D/pair; mkdir -p $D/pair
for f in $PAIR_FILES; do [ -s $L/$f ] || die "landed $f missing"; cp -a $L/$f $D/pair/; done
cp -a $K/kernel.wasm $K/runtime.wasm $D/pair/
say "PAIR R9D LANDED: builder $(sha $D/pair/valuescript.wasm | cut -c1-16) core $(sha $D/pair/valuescript-core.wasm | cut -c1-16) kernel $(sha $D/pair/kernel.wasm | cut -c1-16) runtime $(sha $D/pair/runtime.wasm | cut -c1-16)"
echo "R9D-VERDICT: LANDED $(sha $D/pair/valuescript.wasm | cut -c1-16) / $(sha $D/pair/valuescript-core.wasm | cut -c1-16)"

#!/bin/bash
# r11-build.sh — RACE-NK pair R11 = R10's source (the race lineage + the macro lane @ 47b68bcaf, U5) merged with the macro
# lane @ d846315d1: the runtime spread by name deleted (its computed name turned THE LINK's core-walk mint rule off — R10's
# land refused, `E 1826 40311 1 0`, MINTOFF site 2 at closures/clo-new param 0), the core walk's value set doubled to 2^21,
# reason 2 naming its origin, the host dispatchers' text arms on leafeq, core's Java collection view (prog-h-jview).
# Change list FROZEN = the race tip carrying that merge; records minted by r11-mint.sh (b35b5bb0, the lineage's minter).
# No kernel input changed (kernel.vs requires neither boot nor program_runtime; the merge touches neither eve.vs nor
# attest.vs): R10's K1 kernel (4d7ebface7c38e11) is reused, the runtime leg is the tree's. docs/procedure.md §3:
# records check (core_vars pinned to repro-pair6, restored) → local commit → linkstream → byform-link → byform-land, the
# land's tools compiled by R9D's pair through R9D's launcher (r10-reland.sh's bootstrap), restored after.
set -uo pipefail
T=/home/user/w/wt/tree; V=$T; K=$V/src/vs/kernel/wasm; D=/home/user/w/wt/r11; R10=/home/user/w/wt/r10
mkdir -p $D/logs $D/tmp; exec >>$D/logs/driver.log 2>&1
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH TMPDIR=$D/tmp VS_PROCEDURE_STALE_OK=1
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
die(){ say "DIE $*"; echo "R11-VERDICT: FAILED - $*"; exit 1; }
sha(){ sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
step(){ local n=$1 l=$2; shift 2; say "STEP $n (leash ${l}s): $*"; timeout "$l" "$@" > $D/logs/$n.log 2>&1; local rc=$?; tail -4 $D/logs/$n.log | cut -c1-300 | sed "s/^/  [$n] /"; say "STEP $n rc=$rc"; return $rc; }
say "R11 BUILD start; clone $(git -C $V log --oneline -1 | cut -c1-60)"
[ -z "$(git -C $V status --porcelain)" ] || die "clone not clean"
git -C $V fetch -q origin 1brc-race-nice-keller || die "fetch"
TIP=$(git -C $V rev-parse FETCH_HEAD)
[ "$(git -C $V log --format=%s $TIP -30 | grep -c '^Merge the macro lane (39fe89e4f)')" -ge 1 ] || die "fetched tip lacks the R11b merge"
git -C $V merge-base --is-ancestor 57ed8c133 $TIP || die "fetched tip lacks 57ed8c133"
git -C $V checkout -q -B r11 $TIP || die "checkout r11"
say "clone on r11 @ $(git -C $V log --oneline -1 | cut -c1-70)"
[ "$(sha $K/valuescript.wasm | cut -c1-8)" = ca77a0ff ] || die "the tip's installed builder is not R9D's"
[ "$(sha $R10/kernel.wasm | cut -c1-16)" = 4d7ebface7c38e11 ] || die "R10's kernel is not 4d7ebface7c38e11"
cp -a $R10/kernel.wasm $K/kernel.wasm; say "kernel: R10's K1 $(sha $K/kernel.wasm | cut -c1-16) (reused); runtime $(sha $K/runtime.wasm | cut -c1-16) (the tree's)"
cp -a $V/src/vs/core_vars.vs $D/core_vars.keep.vs
SB=$(git -C $V log --format=%H --grep='^repro-pair6' -1); [ -n "$SB" ] || die "no repro-pair6 commit"
git -C $V show "$SB:src/vs/core_vars.vs" > $V/src/vs/core_vars.vs || die "core_vars pin"
step records-check 600 bash -c 'cd "$1" && python3 vs/toolchain/records.py check "$1/vs/records"' _ "$T"
cp -a $D/core_vars.keep.vs $V/src/vs/core_vars.vs
grep -a "^RECORDS-CHECK:" $D/logs/records-check.log | cut -c1-200
grep -aq "stale 0" $D/logs/records-check.log && grep -aq "doubled 0" $D/logs/records-check.log || { grep -a "STALE" $D/logs/records-check.log | head -8; die "records check not clean"; }
cd $V; git add -A -- src/vs/kernel/wasm/kernel.wasm
git diff --cached --quiet || git -c user.name=Claude -c user.email=noreply@anthropic.com commit -q -m "R11: R10's K1 kernel (reused) over the macro-lane merge @ d846315d1 (local)"; C=$(git rev-parse HEAD); say "source commit $C"
rm -rf $D/stream $D/link
step linkstream 300 bash -c 'cd "$1" && python3 vs/toolchain/records.py linkstream "$1/vs/records" "$2"' _ "$T" "$D/stream" || die "linkstream: $(grep -a STALE $D/logs/linkstream.log | head -3 | tr '\n' '|')"
step byform-link 3000 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 vs/toolchain/byform-link "$2" "$3"' _ "$T" "$D/link" "$D/stream" || die byform-link
grep -a "VALID\|UNRESOLVED-CALLEES\|ARM-CHECK" $D/link/byform-link.log | tail -3 | cut -c1-200
cp -a $V/scripts/vs-wasm-leg $D/vs-wasm-leg.merged
git -C $V show 0625311c4:scripts/vs-wasm-leg > $V/scripts/vs-wasm-leg || die "R9D launcher"
restore(){ cp -a $D/vs-wasm-leg.merged $V/scripts/vs-wasm-leg; say "merged launcher restored"; }
trap restore EXIT
lrc=0; step byform-land 3000 bash -c 'cd "$1" && vs/toolchain/byform-land "$2" "$3"' _ "$T" "$D/link" "$C" || lrc=$?
grep -aE 'SPEED-GATE|FATAL|^E [0-9]' $D/logs/byform-land.log | tail -3
restore; trap - EXIT
[ $lrc = 0 ] || die "byform-land rc=$lrc"
L=$D/link/land; rm -rf $D/pair; mkdir -p $D/pair
for f in $PAIR_FILES; do [ -s $L/$f ] || die "landed $f missing"; cp -a $L/$f $D/pair/; done
cp -a $K/kernel.wasm $K/runtime.wasm $D/pair/
say "PAIR R11 LANDED: builder $(sha $D/pair/valuescript.wasm | cut -c1-16) core $(sha $D/pair/valuescript-core.wasm | cut -c1-16) kernel $(sha $D/pair/kernel.wasm | cut -c1-16) runtime $(sha $D/pair/runtime.wasm | cut -c1-16)"
echo "R11-VERDICT: LANDED $(sha $D/pair/valuescript.wasm | cut -c1-16) / $(sha $D/pair/valuescript-core.wasm | cut -c1-16)"

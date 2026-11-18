#!/bin/bash
# r10-build.sh — RACE-NK pair R10 = the race lineage merged with the macro lane (U5, merge fddaeeaa1; branch tip as
# fetched): eve on VS (conformance 264/0 on the dev image), the macro lane's session / macro mechanisms, the FLAGS-word
# keystream fix (KERNEL: eve.vs + attest.vs). Change list FROZEN = the fetched tip; records already minted by b35b5bb0
# (U5: RECORDS-CHECK 10,286 · stale 0 · doubled 0). docs/procedure.md §3 with a kernel input changed:
# K1 kernel-rebuild (fresh dir, ARTIFACT = b35b5bb0) → wat2wasm → census (grep -a on the binary) → runtime leg → census →
# records check (core_vars pinned to repro-pair6, restored) → local commit → linkstream → byform-link → byform-land.
# The clone is switched to the fetched tip on a local branch r10 (its R9D commits stay on its race branch). The land's
# speed gate compares against the tree's installed pair: R9D (ca77a0ff), the previous landing.
set -uo pipefail
T=/home/user/w/wt/tree; V=$T; K=$V/src/vs/kernel/wasm; D=/home/user/w/wt/r10; B=/home/user/valuescript
mkdir -p $D/logs $D/tmp; exec >>$D/logs/driver.log 2>&1
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH TMPDIR=$D/tmp VS_PROCEDURE_STALE_OK=1
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
die(){ say "DIE $*"; echo "R10-VERDICT: FAILED - $*"; exit 1; }
sha(){ sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
step(){ local n=$1 l=$2; shift 2; say "STEP $n (leash ${l}s): $*"; timeout "$l" "$@" > $D/logs/$n.log 2>&1; local rc=$?; tail -4 $D/logs/$n.log | cut -c1-300 | sed "s/^/  [$n] /"; say "STEP $n rc=$rc"; return $rc; }
say "R10 BUILD start; clone $(git -C $V log --oneline -1 | cut -c1-60)"
[ -s $D/minter.wasm ] || { [ "$(sha $K/valuescript.wasm | cut -c1-8)" = b35b5bb0 ] && cp -a $K/valuescript.wasm $D/minter.wasm || die "no b35b5bb0 builder to keep as the minter"; }
[ "$(sha $D/minter.wasm | cut -c1-8)" = b35b5bb0 ] || die "minter copy is not b35b5bb0"
[ -z "$(git -C $V status --porcelain)" ] || die "clone not clean"
git -C $V fetch -q origin 1brc-race-nice-keller || die "fetch"
TIP=$(git -C $V rev-parse FETCH_HEAD); git -C $V merge-base --is-ancestor fddaeeaa1 $TIP || die "fetched tip lacks the U5 merge"
git -C $V checkout -q -B r10 $TIP || die "checkout r10"
say "clone on r10 @ $(git -C $V log --oneline -1 | cut -c1-70)"
[ "$(sha $K/valuescript.wasm | cut -c1-8)" = ca77a0ff ] || die "the tip's installed builder is not R9D's"
# ── the kernel leg ──
KST=$(cat $V/src/vs/kernel/wasm/*.vs $D/minter.wasm | sha256sum | cut -c1-32)
if [ -s $D/kernel.wasm ] && [ "$(cat $D/kernel.stamp 2>/dev/null)" = "$KST" ]; then say "kernel-rebuild: reused ($KST)"; else
rm -rf $D/krebuild; mkdir -p $D/krebuild
step kernel-rebuild 2600 env ARTIFACT=$D/minter.wasm KERNEL_KEYSTREAM=1 KERNEL_REBUILD_DIR=$D/krebuild bash $V/scripts/kernel-rebuild $D/kernel.wat || die "kernel-rebuild"
step kernel-wat2wasm 600 wat2wasm --enable-threads --enable-exceptions --enable-multi-memory $D/kernel.wat -o $D/kernel.wasm || die "wat2wasm kernel"
grep -aq ks_lowered $D/kernel.wasm || die "kernel census: no ks_lowered"
echo "$KST" > $D/kernel.stamp; fi
cp -a $D/kernel.wasm $K/kernel.wasm; say "kernel: K1 $(sha $K/kernel.wasm | cut -c1-16) (R9D's 73d0e46ccd993205)"
step runtime-build 1200 env KERNEL_KEYSTREAM=1 bash $V/scripts/kernel-module-build runtime || die "kernel-module-build runtime"
grep -aq ks_lowered $K/runtime.wasm || die "runtime census: no ks_lowered"
say "runtime: K1 $(sha $K/runtime.wasm | cut -c1-16) (R9D's 7173432cf1c34fae)"
# ── the records check, core_vars pinned as the lineage's mints were ──
cp -a $V/src/vs/core_vars.vs $D/core_vars.keep.vs
SB=$(git -C $V log --format=%H --grep='^repro-pair6' -1); [ -n "$SB" ] || die "no repro-pair6 commit"
git -C $V show "$SB:src/vs/core_vars.vs" > $V/src/vs/core_vars.vs || die "core_vars pin"
step records-check 600 bash -c 'cd "$1" && python3 vs/toolchain/records.py check "$1/vs/records"' _ "$T"
cp -a $D/core_vars.keep.vs $V/src/vs/core_vars.vs
grep -a "^RECORDS-CHECK:" $D/logs/records-check.log | cut -c1-200
grep -aq "stale 0" $D/logs/records-check.log && grep -aq "doubled 0" $D/logs/records-check.log || { grep -a "STALE" $D/logs/records-check.log | head -8; die "records check not clean"; }
cd $V; git add -A -- src/vs/kernel/wasm/kernel.wasm src/vs/kernel/wasm/runtime.wasm
git diff --cached --quiet || git -c user.name=Claude -c user.email=noreply@anthropic.com commit -q -m "R10: the K1 kernel (FLAGS fix) + runtime leg over the U5 merge (local)"; C=$(git rev-parse HEAD); say "source commit $C"
rm -rf $D/stream $D/link
step linkstream 300 bash -c 'cd "$1" && python3 vs/toolchain/records.py linkstream "$1/vs/records" "$2"' _ "$T" "$D/stream" || die "linkstream: $(grep -a STALE $D/logs/linkstream.log | head -3 | tr '\n' '|')"
step byform-link 3000 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 vs/toolchain/byform-link "$2" "$3"' _ "$T" "$D/link" "$D/stream" || die byform-link
grep -a "VALID\|UNRESOLVED-CALLEES\|ARM-CHECK" $D/link/byform-link.log | tail -3 | cut -c1-200
lrc=0; step byform-land 3000 bash -c 'cd "$1" && vs/toolchain/byform-land "$2" "$3"' _ "$T" "$D/link" "$C" || lrc=$?
grep -aE 'SPEED-GATE|FATAL' $D/logs/byform-land.log | tail -2
[ $lrc = 0 ] || die "byform-land rc=$lrc"
L=$D/link/land; rm -rf $D/pair; mkdir -p $D/pair
for f in $PAIR_FILES; do [ -s $L/$f ] || die "landed $f missing"; cp -a $L/$f $D/pair/; done
cp -a $K/kernel.wasm $K/runtime.wasm $D/pair/
say "PAIR R10 LANDED: builder $(sha $D/pair/valuescript.wasm | cut -c1-16) core $(sha $D/pair/valuescript-core.wasm | cut -c1-16) kernel $(sha $D/pair/kernel.wasm | cut -c1-16) runtime $(sha $D/pair/runtime.wasm | cut -c1-16)"
echo "R10-VERDICT: LANDED $(sha $D/pair/valuescript.wasm | cut -c1-16) / $(sha $D/pair/valuescript-core.wasm | cut -c1-16)"

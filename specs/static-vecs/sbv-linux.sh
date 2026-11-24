#!/bin/bash
# sbv-linux.sh — STATIC BINDING VECTORS on the pair 13 landing (box 2026-11-24). Item 3 of John's t71u order.
#   analyzer.vs : sbv-analyzer.patch (vs-let-core + vs-loop: a literal vector under a vector pattern is never built) —
#                 a SCOPED mint of analyzer.vs alone (never core_vars; pair 12/13's recipe)
#   link        : pair 13's kernel 533eb891 + runtime 7173432c (unchanged); linkstream, byform-link, byform-land
# Work dir wsbv = a copy of w13's landed tree (w13 stays pair 13's). nice 10 by the caller.
set -uo pipefail
R=/workspace/jobs/vol/1brc; SRC=$R/w13; W=${SBV_W:-$R/wsbv}; D=$W/delta; T=$W/tree; V=$T/vs; K=$V/src/vs/kernel/wasm
H=$(cd "$(dirname "$0")" && pwd); GITD=$V
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
mkdir -p "$D/logs"; export TMPDIR="$D/tmp" VS_PROCEDURE_STALE_OK=1 PATH="$HOME/.local/bin:$PATH"; mkdir -p "$TMPDIR"
say() { echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" | tee -a "$D/logs/driver.log"; }
die() { say "FAIL $*"; echo "SBV-VERDICT: FAILED - $*"; exit 1; }
sha() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
step() { local n=$1 l=$2; shift 2; say "STEP $n (leash ${l}s): $*"; timeout "$l" "$@" > "$D/logs/$n.log" 2>&1; local rc=$?; sed 's/^/['"$n"'] /' "$D/logs/$n.log" | tail -5; say "STEP $n rc=$rc"; return $rc; }
P13=$SRC/pair13-delta/pair7
[ -s "$P13/valuescript.wasm" ] || die "pair 13 not landed"
[ -d "$T/vs/.git" ] || { mkdir -p "$W"; cp -a "$SRC/tree" "$T" || die "copy tree"; }
for d in link pair6k; do [ -e "$W/$d" ] || ln -sfn "$(readlink -f "$SRC/$d")" "$W/$d"; done
grep -q 'PAIR13-ROWF1' "$V/src/vs/analyzer.vs" || die "tree is not pair 13's"
P6B=$(sha "$W/pair6k/valuescript.wasm")
# 1. SBV at the source
# a re-run starts the splice over from pair 13's analyzer.vs (the tree's local pair13 commit), so the tree's analyzer.vs
# is always pair 13's + exactly this patch
P13C=$(git -C "$V" log --format=%H --grep='^pair13:' -1); [ -n "$P13C" ] || die "no pair13 commit in the tree"
git -C "$V" show "$P13C:src/vs/analyzer.vs" > "$V/src/vs/analyzer.vs" || die "analyzer.vs at pair 13"
step apply-sbv 60 git -C "$V" apply "$H/sbv-analyzer.patch" || die apply-sbv
if ! cmp -s "$D/sbv-applied.patch" "$H/sbv-analyzer.patch"; then rm -f "$D/records-installed"; cp "$H/sbv-analyzer.patch" "$D/sbv-applied.patch"; fi
grep -q '(sbv-loop-form form scope nsc)' "$V/src/vs/analyzer.vs" || die "SBV splice absent"
# 2. lineage pair (6K) for the mint; core_vars at its pair-6 pin for the tree check
if [ ! -s "$D/records-installed" ]; then
for f in $PAIR_FILES; do cp -a "$W/link/land/$f" "$K/"; done; cp -a "$W/pair6k/kernel.wasm" "$W/pair6k/runtime.wasm" "$K/"
[ "$(sha "$K/valuescript.wasm")" = "$P6B" ] || die "lineage builder is not pair 6K's"
cp -a "$V/src/vs/core_vars.vs" "$D/core_vars.w13.vs"
SRC_BASE=$(git -C "$GITD" log --format=%H --grep='^repro-pair6' -1); [ -n "$SRC_BASE" ] || die "no repro-pair6 commit"
git -C "$GITD" show "$SRC_BASE:src/vs/core_vars.vs" > "$V/src/vs/core_vars.vs" || die "core_vars pin"
restore_w13() { cp -a "$D/core_vars.w13.vs" "$V/src/vs/core_vars.vs"; }
# 3. scoped mint: analyzer.vs alone
rm -rf "$D/records13" "$D/mint-work"; cp -a "$V/records" "$D/records13"; mkdir -p "$D/mint-work"
step mint-analyzer 3600 bash -c 'cd "$1" && python3 toolchain/mint-records "$2" "$3" --into-existing --serial src/vs/analyzer.vs=src/vs/analyzer.vs' _ "$V" "$D/mint-work" "$D/records13" || { restore_w13; grep -a '^E ' "$D"/mint-work/serial/*/ses.out | tail -5 | tee -a "$D/logs/driver.log"; die "scoped analyzer mint"; }
step records-check 300 python3 "$V/toolchain/records.py" check "$D/records13"
grep -aq "stale 0" "$D/logs/records-check.log" && grep -aq "doubled 0" "$D/logs/records-check.log" || { restore_w13; die "records check not clean"; }
rm -rf "$V/records"; cp -a "$D/records13" "$V/records"
restore_w13; grep -q 'fold-cache-arm!' "$V/src/vs/core_vars.vs" || die "W13 roster row not restored"
say "W13 roster row restored (core_vars never minted)"; echo ok > "$D/records-installed"
fi
# 4. the link's pair: lineage 6K pair files + pair 13's kernel and runtime
for f in $PAIR_FILES; do cp -a "$W/link/land/$f" "$K/"; done; cp -a "$P13/kernel.wasm" "$P13/runtime.wasm" "$K/"
[ "$(sha "$K/kernel.wasm" | cut -c1-8)" = 533eb891 ] || die "link kernel is not pair 13's"
# 5. source commit (local), link, land
cd "$GITD"; git add -A -- src test scripts; for f in $PAIR_FILES kernel.wasm runtime.wasm; do git reset -q -- "src/vs/kernel/wasm/$f" 2>/dev/null; done
git diff --cached --quiet || git -c user.name=sbv -c user.email=sbv@local commit -q -m "sbv: static binding vectors (local, not pushed)"; C=$(git rev-parse HEAD); say "source commit $C"
cd "$V"; rm -rf "$D/stream" "$D/link"
step linkstream 300 bash -c 'cd "$1" && python3 toolchain/records.py linkstream "$1/records" "$2"' _ "$V" "$D/stream" || die linkstream
step byform-link 3000 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 toolchain/byform-link "$2" "$3"' _ "$V" "$D/link" "$D/stream" || die byform-link
lrc=0; step byform-land 3000 bash -c 'cd "$1" && toolchain/byform-land "$2" "$3"' _ "$V" "$D/link" "$C" || lrc=$?
grep -aE 'SPEED-GATE: ' "$D/logs/byform-land.log" | tail -1 | tee "$D/land-speed-gate.txt"
[ $lrc = 0 ] || grep -aq "THE SPEED GATE rc=" "$D/logs/byform-land.log" || die "byform-land failed before its speed gate"
L=$D/link/land; rm -rf "$D/pair"; mkdir -p "$D/pair"
for f in $PAIR_FILES; do [ -s "$L/$f" ] || die "landed $f missing"; cp -a "$L/$f" "$D/pair/"; cp -a "$L/$f" "$K/"; done
cp -a "$K/kernel.wasm" "$K/runtime.wasm" "$D/pair/"
say "SBV LANDED: builder $(sha $D/pair/valuescript.wasm | cut -c1-16) core $(sha $D/pair/valuescript-core.wasm | cut -c1-16) kernel $(sha $D/pair/kernel.wasm | cut -c1-16) runtime $(sha $D/pair/runtime.wasm | cut -c1-16)"
echo "SBV-VERDICT: $(sha $D/pair/valuescript.wasm | cut -c1-16) / $(sha $D/pair/valuescript-core.wasm | cut -c1-16) / $(sha $D/pair/kernel.wasm | cut -c1-16) | $(cat $D/land-speed-gate.txt)"

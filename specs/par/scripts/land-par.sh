#!/bin/bash
# land-par.sh — PAR pair = pair 13 (landed, w13) + specs/par/apply_par.py (analyzer.vs + vs-wasm-leg).
# Scoped mint of analyzer.vs only (6K lineage builder, core_vars pinned to repro-pair6 then restored; never minted),
# records check, linkstream, byform-link (KERNEL_KEYSTREAM=1), byform-land (speed gate). pair13-linux.sh's recipe
# minus FIX4G/ROWF1/PSORT (already in w13's tree and records). Run under nice; one heavy job at a time.
set -uo pipefail
R=/workspace/jobs/vol/1brc; SRC=$R/w13; W=$R/wpar; D=$W/delta; T=$W/tree; V=$T/vs; K=$V/src/vs/kernel/wasm
APPLY=$R/wt-par/specs/par/apply_par.py; GITD=$V
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
mkdir -p "$D/logs"; export TMPDIR="$D/tmp" VS_PROCEDURE_STALE_OK=1 PATH="$HOME/.local/bin:$PATH"; mkdir -p "$TMPDIR"
say() { echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" | tee -a "$D/logs/driver.log"; }
die() { say "FAIL $*"; echo "PAR-VERDICT: FAILED - $*"; exit 1; }
sha() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
step() { local n=$1 l=$2; shift 2; say "STEP $n (leash ${l}s): $*"; timeout "$l" "$@" > "$D/logs/$n.log" 2>&1; local rc=$?; sed 's/^/['"$n"'] /' "$D/logs/$n.log" | tail -5; say "STEP $n rc=$rc"; return $rc; }
P13=$SRC/pair13-delta/pair7
[ -s "$P13/valuescript.wasm" ] || die "pair 13 not landed"
[ -d "$T/vs/.git" ] || { say "copy w13 tree"; cp -a "$SRC/tree" "$T" || die "copy tree"; }
for d in link pair6k; do [ -e "$W/$d" ] || ln -sfn "$(readlink -f "$SRC/$d")" "$W/$d"; done
grep -q 'PAIR13-ROWF1' "$V/src/vs/analyzer.vs" || die "tree is not pair 13's"
P6B=$(sha "$W/pair6k/valuescript.wasm")
step apply-par 60 python3 "$APPLY" "$V" || die apply-par
grep -q 'PAR (grok/par-fused-reduce' "$V/src/vs/analyzer.vs" || die "PAR splice absent"
cmp -s "$V/src/vs/analyzer.vs" "$R/wt-par/src/vs/analyzer.vs" || die "tree analyzer != branch analyzer"
if [ ! -s "$D/records-installed" ]; then
  for f in $PAIR_FILES; do cp -a "$W/link/land/$f" "$K/"; done; cp -a "$W/pair6k/kernel.wasm" "$W/pair6k/runtime.wasm" "$K/"
  [ "$(sha "$K/valuescript.wasm")" = "$P6B" ] || die "lineage builder is not pair 6K's"
  cp -a "$V/src/vs/core_vars.vs" "$D/core_vars.w13.vs"
  SRC_BASE=$(git -C "$GITD" log --format=%H --grep='^repro-pair6' -1); [ -n "$SRC_BASE" ] || die "no repro-pair6 commit"
  git -C "$GITD" show "$SRC_BASE:src/vs/core_vars.vs" > "$V/src/vs/core_vars.vs" || die "core_vars pin"
  restore() { cp -a "$D/core_vars.w13.vs" "$V/src/vs/core_vars.vs"; }
  rm -rf "$D/records13" "$D/mint-work"; cp -a "$V/records" "$D/records13"; mkdir -p "$D/mint-work"
  step mint-analyzer 3600 bash -c 'cd "$1" && python3 toolchain/mint-records "$2" "$3" --into-existing --serial src/vs/analyzer.vs=src/vs/analyzer.vs' _ "$V" "$D/mint-work" "$D/records13" || { restore; grep -a '^E ' "$D"/mint-work/serial/*/ses.out | tail -5 | tee -a "$D/logs/driver.log"; die "scoped analyzer mint"; }
  step records-check 300 python3 "$V/toolchain/records.py" check "$D/records13"
  grep -aq "stale 0" "$D/logs/records-check.log" && grep -aq "doubled 0" "$D/logs/records-check.log" || { restore; die "records check not clean"; }
  rm -rf "$V/records"; cp -a "$D/records13" "$V/records"
  restore; grep -q 'fold-cache-arm!' "$V/src/vs/core_vars.vs" || die "roster row not restored"
  say "records installed (core_vars never minted)"; echo ok > "$D/records-installed"
fi
for f in $PAIR_FILES; do cp -a "$W/link/land/$f" "$K/"; done; cp -a "$P13/kernel.wasm" "$P13/runtime.wasm" "$K/"
[ "$(sha "$K/kernel.wasm" | cut -c1-8)" = 533eb891 ] || die "link kernel is not pair 13's"
cd "$GITD"; git add -A -- src test scripts; for f in $PAIR_FILES kernel.wasm runtime.wasm; do git reset -q -- "src/vs/kernel/wasm/$f" 2>/dev/null; done
git diff --cached --quiet || git -c user.name=par -c user.email=par@local commit -q -m "par: PAR parallel fused reduce (local, not pushed)"; C=$(git rev-parse HEAD); say "source commit $C"
cd "$V"; rm -rf "$D/stream" "$D/link7"
step linkstream 300 bash -c 'cd "$1" && python3 toolchain/records.py linkstream "$1/records" "$2"' _ "$V" "$D/stream" || die linkstream
step byform-link 3000 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 toolchain/byform-link "$2" "$3"' _ "$V" "$D/link7" "$D/stream" || die byform-link
lrc=0; step byform-land 3000 bash -c 'cd "$1" && toolchain/byform-land "$2" "$3"' _ "$V" "$D/link7" "$C" || lrc=$?
grep -aE 'SPEED-GATE: ' "$D/logs/byform-land.log" | tail -1 | tee "$D/land-speed-gate.txt"
[ $lrc = 0 ] || grep -aq "THE SPEED GATE rc=" "$D/logs/byform-land.log" || die "byform-land failed before its speed gate"
L=$D/link7/land; rm -rf "$D/pair"; mkdir -p "$D/pair"
for f in $PAIR_FILES; do [ -s "$L/$f" ] || die "landed $f missing"; cp -a "$L/$f" "$D/pair/"; cp -a "$L/$f" "$K/"; done
cp -a "$K/kernel.wasm" "$K/runtime.wasm" "$D/pair/"
say "PAR LANDED: builder $(sha $D/pair/valuescript.wasm | cut -c1-16) core $(sha $D/pair/valuescript-core.wasm | cut -c1-16) kernel $(sha $D/pair/kernel.wasm | cut -c1-16) runtime $(sha $D/pair/runtime.wasm | cut -c1-16) lrc=$lrc"
echo "PAR-VERDICT: $(sha $D/pair/valuescript.wasm | cut -c1-16) / $(sha $D/pair/valuescript-core.wasm | cut -c1-16) | $(cat $D/land-speed-gate.txt)"

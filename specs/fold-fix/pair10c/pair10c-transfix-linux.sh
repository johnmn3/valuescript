#!/bin/bash
# pair10c-transfix-linux.sh — PAIR 10c = pair 10b + TRANSFIX (tally.vs tally_refuse_transient owner-aware; John 10:45 PM ET).
# tally.vs is a THREAD-KERNEL source (kernel.wasm), not a records port: the "scoped mint" is empty — no records change;
# the kernel is rebuilt by the sanctioned recipe (scripts/kernel-rebuild, ARTIFACT = the c0ed builder, KERNEL_KEYSTREAM=1,
# window 160 — the recipe that reproduced pair 6's 2a4912a5 bit-exact and built 6K's b8e2bf4c) and the pair is re-linked
# over pair 10b's records. Its own work dir (wvs10c, a copy of wvs10's tree): sequence-linux.sh and the calm-gated bars
# in wvs/wvs10 are untouched. Run under nice 10.
set -uo pipefail
R=/workspace/jobs/vol/1brc; SRC=${SRC_W:-$R/wvs10}; W=${PAIR7_W:-$R/wvs10c}; D=$W/pair10c-delta; T=$W/tree; V=$T/vs; K=$V/src/vs/kernel/wasm
H=$(cd "$(dirname "$0")" && pwd); C0ED=${C0ED:-$R/c0ed-valuescript.wasm}; OLDK=${OLDK_WAT:-$R/kb/kernel-fix.wat}
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
mkdir -p "$D/logs"; export TMPDIR="$D/tmp" PAIR7_BENCH="$W/bench" VS_PROCEDURE_STALE_OK=1 PATH="$HOME/.local/bin:$PATH"; mkdir -p "$TMPDIR"
say() { echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" | tee -a "$D/logs/driver.log"; }
die() { say "FAIL $*"; echo "PAIR10C-VERDICT: FAILED - $*"; exit 1; }
sha() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
step() { local n=$1 l=$2; shift 2; say "STEP $n (leash ${l}s): $*"; timeout "$l" "$@" > "$D/logs/$n.log" 2>&1; local rc=$?; sed 's/^/['"$n"'] /' "$D/logs/$n.log" | tail -4; say "STEP $n rc=$rc"; return $rc; }
[ "$(sha "$C0ED" | cut -c1-16)" = c0ed2a399106c023 ] || die "c0ed artifact missing"
# 0. work dir: a copy of wvs10's tree at pair 10b (records = records10b), lineage links, pinned bench (real files)
if [ ! -d "$T/vs/.git" ]; then
  [ -d "$SRC/pair10b-delta/pair7" ] || die "pair 10b not landed in $SRC"
  mkdir -p "$W"; cp -a "$SRC/tree" "$T" || die "copy tree"
  for d in link pair6k; do ln -sfn "$(readlink -f "$SRC/$d")" "$W/$d"; done
  mkdir -p "$W/bench/bin" "$W/bench/runs"; for f in v500k.txt m5.txt cfast; do ln "$R/w6k/bench6k/$f" "$W/bench/$f" 2>/dev/null || cp -p "$R/w6k/bench6k/$f" "$W/bench/$f"; done
  cp -a "$SRC/pair10b-delta/pair7" "$W/pair10b"
fi
for f in v500k.txt:384cedfe m5.txt:d28af308 cfast:6d35feb5; do [ "$(sha "$W/bench/${f%%:*}" | cut -c1-8)" = "${f##*:}" ] || die "bench ${f%%:*} not pinned"; done
grep -q 'FRFOLD (box 2026-11-15)' "$V/src/vs/core.vs" || die "tree is not pair 10b's"
[ "$(sha "$V/src/vs/kernel/wasm/tally.vs" | cut -c1-8)" = 827fe7eb ] || grep -q 'TRANSFIX (box 2026-11-15)' "$V/src/vs/kernel/wasm/tally.vs" || die "tally.vs is not 6K's TALLYFIX 827fe7eb"
# 1. TRANSFIX at the source
grep -q 'TRANSFIX (box 2026-11-15)' "$K/tally.vs" || step apply-transfix 60 python3 "$H/apply_transfix.py" "$V" || die apply-transfix
# 2. kernel rebuild (sanctioned recipe), assemble, K1 census, WAT diff against 6K's kernel-fix.wat
if [ ! -s "$D/kernel.wasm" ]; then
  step kernel-rebuild 2472 env ARTIFACT="$C0ED" KERNEL_KEYSTREAM=1 KERNEL_REBUILD_DIR="$D/krb" bash "$V/scripts/kernel-rebuild" "$D/kernel.wat" 160 || die kernel-rebuild
  step kernel-assemble 300 wat2wasm --enable-threads --enable-exceptions --enable-multi-memory "$D/kernel.wat" -o "$D/kernel.wasm" || die kernel-assemble
fi
c=$(wasm-objdump -x "$D/kernel.wasm" 2>/dev/null | grep -c ks_lowered); [ "$c" -ge 1 ] || die "rebuilt kernel is PLAINTEXT"
say "kernel 10c: $(sha "$D/kernel.wasm" | cut -c1-16) (ks_lowered $c)"
if [ -s "$OLDK" ]; then diff <(tr ' ' '\n' < "$OLDK") <(tr ' ' '\n' < "$D/kernel.wat") > "$D/kernel-wat.diff"; say "WAT token diff vs 6K kernel-fix.wat: $(grep -c '^[<>]' "$D/kernel-wat.diff") tokens (expect a handful: tally_refuse_transient)"; fi
# 3. install lineage 6K pair + the NEW kernel (runtime unchanged 7173432c) for the link, as pair 10b's link had it
for f in $PAIR_FILES; do cp -a "$W/link/land/$f" "$K/"; done; cp -a "$D/kernel.wasm" "$K/kernel.wasm"; cp -a "$W/pair6k/runtime.wasm" "$K/runtime.wasm"
# 4. source commit (local), link, land
cd "$V"; git add -A -- src test scripts; for f in $PAIR_FILES kernel.wasm runtime.wasm; do git reset -q -- "src/vs/kernel/wasm/$f" 2>/dev/null; done
git diff --cached --quiet || git -c user.name=pair7 -c user.email=pair7@local commit -q -m "pair10c: TRANSFIX (local, not pushed)"; C=$(git rev-parse HEAD); say "source commit $C"
step linkstream 300 bash -c 'cd "$1" && python3 toolchain/records.py linkstream "$1/records" "$2"' _ "$V" "$D/stream" || die linkstream
step byform-link 3000 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 toolchain/byform-link "$2" "$3"' _ "$V" "$D/link7" "$D/stream" || die byform-link
lrc=0; step byform-land 3000 bash -c 'cd "$1" && toolchain/byform-land "$2" "$3"' _ "$V" "$D/link7" "$C" || lrc=$?
grep -aE 'SPEED-GATE: ' "$D/logs/byform-land.log" | tail -1 | tee "$D/land-speed-gate.txt"
[ $lrc = 0 ] || grep -aq "THE SPEED GATE rc=" "$D/logs/byform-land.log" || die "byform-land failed before its speed gate"
L=$D/link7/land; rm -rf "$D/pair7"; mkdir -p "$D/pair7"
for f in $PAIR_FILES; do [ -s "$L/$f" ] || die "landed $f missing"; cp -a "$L/$f" "$D/pair7/"; cp -a "$L/$f" "$K/"; done
cp -a "$K/kernel.wasm" "$K/runtime.wasm" "$D/pair7/"
say "PAIR 10c LANDED: builder $(sha $D/pair7/valuescript.wasm | cut -c1-16) core $(sha $D/pair7/valuescript-core.wasm | cut -c1-16) kernel $(sha $D/pair7/kernel.wasm | cut -c1-16) runtime $(sha $D/pair7/runtime.wasm | cut -c1-16)"
echo "PAIR10C-VERDICT: $(sha $D/pair7/valuescript.wasm | cut -c1-16) / $(sha $D/pair7/valuescript-core.wasm | cut -c1-16) / $(sha $D/pair7/kernel.wasm | cut -c1-16) | $(cat $D/land-speed-gate.txt)"

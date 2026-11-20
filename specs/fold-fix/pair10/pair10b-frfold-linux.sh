#!/bin/bash
# pair10b-frfold-linux.sh — FRFOLD as a SCOPED re-mint of core.vs alone on top of a LANDED pair 10 (parent 9:25 PM:
# the 9:20 pair-10 launch read the driver before FRFOLD was staged; don't restart, re-mint just that file).
# Lineage = the pair 10 mint's: pair 6K builder/core installed while minting (same minter as records7), then the
# new pair is linked from pair 10's records + the re-minted core (kernel program_runtime records = pair 10's renc).
set -uo pipefail
W=${PAIR7_W:-/workspace/jobs/vol/1brc/wvs10}; D10=$W/pair10-delta; D=$W/pair10b-delta; T=$W/tree; V=$T/vs; K=$V/src/vs/kernel/wasm
H=$(cd "$(dirname "$0")" && pwd); GITD=$V
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
mkdir -p "$D/logs"; export TMPDIR="$D/tmp" PAIR7_BENCH="$D/bench" VS_PROCEDURE_STALE_OK=1; mkdir -p "$TMPDIR" "$PAIR7_BENCH"
say() { echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" | tee -a "$D/logs/driver.log"; }
die() { say "FAIL $*"; echo "PAIR10B-VERDICT: FAILED - $*"; exit 1; }
sha() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
step() { local n=$1 l=$2; shift 2; say "STEP $n (leash ${l}s): $*"; timeout "$l" "$@" > "$D/logs/$n.log" 2>&1; local rc=$?; sed 's/^/['"$n"'] /' "$D/logs/$n.log" | tail -5; say "STEP $n rc=$rc"; return $rc; }
[ -d "$D10/pair7" ] || die "pair 10 not landed ($D10/pair7 missing)"
grep -q 'PAIR10-CORE' "$V/src/vs/core.vs" || die "tree core.vs is not pair 10's"
# 1. FRFOLD at the source
grep -q 'FRFOLD (box 2026-11-15)' "$V/src/vs/core.vs" || step apply-frfold 120 python3 "$H/apply_frfold.py" "$V" || die "apply-frfold"
# 2. lineage pair (6K) in the tree for the mint, as pair 10's mint had it
P10=$D10/pair7; for f in $PAIR_FILES; do cp -a "$W/link/land/$f" "$K/"; done; cp -a "$W/pair6k/kernel.wasm" "$W/pair6k/runtime.wasm" "$K/"
[ "$(sha "$K/valuescript.wasm")" = "$(sha "$W/pair6k/valuescript.wasm")" ] || die "lineage builder is not pair 6K's"
# 2b. core_vars.vs back at its pair-6 pin for the mint's tree check (pair 10's driver also checks BEFORE W12's roster row:
# with the row in, records check reports vars/module-form stale -> "serial tree check failed", pair10b first run 10:15 PM)
cp -a "$V/src/vs/core_vars.vs" "$D/core_vars.w12.vs"
SRC_BASE=$(git -C "$GITD" log --format=%H --grep='^repro-pair6' -1); [ -n "$SRC_BASE" ] || die "no repro-pair6 commit"
git -C "$GITD" show "$SRC_BASE:src/vs/core_vars.vs" > "$V/src/vs/core_vars.vs" || die "core_vars pin"
restore_w12() { cp -a "$D/core_vars.w12.vs" "$V/src/vs/core_vars.vs"; }
# 3. scoped mint: core.vs alone, into a copy of the tree records (= pair 10 records7 + renc program_runtime)
rm -rf "$D/records10b" "$D/mint-work"; cp -a "$V/records" "$D/records10b"; mkdir -p "$D/mint-work"
step mint-core 3600 bash -c 'cd "$1" && python3 toolchain/mint-records "$2" "$3" --into-existing --serial src/vs/core.vs=src/vs/core.vs' _ "$V" "$D/mint-work" "$D/records10b" || { restore_w12; grep -a '^E ' "$D"/mint-work/serial/*/ses.out | tee -a "$D/logs/driver.log"; die "scoped core mint"; }
step records-check 300 python3 "$V/toolchain/records.py" check "$D/records10b"
grep -aq "stale 0" "$D/logs/records-check.log" && grep -aq "doubled 0" "$D/logs/records-check.log" || { restore_w12; die "records check not clean"; }
rm -rf "$V/records"; cp -a "$D/records10b" "$V/records"
restore_w12; grep -q 'fold-cache-arm!' "$V/src/vs/core_vars.vs" || die "W12 roster row not restored"
# 4. source commit (binaries reset out)
cd "$GITD"; git add -A -- src test scripts; for f in $PAIR_FILES kernel.wasm runtime.wasm; do git reset -q -- "src/vs/kernel/wasm/$f" 2>/dev/null; done
git diff --cached --quiet || git -c user.name=pair7 -c user.email=pair7@local commit -q -m "pair10b: FRFOLD scoped core re-mint (local, not pushed)"; C=$(git rev-parse HEAD); say "source commit $C"
# 5. link + land
cd "$V"
step linkstream 300 bash -c 'cd "$1" && python3 toolchain/records.py linkstream "$1/records" "$2"' _ "$V" "$D/stream" || die linkstream
step byform-link 3000 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 toolchain/byform-link "$2" "$3"' _ "$V" "$D/link7" "$D/stream" || die byform-link
lrc=0; step byform-land 3000 bash -c 'cd "$1" && toolchain/byform-land "$2" "$3"' _ "$V" "$D/link7" "$C" || lrc=$?
grep -aE 'SPEED-GATE: ' "$D/logs/byform-land.log" | tail -1 | tee "$D/land-speed-gate.txt"
[ $lrc = 0 ] || grep -aq "THE SPEED GATE rc=" "$D/logs/byform-land.log" || die "byform-land failed before its speed gate"
L=$D/link7/land; rm -rf "$D/pair7"; mkdir -p "$D/pair7"
for f in $PAIR_FILES; do [ -s "$L/$f" ] || die "landed $f missing"; cp -a "$L/$f" "$D/pair7/"; cp -a "$L/$f" "$K/"; done
cp -a "$P10/kernel.wasm" "$P10/runtime.wasm" "$K/"; cp -a "$K/kernel.wasm" "$K/runtime.wasm" "$D/pair7/"
say "PAIR 10b LANDED: builder $(sha $D/pair7/valuescript.wasm | cut -c1-16) core $(sha $D/pair7/valuescript-core.wasm | cut -c1-16) kernel $(sha $D/pair7/kernel.wasm | cut -c1-16)"
# 6. file_range consumer (the red FRFOLD targets), then the battery standalone resumes on this pair
( cd "$V" && VS_TEST_TIMEOUT=900 timeout 900 ./bin/vs run test/vs/file_range_test.vs ) > "$D/logs/consumer-test-file_range_test.vs.log" 2>&1
say "CONSUMER file_range: rc=$? fails=$(grep -acE '^(FAIL|ERROR)' "$D/logs/consumer-test-file_range_test.vs.log") $(grep -a passed "$D/logs/consumer-test-file_range_test.vs.log" | tail -1 | cut -c1-100) trips=$(grep -ac 'eve-vector-raw' "$D/logs/consumer-test-file_range_test.vs.log")"
echo "PAIR10B-VERDICT: $(sha $D/pair7/valuescript.wasm | cut -c1-16) / $(sha $D/pair7/valuescript-core.wasm | cut -c1-16) | $(cat $D/land-speed-gate.txt)"

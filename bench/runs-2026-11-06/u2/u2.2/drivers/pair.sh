#!/bin/bash
# c-speed U2.2, THE PROBE PAIR (U2.2-CHANGES.md §2 steps 3-5; procedure.md §1 step 7): one corpus mint over the
# five files this unit edits (core.vs, analyzer.vs, macros.vs, jit_wasm.vs, wasm/backend.vs), records check,
# linkstream, byform-link. A PROBE pair only: NO land, NO install, NO K1 guard, no commit — the landing is a
# separate driver at the freeze (U2.1's pair.sh landed and installed; this one deliberately stops at the link,
# whose output pair the lanes' tests and why-reads consume from $W/linkwork).
# U2.2 copy (L-TOOL, DRV row, PLAN §8.3 TOOL-5), repointed from u2.1/drivers/pair.sh: S= is durable ~/workspace
# scratch (override VS_U22_SCRATCH), R= is this repo (override VS_REPO, else script-relative); the dead session
# scratchpad and home paths are gone; no work product in /tmp.
# PAIR_PHASE=mint stops after the mint + records check (the review pause); PAIR_PHASE=link skips the mint and
# links the tree's records as they stand. Switches for a pair (VS_F5, VS_TUPLE, ...) are the caller's env: the
# leg's GUEST_SWITCHES plumbing (U2.2 §1e SW) forwards them and keys the compile cache on them.
# Logs: vs/bench/runs-2026-11-06/u2/u2.2/pair$PAIR_N/.
set -u -o pipefail
S=${VS_U22_SCRATCH:-$HOME/workspace/vs-1brc-u2.2-scratch}
R=${VS_REPO:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../../.." && pwd)}; V=$R/vs; W=$S/u2.2/pairwork${PAIR_N:-}; L=$V/bench/runs-2026-11-06/u2/u2.2/pair${PAIR_N:-}
export PATH=$HOME/.local/bin:$R/node_modules/.bin:$PATH
unset VALUESCRIPT_PATH VALUESCRIPT_CORE_PATH ARTIFACT
mkdir -p $W $L
ts(){ TZ=America/New_York date '+%Y-%m-%d %H:%M:%S'; }
log(){ echo "$(ts) ET $*" | tee -a $L/driver.log; }
step(){ local name=$1; shift; local t0=$EPOCHREALTIME
  log "START $name: $*"
  ( cd $V && "$@" ) > $L/$name.log 2>&1; local rc=$?
  log "END $name rc=$rc wall_ms=$(( (${EPOCHREALTIME/./} - ${t0/./}) / 1000 )) load=$(cut -d' ' -f1-3 /proc/loadavg)"
  [ $rc = 0 ] || { log "STOP at $name rc=$rc: $(tail -3 $L/$name.log | tr '\n' '|' | cut -c1-300)"; exit 1; }
}

log "BEGIN U2.2 probe pair${PAIR_N:-} · HEAD $(git -C $R rev-parse --short HEAD) · installed pair $(sha256sum < $V/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) · load $(cut -d' ' -f1-3 /proc/loadavg)"
step procedure bash scripts/check-procedure-current
if [ "${PAIR_PHASE:-all}" != link ]; then
# 1. the corpus mint: ONE call over the five edited files (U2.2-CHANGES §2 step 2), into a copy of the tree,
#    the installed pair the minter; the port records ride with them.
rm -rf $W/rec && cp -a $V/records $W/rec
MINT_FILES=${MINT_FILES:-core.vs analyzer.vs macros.vs jit_wasm.vs wasm/backend.vs}
step mint python3 toolchain/mint-records $W/mint $W/rec --into-existing --serial $(for f in $MINT_FILES; do echo -n "$V/src/vs/$f=src/vs/$f "; done)
grep -E 'SERIAL |RECORDS-WRITE|RECORDS-CHECK:' $L/mint.log | cut -c1-200 | tee -a $L/driver.log
grep -qE 'stale 0 · doubled 0' $L/mint.log || { log "STOP: the mint's tree check is not clean ($(grep -cE 'RECORDS-STALE' $L/mint.log) stale)"; grep -E 'RECORDS-STALE' $L/mint.log | head -10 | tee -a $L/driver.log; exit 1; }
rm -rf $V/records && cp -a $W/rec $V/records
step records-check python3 toolchain/records.py check $V/records
grep -qE 'stale 0 · doubled 0' $L/records-check.log || { log "STOP: records check not clean"; exit 1; }
fi
[ "${PAIR_PHASE:-all}" = mint ] && { log "PAUSE after the mint (PAIR_PHASE=mint): the link waits for the review"; exit 0; }
[ "${PAIR_PHASE:-all}" = link ] && { step records-check python3 toolchain/records.py check $V/records; grep -qE 'stale 0 · doubled 0' $L/records-check.log || { log "STOP: records check not clean"; exit 1; }; }
# 2. the probe pair: linkstream + byform-link over the records (procedure.md §1 step 7). No land step: the
#    linked pair stays in $W/linkwork for the lanes' tests; installing it is the landing's business, not a probe's.
rm -rf $W/stream $W/linkwork
step linkstream python3 toolchain/records.py linkstream $V/records $W/stream
step link bash toolchain/byform-link $W/linkwork $W/stream
grep -q 'BYFORM-LINK DONE' $L/link.log || { log "STOP: link not DONE"; exit 1; }
log "probe pair linked in $W/linkwork: $(ls $W/linkwork | tr '\n' ' ' | cut -c1-200)"
log "DONE U2.2 probe pair${PAIR_N:-} (probe only, not landed, not installed): $W/linkwork"

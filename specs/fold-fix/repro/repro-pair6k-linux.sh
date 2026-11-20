#!/usr/bin/env bash
# repro-pair6k-linux.sh — PAIR 6K: pair 6's sources + TALLYFIX (tally.vs tl_zp_drain leftover loop), landed over the
# kernel rebuilt from them (REPRO_KERNEL_DIR: kernel.wasm + runtime.wasm, K1). Same spine as repro-pair6-linux.sh; the
# verdict reports the new pair instead of matching pair6/pair (the kernel changed, so the builder and core change).
# (derived header follows)
# repro-pair6-linux.sh — REBUILD pair 6 on the Grok Bot box (Linux x86_64, 8 cores), derived mechanically from repro-pair6-mac.sh:
# shims section dropped (GNU stat/timeout native), load1 from /proc/loadavg, W=${REPRO_W:-/workspace/jobs/vol/1brc/w6k}
KB=${REPRO_KERNEL_DIR:?REPRO_KERNEL_DIR must hold the TALLYFIX-rebuilt kernel.wasm + runtime.wasm}.
# (original header follows)
# repro-pair6-mac.sh — REBUILD pair 6 on macOS
# Adapted from repro-pair6.sh (J) by the coordinator: shasum for sha256sum,
# sysctl for /proc/loadavg (start gate load1 < 10 per the Mac venue rule),
# a portable leash runner for GNU timeout, awk for the grep -P reprice check,
# and a toolchain preflight (python3/node/git/wasmtime) before the link.
# Run 1 (2026-11-14) died at the template seal: byform-link's sha() memo key is
# GNU `stat -L -c '%n|%s|%y|%i'` — BSD stat rejects it, sha() FATALed, and the
# seal ran with an empty digest (log: 'FATAL sha256 .../template.wasm' then the
# symtab usage line). Fix below: $W/shims carries GNU->BSD translations for the
# toolchain's stat -c formats and for GNU timeout (-k form in price-guard,
# plain form in byform-link/byform-land). The toolchain scripts prepend their
# own dirs to PATH but keep ours, and neither holds a stat/timeout.
# repro-pair6.sh — REBUILD pair 6 on J from specs/fold-fix/pair6 (tree/ + records.tar.gz)
# and compare every landed file against the pushed pair, byte for byte.
# Spine steps follow specs/fold-fix/scripts/pair-build2.sh (its link/land stage commands,
# its commit recipe, its prices repricing) — scoped to tree+records: no kernel leg, no renc,
# no mint (the records are pair 6's own, pushed in the branch; the kernel/runtime are
# installed from pair6/pair and hash-asserted, not rebuilt).
set -uo pipefail
W=${REPRO_W:-/workspace/jobs/vol/1brc/w6k}
KB=${REPRO_KERNEL_DIR:?REPRO_KERNEL_DIR must hold the TALLYFIX-rebuilt kernel.wasm + runtime.wasm}
BR=claude/upbeat-fermi-4xc6x4
REPO=https://github.com/johnmn3/atom.broker.git
BYFORM_LEASH=3000; GUARD_PRICE=$((BYFORM_LEASH/2))
BASE_BUILDER=c0ed2a399106c023d79f0054aa0db2006cbca14c851c45754d7086579fdb1293
BASE_CORE=46690e6e8733ca306dcbc966bfb6262c2f8ae08c3120c2c1e500e7c573515d22
C_KERNEL=2a4912a5e198658c7ba5dc3a2df46c94aee61d07aad856c3a86e163a54373264
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
mkdir -p "$W/logs" "$W/stamps" "$W/tmp"
export VS_PROCEDURE_STALE_OK=1
export TMPDIR="$W/tmp"
say() { echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" | tee -a "$W/logs/driver.log"; }
die() { say "FAIL $*"; echo "REPRO-VERDICT: FAILED - $*"; exit 1; }
sha() { shasum -a 256 "$1" 2>/dev/null | cut -d' ' -f1; }

run_leashed() { local leash=$1; shift; "$@" & local pid=$! t=0
  while kill -0 $pid 2>/dev/null; do sleep 2; t=$((t+2))
    if [ $t -ge $leash ]; then kill -TERM $pid 2>/dev/null; sleep 5; kill -KILL $pid 2>/dev/null; wait $pid 2>/dev/null; return 124; fi
  done
  wait $pid; return $?; }
step() { local name=$1 leash=$2; shift 2; local log="$W/logs/$name.log" s rc; s=$(date +%s)
  say "STEP $name (leash ${leash}s): $*"; { echo "+ $*"; } > "$log"
  run_leashed "$leash" "$@" 2>&1 | tee -a "$log" | sed -u "s/^/[$name] /"; rc=${PIPESTATUS[0]}
  say "STEP $name rc=$rc wall=$(( $(date +%s) - s ))s (log $log)"
  [ "$rc" = 0 ] || { say "FAILED COMMAND: $*"; exit 1; }; }

# Linux: GNU stat/timeout are native; no shims.

# 0. clone the fermi branch (resume-safe: an existing clone is reused as-is)
T=$W/tree
if [ ! -d "$T/.git" ]; then step clone 1800 git clone --depth 1 --branch "$BR" "$REPO" "$T" || die "clone failed"; fi
P6=$T/specs/fold-fix/pair6
[ -d "$P6/tree" ] && [ -f "$P6/records.tar.gz" ] && [ -f "$P6/MANIFEST.sha256" ] || die "clone lacks specs/fold-fix/pair6 (HEAD $(git -C "$T" rev-parse HEAD 2>/dev/null))"
V=$T/vs; K=$V/src/vs/kernel/wasm
say "clone HEAD: $(git -C "$T" rev-parse HEAD) - pair6 target: builder fff078ba7b1509d4 - core 6f665968a89eb965 - kernel 2a4912a5e198658c"
free_k=$(df -k "$HOME" | tail -1 | awk '{print $4}'); [ "${free_k:-0}" -ge 8000000 ] || die "disk: ${free_k}K free in HOME < 8000000K"
for t in python3 node git wasmtime shasum; do command -v $t >/dev/null 2>&1 || die "toolchain: $t not on PATH"; done
say "toolchain: python3 $(python3 --version 2>&1) - node $(node --version) - wasmtime $(wasmtime --version)"

# 1. overlay the pair6 pinned tree files; verify every one against MANIFEST.sha256
( cd "$P6/tree" && find . -type f -print0 | while IFS= read -r -d '' f; do cp -a "$P6/tree/$f" "$T/$f" || exit 1; done ) || die "overlay cp failed"
bad=0
while read -r h f; do case "$f" in ./tree/*) rel=${f#./tree/}; [ "$(sha "$T/$rel")" = "$h" ] || { say "PIN-DRIFT $rel want ${h:0:16} got $(sha "$T/$rel" | cut -c1-16)"; bad=1; };; esac; done < "$P6/MANIFEST.sha256"
[ $bad = 0 ] || die "pair6 tree pins do not verify after overlay"
python3 "$T/specs/fold-fix/pair7/fragments/tallyfix/apply_tally_fix.py" "$T/vs" | tee -a "$W/logs/driver.log" || die "TALLYFIX applier failed"
TALLY_FIXED=827fe7eb0efeeea8
[ "$(sha "$T/vs/src/vs/kernel/wasm/tally.vs" | cut -c1-16)" = "$TALLY_FIXED" ] || die "tally.vs is not TALLYFIX $TALLY_FIXED"
say "TALLYFIX: tally.vs $TALLY_FIXED"
say "preflight: pair6 tree pins verify (26 files, MANIFEST.sha256)"

# 2. the tree compiler must be the c0ed base pair; install pair6 kernel + runtime (inputs, hash-asserted)
[ "$(sha "$K/valuescript.wasm")" = "$BASE_BUILDER" ] || die "tree builder is $(sha "$K/valuescript.wasm" | cut -c1-16), not the c0ed base pair"
[ "$(sha "$K/valuescript-core.wasm")" = "$BASE_CORE" ] || die "tree core is $(sha "$K/valuescript-core.wasm" | cut -c1-16), not the 4669 base core"
cp -a "$KB/kernel.wasm" "$KB/runtime.wasm" "$K/" || die "install the TALLYFIX kernel/runtime"
for m in kernel.wasm runtime.wasm; do [ "$(wasm-objdump -x "$K/$m" 2>/dev/null | grep -c ks_lowered)" -ge 1 ] || die "$m is not K1 (no ks_lowered)"; done
C_KERNEL=$(sha "$K/kernel.wasm")
say "preflight: compiler c0ed/4669 - kernel ${C_KERNEL:0:16} (TALLYFIX) - runtime $(sha "$K/runtime.wasm" | cut -c1-16)"

# 3. records from pair6/records.tar.gz; records.py check must read stale 0 - doubled 0
if [ ! -d "$W/records/vs.macros" ]; then rm -rf "$W/records-x"; mkdir -p "$W/records-x"; step untar 900 tar -xzf "$P6/records.tar.gz" -C "$W/records-x" || die "untar"; mv "$W/records-x/records" "$W/records"; fi
step records-check 300 python3 "$V/toolchain/records.py" check "$W/records"
grep -a -q "stale 0" "$W/logs/records-check.log" && grep -a -q "doubled 0" "$W/logs/records-check.log" || die "records check not clean: $(grep -a 'RECORDS-CHECK:' "$W/logs/records-check.log" | cut -c1-200)"
say "records: pair6 records check clean"

# 4. reprice the staged tree's prices.tsv from BYFORM_LEASH (the price-guard mechanism; staged tree only)
awk -F'\t' -v p="$GUARD_PRICE" 'BEGIN{OFS="\t"} $1=="link"{$2=p} $1=="land"{$2=p} {print}' "$V/toolchain/prices.tsv" > "$W/prices.tsv.new" && mv "$W/prices.tsv.new" "$V/toolchain/prices.tsv"
awk -F'\t' -v p="$GUARD_PRICE" '$1=="link"&&$2==p{l=1} $1=="land"&&$2==p{d=1} END{exit !(l&&d)}' "$V/toolchain/prices.tsv" || die "reprice did not land"
say "prices.tsv repriced: link/land = ${GUARD_PRICE} (guard stop = BYFORM_LEASH = ${BYFORM_LEASH})"

# 5. source commit (pair-build2 st_commit recipe: vs/src vs/test vs/scripts; pair + kernel binaries reset out)
cd "$T" || die "cd T"
git add -A -- vs/src vs/test vs/scripts
for f in $PAIR_FILES kernel.wasm runtime.wasm; do git reset -q -- "vs/src/vs/kernel/wasm/$f" 2>/dev/null; done
if git diff --cached --quiet; then C=$(git rev-parse HEAD); else git -c user.name=repro-pair6 -c user.email=repro@local commit -q -m "repro-pair6: pair6 pinned sources (local, not pushed)" || die "git commit failed"; C=$(git rev-parse HEAD); fi
say "source commit: $C"

# 6. calm-window gate before the link: load1 < 10 (Mac venue rule), three samples 20 s apart, cap 3600 s
s=0; waited=0; L=99
while [ $s -lt 3 ]; do L=$(cut -d' ' -f1 /proc/loadavg); if awk "BEGIN{exit !($L < 10)}"; then s=$((s+1)); else s=0; fi; if [ $s -lt 3 ]; then sleep 20; waited=$((waited+20)); fi; [ $waited -gt 3600 ] && die "calm-window gate not met in 3600 s (last load1 $L)"; done
say "calm-window gate green after ${waited}s (load1 $L)"

# 7. link (pair-build2 st_link commands verbatim)
rm -rf "$V/records"; cp -a "$W/records" "$V/records" || die "install records into tree"
rm -rf "$W/stream" "$W/link"
step linkstream 300 bash -c 'cd "$1" && python3 toolchain/records.py linkstream "$1/records" "$2"' _ "$V" "$W/stream"
step byform-link "$BYFORM_LEASH" bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 toolchain/byform-link "$2" "$3"' _ "$V" "$W/link" "$W/stream"
[ -s "$W/link/byform.wasm" ] || die "byform-link wrote no byform.wasm"
say "byform.wasm: $(sha "$W/link/byform.wasm") (pair 6 link product would be the pair itself after land)"

# 8. land (pair-build2 st_land commands; a speed-gate-only stop still banks all nine files)
lrc=0; ( step byform-land "$BYFORM_LEASH" bash -c 'cd "$1" && toolchain/byform-land "$2" "$3"' _ "$V" "$W/link" "$C" ) || lrc=$?
grep -aE 'SPEED-GATE: ' "$W/logs/byform-land.log" | tail -1 | tee -a "$W/logs/driver.log"
if [ $lrc != 0 ]; then grep -aq "THE SPEED GATE rc=" "$W/logs/byform-land.log" || die "byform-land failed before its speed gate (rc=$lrc)"; say "land stopped at its speed gate alone - pair taken from the land output"; fi
L=$W/link/land
for f in $PAIR_FILES; do [ -s "$L/$f" ] || die "landed file missing or EMPTY: $L/$f (half-pair signature)"; done

# 9. verdict: the new pair (the kernel changed, so no byte match against pair6/pair is expected)
for f in $PAIR_FILES; do say "LANDED $f $(sha "$L/$f" | cut -c1-16)"; done
mkdir -p "$W/pair6k"; for f in $PAIR_FILES; do cp -a "$L/$f" "$W/pair6k/"; done; cp -a "$K/kernel.wasm" "$K/runtime.wasm" "$W/pair6k/"
echo "REPRO-VERDICT: PAIR 6K LANDED - builder $(sha "$L/valuescript.wasm" | cut -c1-16) - core $(sha "$L/valuescript-core.wasm" | cut -c1-16) - kernel ${C_KERNEL:0:16}"
say "DONE"

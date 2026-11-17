#!/bin/bash
# control-r8.sh <work> — THE BASELINE, RE-DERIVED (CLAUDE.md "Phantom defects", RECONCILE): origin/1brc's exact tree (R8's
# sources, records and pair) in a fresh local clone, linked the way CP5 and its probes link (linkstream · byform-link with
# KERNEL_KEYSTREAM=1, the tree's own R8 builder installed), then the builder's `core` verb — the step CP5's land dies in.
# CORE-OK: the method reproduces a working R8 and the trap lives in CP5's tree. CORE-TRAPS: the method itself is suspect.
# ONE log on stdout; failures write DIE; the verdict line is CONTROL-VERDICT.
set -uo pipefail
W=$(mkdir -p "${1:?work}" && cd "$1" && pwd); T=$W/tree
export PATH=/root/.local/opt/wabt-1.0.39/bin:$PATH TMPDIR=$W/tmp VS_PROCEDURE_STALE_OK=1; mkdir -p $W/tmp
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
die(){ say "DIE $*"; echo "CONTROL-VERDICT: FAILED-TO-RUN - $*"; exit 1; }
step(){ local n=$1 l=$2; shift 2; say "STEP $n"; local s=$(date +%s); timeout "$l" "$@" > $W/$n.log 2>&1; local rc=$?; tail -3 $W/$n.log | cut -c1-240 | sed "s/^/  [$n] /"; say "STEP $n rc=$rc $(( $(date +%s) - s ))s"; return $rc; }
if [ ! -d $T/.git ]; then
  step clone 600 git clone -q --no-checkout /home/user/valuescript $T || die clone
  git -C $T checkout -q --detach "$(git -C /home/user/valuescript rev-parse origin/1brc)" || die checkout
fi
ln -sfn . $T/vs
say "CONTROL tree $(git -C $T log --oneline -1 | cut -c1-60) builder $(sha256sum $T/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) kernel $(sha256sum $T/src/vs/kernel/wasm/kernel.wasm | cut -c1-16)"
[ "${CONTROL_DRY:-0}" = 1 ] && { say "DRY-OK"; exit 0; }
SB=$(git -C $T log --format=%H --grep='^repro-pair6' -1); cp -a $T/src/vs/core_vars.vs $W/core_vars.keep.vs
git -C $T show "$SB:src/vs/core_vars.vs" > $T/src/vs/core_vars.vs || die "core_vars pin"
step check 600 bash -c 'cd "$1" && python3 vs/toolchain/records.py check vs/records' _ "$T"
cp -a $W/core_vars.keep.vs $T/src/vs/core_vars.vs
grep -a '^RECORDS-CHECK:' $W/check.log | cut -c1-200
rm -rf $W/stream $W/link
step linkstream 300 bash -c 'cd "$1" && python3 vs/toolchain/records.py linkstream "$1/vs/records" "$2"' _ "$T" "$W/stream" || die linkstream
step link 1500 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 vs/toolchain/byform-link "$2" "$3"' _ "$T" "$W/link" "$W/stream" || die link
[ -s $W/link/byform.wasm ] || die "no byform.wasm"
mkdir -p $W/core; cp -a $W/link/byform.wasm $W/core/valuescript.wasm
# THIS builder's core.drop, derived as byform-land derives it (core-modules over the builder and toolchain/core-set.tsv):
# a drop list is per builder — the first probes reused CP5's, so their verdicts were not clean evidence
( cd $T && . toolchain/tool-pair && c=$(tool_wasm core-modules $W/core-modules-compile.log) && \
  wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir /::/ "$c" \
    $W/core/valuescript.wasm $T/toolchain/core-set.tsv $W/core/valuescript-core.modules ) > $W/core-modules.log 2>&1 || die "core-modules"
awk -F'\t' '$1 == "drop" { print $3 "\t" $4 }' $W/core/valuescript-core.modules > $W/core/core.drop
[ -s $W/core/core.drop ] || die "core-modules wrote no drop list"
( cd $W/core && timeout 300 wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir "$W/core::/" valuescript.wasm core drop core.drop valuescript.wasm > core.out 2> core.err ); crc=$?
say "core verb rc=$crc $(grep -a -m1 -oE 'memory fault at wasm address 0x[0-9a-f]+|wasm trap: [a-z ]+' $W/core/core.err)"
if [ $crc = 0 ] && [ -s $W/core/valuescript-core.wasm ]; then echo "CONTROL-VERDICT: CORE-OK (origin/1brc relinked; builder $(sha256sum $W/link/byform.wasm | cut -c1-16))"; else echo "CONTROL-VERDICT: CORE-TRAPS (origin/1brc relinked; rc $crc)"; fi

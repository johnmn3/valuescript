#!/bin/bash
# probe-all-r8.sh <clone> <cp5-work> <probe-dir> <corpus-records-dir> <program-runtime-renc> <vars-renc> — PROBE F: every source
# CP5 changed taken from origin/1brc (the six corpus files + the program_runtime and vars ports; the kernel is R8's already),
# their records assembled from earlier probes (probe E's corpus mint, probe C's and probe A's port re-encodes), checked,
# linked, and the builder's `core` verb run with an empty drop list. ONE log; failures DIE; the verdict is PROBE-VERDICT.
set -uo pipefail
V=$(cd "$1" && pwd); K=$V/src/vs/kernel/wasm; D=$(cd "$2" && pwd); P=$(mkdir -p "$3" && cd "$3" && pwd); RC=$4; RPR=$5; RVA=$6
export PATH=/root/.local/opt/wabt-1.0.39/bin:$PATH TMPDIR=$P/tmp VS_PROCEDURE_STALE_OK=1; mkdir -p $P/tmp $P/keep
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
FILES="core.vs analyzer.vs jit_wasm.vs macros.vs reader.vs wasm/backend.vs kernel/wasm/program_runtime.vs kernel/wasm/vars.vs"
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
for f in $FILES; do mkdir -p $P/keep/$(dirname $f); cp -a $V/src/vs/$f $P/keep/$f; done; cp -a $V/src/vs/core_vars.vs $P/core_vars.keep.vs
restore(){ for f in $FILES; do cp -a $P/keep/$f $V/src/vs/$f; done; cp -a $P/core_vars.keep.vs $V/src/vs/core_vars.vs; for f in $PAIR_FILES; do cp -a $D/r8/$f $K/$f; done; }
die(){ restore; say "DIE $*"; echo "PROBE-VERDICT: FAILED-TO-RUN - $*"; exit 1; }
step(){ local n=$1 l=$2; shift 2; say "STEP $n"; local s=$(date +%s); timeout "$l" "$@" > $P/$n.log 2>&1; local rc=$?; tail -3 $P/$n.log | cut -c1-240 | sed "s/^/  [$n] /"; say "STEP $n rc=$rc $(( $(date +%s) - s ))s"; return $rc; }
say "PROBE F: every CP5 change from origin/1brc (corpus records $RC, ports $RPR $RVA)"
for f in $FILES; do git -C $V show "origin/1brc:src/vs/$f" > $V/src/vs/$f || die "no $f"; done
for f in $PAIR_FILES; do cp -a $D/p16/$f $K/$f; done
SB=$(git -C $V log --format=%H --grep='^repro-pair6' -1); git -C $V show "$SB:src/vs/core_vars.vs" > $V/src/vs/core_vars.vs || die pin
rm -rf $P/records; cp -a $RC $P/records; rm -rf $P/records/vs.kernel.wasm.program-runtime $P/records/vs.kernel.wasm.vars
cp -a $RPR $P/records/ && cp -a $RVA $P/records/ || die "port records"
step check 600 bash -c 'cd "$1" && python3 vs/toolchain/records.py check "$2"' _ "$V" "$P/records"
grep -a '^RECORDS-CHECK:' $P/check.log | cut -c1-200
grep -aq 'stale 0' $P/check.log && grep -aq 'doubled 0' $P/check.log || die "check not clean: $(grep -a STALE $P/check.log | head -2)"
cp -a $P/core_vars.keep.vs $V/src/vs/core_vars.vs; for f in $PAIR_FILES; do cp -a $D/r8/$f $K/$f; done
step linkstream 300 bash -c 'cd "$1" && python3 vs/toolchain/records.py linkstream "$2" "$3"' _ "$V" "$P/records" "$P/stream" || die linkstream
step link 1500 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 vs/toolchain/byform-link "$2" "$3"' _ "$V" "$P/link" "$P/stream" || die link
restore
mkdir -p $P/core; cp -a $P/link/byform.wasm $P/core/valuescript.wasm; : > $P/core/core.drop
( cd $P/core && timeout 300 wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir "$P/core::/" valuescript.wasm core drop core.drop valuescript.wasm > core.out 2> core.err ); crc=$?
say "core verb (empty drop) rc=$crc $(grep -a -m1 -oE 'memory fault at wasm address 0x[0-9a-f]+|wasm trap: [a-z ]+' $P/core/core.err)"
[ $crc = 0 ] && [ -s $P/core/valuescript-core.wasm ] && echo "PROBE-VERDICT: CORE-OK (every CP5 change from origin/1brc)" || echo "PROBE-VERDICT: CORE-TRAPS (every CP5 change from origin/1brc; rc $crc)"

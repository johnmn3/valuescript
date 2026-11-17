#!/bin/bash
# probe-h.sh <clone> <cp5-work> <probe-dir> — PROBE H, THE RACE LANE'S MINTER: CP5's intended sources (the clone as it is)
# minted by pair 13's builder b35b5bb0 (4b90c246c — the builder the race lane mints every R pair's records with, before the
# fold optimizations pairs 14-16 added), into a FRESH root seeded with the kernel ports' records only (so b35b5bb0 is the
# builder of record, no cutoff against another), the three changed ports re-encoded by it; checked, linked, and the
# builder's `core` verb run with an empty drop list. core_vars is pinned from before the re-encodes to the check. ONE log;
# failures DIE; the verdict is PROBE-VERDICT.
set -uo pipefail
V=$(cd "$1" && pwd); K=$V/src/vs/kernel/wasm; D=$(cd "$2" && pwd); P=$(mkdir -p "$3" && cd "$3" && pwd); H=$(cd "$(dirname "$0")/.." && pwd)
export PATH=/root/.local/opt/wabt-1.0.39/bin:$PATH TMPDIR=$P/tmp VS_PROCEDURE_STALE_OK=1; mkdir -p $P/tmp
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
cp -a $V/src/vs/core_vars.vs $P/core_vars.keep.vs
restore(){ cp -a $P/core_vars.keep.vs $V/src/vs/core_vars.vs; for f in $PAIR_FILES; do cp -a $D/r8/$f $K/$f; done; }
die(){ restore; say "DIE $*"; echo "PROBE-VERDICT: FAILED-TO-RUN - $*"; exit 1; }
step(){ local n=$1 l=$2; shift 2; say "STEP $n"; local s=$(date +%s); timeout "$l" "$@" > $P/$n.log 2>&1; local rc=$?; tail -3 $P/$n.log | cut -c1-240 | sed "s/^/  [$n] /"; say "STEP $n rc=$rc $(( $(date +%s) - s ))s"; return $rc; }
if [ ! -s $D/p13/valuescript.wasm ]; then mkdir -p $D/p13; for f in $PAIR_FILES; do git -C $V show 4b90c246c:src/vs/kernel/wasm/$f > $D/p13/$f || die "p13 $f"; done; fi
[ "$(sha256sum $D/p13/valuescript.wasm | cut -c1-8)" = b35b5bb0 ] || die "pair 13's builder is not b35b5bb0"
for f in $PAIR_FILES; do cp -a $D/p13/$f $K/$f; done
say "PROBE H: clone $(git -C $V log --oneline -1 | cut -c1-50); installed $(sha256sum $K/valuescript.wasm | cut -c1-16) (pair 13)"
SB=$(git -C $V log --format=%H --grep='^repro-pair6' -1); git -C $V show "$SB:src/vs/core_vars.vs" > $V/src/vs/core_vars.vs || die pin
[ "${PROBE_DRY:-0}" = 1 ] && { restore; say DRY-OK; exit 0; }
for pn in program_runtime:vs.kernel.wasm.program-runtime vars:vs.kernel.wasm.vars boot:vs.kernel.wasm.boot; do
  PN=${pn%%:*}; NS=${pn#*:}
  step reenc-$PN 3600 bash $H/tools/reenc.sh $PN $NS $V $P/renc || die "reenc $PN: $(grep -a DIE $P/renc/reenc-$PN.log | tail -1)"
done
rm -rf $P/root $P/mint-work; mkdir -p $P/root
for ns in $(ls $D/records | grep '^vs\.kernel\.wasm\.'); do cp -a $D/records/$ns $P/root/; done
for pn in program_runtime:vs.kernel.wasm.program-runtime vars:vs.kernel.wasm.vars boot:vs.kernel.wasm.boot; do
  PN=${pn%%:*}; NS=${pn#*:}; rm -rf $P/root/$NS; cp -a $P/renc/renc-$PN/$NS $P/root/ || die "port $NS"; done
say "root seeded with $(ls $P/root | wc -l) kernel-port namespaces"
step mint 3600 bash -c 'cd "$1" && python3 vs/toolchain/mint-records "$2" "$3" --into-existing --serial universe' _ "$V" "$P/mint-work" "$P/root" || die "mint: $(grep -a 'STALE\|rror' $P/mint.log | head -2)"
step check 600 bash -c 'cd "$1" && python3 vs/toolchain/records.py check "$2"' _ "$V" "$P/root"
grep -a '^RECORDS-CHECK' $P/check.log | cut -c1-220
grep -aq 'stale 0' $P/check.log && grep -aq 'doubled 0' $P/check.log || die "check not clean: $(grep -a STALE $P/check.log | head -2)"
cp -a $P/core_vars.keep.vs $V/src/vs/core_vars.vs
rm -rf $P/stream $P/link
step linkstream 300 bash -c 'cd "$1" && python3 vs/toolchain/records.py linkstream "$2" "$3"' _ "$V" "$P/root" "$P/stream" || die linkstream
step link 1500 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 vs/toolchain/byform-link "$2" "$3"' _ "$V" "$P/link" "$P/stream" || die link
restore
mkdir -p $P/core; cp -a $P/link/byform.wasm $P/core/valuescript.wasm; : > $P/core/core.drop
( cd $P/core && timeout 300 wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir "$P/core::/" valuescript.wasm core drop core.drop valuescript.wasm > core.out 2> core.err ); crc=$?
say "core verb (empty drop) rc=$crc $(grep -a -m1 -oE 'memory fault at wasm address 0x[0-9a-f]+|wasm trap: [a-z ]+' $P/core/core.err)"
[ $crc = 0 ] && [ -s $P/core/valuescript-core.wasm ] && echo "PROBE-VERDICT: CORE-OK (pair 13 minted CP5's sources; builder $(sha256sum $P/link/byform.wasm | cut -c1-16))" || echo "PROBE-VERDICT: CORE-TRAPS (pair 13 minted CP5's sources; rc $crc)"

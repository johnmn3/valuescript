#!/bin/bash
# probe-corpus.sh <clone> <cp5-work> <probe-dir> <ref> <corpus-file>… — a PROBE LINK over CP5's checked records with the
# named corpus files (paths under src/vs, e.g. core.vs wasm/backend.vs) taken from <ref>'s text and minted (pair 16's builder,
# core_vars pinned, as CP5's mint), the tree checked, linkstream, byform-link; then the builder's `core` verb with an EMPTY
# drop list (CP5's builder traps there with any drop list; R8's passes with an empty one). The clone's sources are restored
# on every exit path. ONE log on stdout; failures write DIE; the verdict line is PROBE-VERDICT.
set -uo pipefail
V=$(cd "${1:?clone}" && pwd); K=$V/src/vs/kernel/wasm; D=$(cd "${2:?cp5 work}" && pwd); P=$(mkdir -p "${3:?probe dir}" && cd "$3" && pwd)
REF=${4:?ref}; shift 4; FILES="$*"; [ -n "$FILES" ] || { echo "no files"; exit 2; }
export PATH=/root/.local/opt/wabt-1.0.39/bin:$PATH TMPDIR=$P/tmp VS_PROCEDURE_STALE_OK=1; mkdir -p $P/tmp $P/keep
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
sha(){ sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
for f in $FILES; do mkdir -p $P/keep/$(dirname $f); cp -a $V/src/vs/$f $P/keep/$f; done; cp -a $V/src/vs/core_vars.vs $P/core_vars.keep.vs
restore(){ for f in $FILES; do cp -a $P/keep/$f $V/src/vs/$f; done; cp -a $P/core_vars.keep.vs $V/src/vs/core_vars.vs; for f in $PAIR_FILES; do cp -a $D/r8/$f $K/$f; done; }
die(){ restore; say "DIE $*"; echo "PROBE-VERDICT: FAILED-TO-RUN - $*"; exit 1; }
step(){ local n=$1 l=$2; shift 2; say "STEP $n"; local s=$(date +%s); timeout "$l" "$@" > $P/$n.log 2>&1; local rc=$?; tail -3 $P/$n.log | cut -c1-240 | sed "s/^/  [$n] /"; say "STEP $n rc=$rc $(( $(date +%s) - s ))s"; return $rc; }
say "PROBE corpus {$FILES} from $REF over CP5's records; clone $(git -C $V log --oneline -1 | cut -c1-50)"
[ -d $D/records ] && [ -s $D/p16/valuescript.wasm ] && [ -s $D/r8/valuescript.wasm ] || die "CP5 work dir incomplete"
for f in $FILES; do git -C $V show "$REF:src/vs/$f" > $V/src/vs/$f || die "no src/vs/$f at $REF"; done
for f in $PAIR_FILES; do cp -a $D/p16/$f $K/$f; done
SB=$(git -C $V log --format=%H --grep='^repro-pair6' -1); git -C $V show "$SB:src/vs/core_vars.vs" > $V/src/vs/core_vars.vs || die "core_vars pin"
[ "${PROBE_DRY:-0}" = 1 ] && { restore; say "DRY-OK: {$FILES} at $REF staged and restored"; exit 0; }
rm -rf $P/records $P/mint-work; cp -a $D/records $P/records
args=""; for f in $FILES; do args="$args src/vs/$f=src/vs/$f"; done
step mint 3600 bash -c 'cd "$1" && shift && python3 vs/toolchain/mint-records "$@"' _ "$V" "$P/mint-work" "$P/records" --into-existing --serial $args || die "mint: $(grep -a 'STALE\|rror' $P/mint.log | head -2)"
step check 600 bash -c 'cd "$1" && python3 vs/toolchain/records.py check "$2"' _ "$V" "$P/records"
grep -a '^RECORDS-CHECK:' $P/check.log | cut -c1-200
grep -aq 'stale 0' $P/check.log && grep -aq 'doubled 0' $P/check.log || die "check not clean: $(grep -a STALE $P/check.log | head -2)"
cp -a $P/core_vars.keep.vs $V/src/vs/core_vars.vs; for f in $PAIR_FILES; do cp -a $D/r8/$f $K/$f; done
rm -rf $P/stream $P/link
step linkstream 300 bash -c 'cd "$1" && python3 vs/toolchain/records.py linkstream "$2" "$3"' _ "$V" "$P/records" "$P/stream" || die linkstream
step link 1500 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 vs/toolchain/byform-link "$2" "$3"' _ "$V" "$P/link" "$P/stream" || die link
[ -s $P/link/byform.wasm ] || die "no byform.wasm"
restore
mkdir -p $P/core; cp -a $P/link/byform.wasm $P/core/valuescript.wasm; : > $P/core/core.drop
( cd $P/core && timeout 300 wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir "$P/core::/" valuescript.wasm core drop core.drop valuescript.wasm > core.out 2> core.err ); crc=$?
say "core verb (empty drop) rc=$crc $(grep -a -m1 -oE 'memory fault at wasm address 0x[0-9a-f]+|wasm trap: [a-z ]+' $P/core/core.err)"
if [ $crc = 0 ] && [ -s $P/core/valuescript-core.wasm ]; then echo "PROBE-VERDICT: CORE-OK ({$FILES} from $REF; builder $(sha $P/link/byform.wasm | cut -c1-16))"; else echo "PROBE-VERDICT: CORE-TRAPS ({$FILES} from $REF; rc $crc)"; fi

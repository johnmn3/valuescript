#!/bin/bash
# probe-port.sh <clone> <cp5-work> <probe-dir> <port> <ns> <source-ref> — a PROBE LINK (procedure: a kernel fix is proven by a
# probe pair, never a landing): over a copy of CP5's checked records, one kernel port re-encoded from <source-ref>'s text
# (e.g. origin/1brc), the tree checked, linkstream, byform-link; then the builder's `core` verb — the step CP5's land
# dies in — run on the probe's byform.wasm. ONE log on stdout; failures write DIE; the verdict line is PROBE-VERDICT.
# The clone's port source is that ref's for the probe's duration and restored on every exit path.
set -uo pipefail
V=$(cd "${1:?clone}" && pwd); K=$V/src/vs/kernel/wasm; D=$(cd "${2:?cp5 work}" && pwd); P=$(mkdir -p "${3:?probe dir}" && cd "$3" && pwd)
PN=${4:?port}; NS=${5:?ns}; REF=${6:?source ref}; H=$(cd "$(dirname "$0")/.." && pwd)
export PATH=/root/.local/opt/wabt-1.0.39/bin:$PATH TMPDIR=$P/tmp VS_PROCEDURE_STALE_OK=1; mkdir -p $P/tmp
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
sha(){ sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
# PROBE_ALSO="<port> …": other ports whose SOURCES are also taken from REF for the probe (their records must already be REF's
# in the base records, e.g. a previous probe's) — the tree check reads every port's source. PROBE_REUSE=1: an existing
# re-encode in <probe-dir>/renc is used as it is.
ALSO=${PROBE_ALSO:-}
cp -a $K/$PN.vs $P/$PN.keep.vs; cp -a $V/src/vs/core_vars.vs $P/core_vars.keep.vs; for a in $ALSO; do cp -a $K/$a.vs $P/$a.keep.vs; done
restore(){ cp -a $P/$PN.keep.vs $K/$PN.vs; for a in $ALSO; do cp -a $P/$a.keep.vs $K/$a.vs; done; cp -a $P/core_vars.keep.vs $V/src/vs/core_vars.vs; for f in $PAIR_FILES; do cp -a $D/r8/$f $K/$f; done; }
die(){ restore; say "DIE $*"; echo "PROBE-VERDICT: FAILED-TO-RUN - $*"; exit 1; }
step(){ local n=$1 l=$2; shift 2; say "STEP $n"; local s=$(date +%s); timeout "$l" "$@" > $P/$n.log 2>&1; local rc=$?; tail -3 $P/$n.log | cut -c1-240 | sed "s/^/  [$n] /"; say "STEP $n rc=$rc $(( $(date +%s) - s ))s"; return $rc; }
say "PROBE $PN from $REF over CP5's records ($D/records); clone $(git -C $V log --oneline -1 | cut -c1-50)"
[ -d $D/records ] && [ -s $D/p16/valuescript.wasm ] && [ -s $D/r8/valuescript.wasm ] || die "CP5 work dir incomplete"
git -C $V show "$REF:src/vs/kernel/wasm/$PN.vs" > $K/$PN.vs || die "no $PN.vs at $REF"
for a in $ALSO; do git -C $V show "$REF:src/vs/kernel/wasm/$a.vs" > $K/$a.vs || die "no $a.vs at $REF"; done
for f in $PAIR_FILES; do cp -a $D/p16/$f $K/$f; done
SB=$(git -C $V log --format=%H --grep='^repro-pair6' -1); git -C $V show "$SB:src/vs/core_vars.vs" > $V/src/vs/core_vars.vs || die "core_vars pin"
[ "${PROBE_DRY:-0}" = 1 ] && { restore; say "DRY-OK: $PN at $REF staged and restored"; exit 0; }
if [ "${PROBE_REUSE:-0}" = 1 ] && [ -d $P/renc/renc-$PN/$NS ]; then say "reenc: reused $P/renc/renc-$PN"; else
step reenc 1800 bash $H/tools/reenc.sh $PN $NS $V $P/renc || die "reenc: $(grep -a DIE $P/renc/reenc-$PN.log | tail -1)"; fi
rm -rf $P/records; cp -a $D/records $P/records; rm -rf $P/records/$NS; cp -a $P/renc/renc-$PN/$NS $P/records/ || die "splice"
step check 600 bash -c 'cd "$1" && python3 vs/toolchain/records.py check "$2"' _ "$V" "$P/records"
grep -a '^RECORDS-CHECK:' $P/check.log | cut -c1-200
grep -aq 'stale 0' $P/check.log && grep -aq 'doubled 0' $P/check.log || die "check not clean: $(grep -a STALE $P/check.log | head -2)"
cp -a $P/core_vars.keep.vs $V/src/vs/core_vars.vs; for f in $PAIR_FILES; do cp -a $D/r8/$f $K/$f; done
rm -rf $P/stream $P/link
step linkstream 300 bash -c 'cd "$1" && python3 vs/toolchain/records.py linkstream "$2" "$3"' _ "$V" "$P/records" "$P/stream" || die linkstream
step link 1500 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 vs/toolchain/byform-link "$2" "$3"' _ "$V" "$P/link" "$P/stream" || die link
[ -s $P/link/byform.wasm ] || die "no byform.wasm"
mkdir -p $P/core; cp -a $P/link/byform.wasm $P/core/valuescript.wasm
# THIS builder's core.drop, derived as byform-land derives it (core-modules over the builder and toolchain/core-set.tsv):
# a drop list is per builder — the first probes reused CP5's, so their verdicts were not clean evidence
( cd $V && . toolchain/tool-pair && c=$(tool_wasm core-modules $P/core-modules-compile.log) && \
  wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir /::/ "$c" \
    $P/core/valuescript.wasm $V/toolchain/core-set.tsv $P/core/valuescript-core.modules ) > $P/core-modules.log 2>&1 || die "core-modules"
awk -F'\t' '$1 == "drop" { print $3 "\t" $4 }' $P/core/valuescript-core.modules > $P/core/core.drop
[ -s $P/core/core.drop ] || die "core-modules wrote no drop list"
( cd $P/core && timeout 300 wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir "$P/core::/" valuescript.wasm core drop core.drop valuescript.wasm > core.out 2> core.err ); crc=$?
restore
say "core verb rc=$crc $(grep -a -m1 -oE 'memory fault at wasm address 0x[0-9a-f]+|wasm trap: [a-z ]+' $P/core/core.err)"
if [ $crc = 0 ] && [ -s $P/core/valuescript-core.wasm ]; then echo "PROBE-VERDICT: CORE-OK ($PN from $REF; builder $(sha $P/link/byform.wasm | cut -c1-16))"; else echo "PROBE-VERDICT: CORE-TRAPS ($PN from $REF; rc $crc)"; fi

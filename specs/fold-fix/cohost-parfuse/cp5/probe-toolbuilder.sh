#!/bin/bash
# probe-toolbuilder.sh <clone> <cp5-work> <probe-dir> <records> <installed: p16|r8> <ref-for-sources|HEAD> — PROBE G: the same
# records linked with a chosen builder INSTALLED (byform-link's tools — the template's cutters — are compiled by the
# installed builder, toolchain/tool-pair), then the builder's `core` verb with an empty drop list. Sources stay as the
# clone has them unless <ref> names one for the eight files CP5 changed. ONE log; failures DIE; verdict PROBE-VERDICT.
set -uo pipefail
V=$(cd "$1" && pwd); K=$V/src/vs/kernel/wasm; D=$(cd "$2" && pwd); P=$(mkdir -p "$3" && cd "$3" && pwd); R=$4; INST=$5; REF=$6
export PATH=/root/.local/opt/wabt-1.0.39/bin:$PATH TMPDIR=$P/tmp VS_PROCEDURE_STALE_OK=1; mkdir -p $P/tmp $P/keep
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
FILES="core.vs analyzer.vs jit_wasm.vs macros.vs reader.vs wasm/backend.vs kernel/wasm/program_runtime.vs kernel/wasm/vars.vs"
# PROBE_LAUNCHER_REF=<ref>: scripts/vs-wasm-leg from that ref too (byform-link's tools are compiled through the launcher's
# --tool compile, toolchain/tool-pair tool_wasm)
LREF=${PROBE_LAUNCHER_REF:-}; cp -a $V/scripts/vs-wasm-leg $P/vs-wasm-leg.keep
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
for f in $FILES; do mkdir -p $P/keep/$(dirname $f); cp -a $V/src/vs/$f $P/keep/$f; done
restore(){ for f in $FILES; do cp -a $P/keep/$f $V/src/vs/$f; done; cp -a $P/vs-wasm-leg.keep $V/scripts/vs-wasm-leg; for f in $PAIR_FILES; do cp -a $D/r8/$f $K/$f; done; }
die(){ restore; say "DIE $*"; echo "PROBE-VERDICT: FAILED-TO-RUN - $*"; exit 1; }
step(){ local n=$1 l=$2; shift 2; say "STEP $n"; local s=$(date +%s); timeout "$l" "$@" > $P/$n.log 2>&1; local rc=$?; tail -3 $P/$n.log | cut -c1-240 | sed "s/^/  [$n] /"; say "STEP $n rc=$rc $(( $(date +%s) - s ))s"; return $rc; }
[ "$REF" != HEAD ] && for f in $FILES; do git -C $V show "$REF:src/vs/$f" > $V/src/vs/$f || die "no $f"; done
[ -n "$LREF" ] && { git -C $V show "$LREF:scripts/vs-wasm-leg" > $V/scripts/vs-wasm-leg || die "no launcher at $LREF"; }
for f in $PAIR_FILES; do cp -a $D/$INST/$f $K/$f; done
say "PROBE G (launcher ${LREF:-as is}): records $R, installed builder $(sha256sum $K/valuescript.wasm | cut -c1-16) ($INST), sources ${REF}"
rm -rf $P/stream $P/link
step linkstream 300 bash -c 'cd "$1" && python3 vs/toolchain/records.py linkstream "$2" "$3"' _ "$V" "$R" "$P/stream" || die linkstream
step link 1500 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 vs/toolchain/byform-link "$2" "$3"' _ "$V" "$P/link" "$P/stream" || die link
restore
mkdir -p $P/core; cp -a $P/link/byform.wasm $P/core/valuescript.wasm; : > $P/core/core.drop
( cd $P/core && timeout 300 wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir "$P/core::/" valuescript.wasm core drop core.drop valuescript.wasm > core.out 2> core.err ); crc=$?
say "core verb (empty drop) rc=$crc $(grep -a -m1 -oE 'memory fault at wasm address 0x[0-9a-f]+|wasm trap: [a-z ]+' $P/core/core.err)"
[ $crc = 0 ] && [ -s $P/core/valuescript-core.wasm ] && echo "PROBE-VERDICT: CORE-OK (installed $INST)" || echo "PROBE-VERDICT: CORE-TRAPS (installed $INST; rc $crc)"

#!/bin/bash
# u5-dev.sh <label> — a PROBE link of the merged records as a `:direct` builder (the core-verb check) (docs/procedure.md §1.7: linkstream + one
# byform-link; a lane never lands): the mint root /home/user/w/wt/u5mint (pair 13's builder installed, R9D's kernel.wasm
# and runtime.wasm — the race lineage's link root, as the coordinator's clone) with the worktree's records in place, then
# r9-dev.sh's two commands. Writes /home/user/w/runs/u5/<label>/{link.log,summary}; the image is <label>/work/byform.wasm.
set -uo pipefail
LBL=$1; U5=/home/user/w/wt/u5; M=/home/user/w/wt/u5mint; X=/home/user/w/runs/u5/$LBL
rm -rf $X; mkdir -p $X/tmp; S=$X/summary; : > $S
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" >> $S; }
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH VS_PROCEDURE_STALE_OK=1
rm -rf $M/records; cp -a $U5/records $M/records || { say "DIE copy records"; exit 1; }
for f in src/vs/toolchain/bake.vs src/vs/toolchain/bytes.vs; do cmp -s $U5/$f $M/$f || { say "DIE $f differs from the worktree's"; exit 1; }; done
say "link root $M · builder $(sha256sum < $M/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) · kernel $(sha256sum < $M/src/vs/kernel/wasm/kernel.wasm | cut -c1-16) · runtime $(sha256sum < $M/src/vs/kernel/wasm/runtime.wasm | cut -c1-16) · records = worktree $(git -C $U5 rev-parse --short HEAD)+index"
t0=$(date +%s)
(cd $M && TMPDIR=$X/tmp timeout 600 python3 vs/toolchain/records.py linkstream vs/records $X/stream) > $X/link.log 2>&1; rc=$?
say "linkstream rc=$rc in $(( $(date +%s) - t0 )) s"; [ $rc = 0 ] || exit 1
t0=$(date +%s)
(cd $M && TMPDIR=$X/tmp KERNEL_KEYSTREAM=1 timeout 1500 vs/toolchain/byform-link $X/work $X/stream) >> $X/link.log 2>&1; rc=$?
say "byform-link (:direct) rc=$rc in $(( $(date +%s) - t0 )) s · $(grep -a 'byform VALID\|ARM-CHECK\|UNRESOLVED-CALLEES' $X/link.log | tr '\n' '|' | cut -c1-500)"
[ $rc = 0 ] && [ -s $X/work/byform.wasm ] || { grep -a 'DIE\|FATAL\|error\|Error' $X/link.log | tail -5 | cut -c1-300 >> $S; exit 1; }
say "DEV IMAGE $X/work/byform.wasm sha $(sha256sum < $X/work/byform.wasm | cut -c1-16) · symtab $(ls $X/work/byform.symtab 2>/dev/null)"
say "DONE"
# the builder's own verb (r9's land FATAL; the check R9 lacked): `core valuescript.wasm` over itself must print an M row, rc 0
C=$X/core; rm -rf $C; mkdir -p $C; cp $X/work/byform.wasm $C/valuescript.wasm
t0=$(date +%s)
(cd $C && timeout 600 wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir $C::/ valuescript.wasm core valuescript.wasm) > $C/core.out 2> $C/core.err; rc=$?
say "CORE VERB rc=$rc in $(( $(date +%s) - t0 )) s · $(grep -a '^[SM] ' $C/core.out $C/core.err | tr '\n' '|' | cut -c1-200) · $(tail -2 $C/core.err | tr '\n' '|' | cut -c1-200)"

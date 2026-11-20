#!/bin/bash
# r10-mintdiag.sh — DIAGNOSTIC (never landed): which site turns the core walk's mint rule off in R10 (the land refused the
# core: `E 1826 40311 1 0`, the walk's coarse fallback; R8 read `E 7580 293487 0 0`). boot.vs instrumented by
# tools/mintoff_instr.py (`MINTOFF <site> <a> <b> <c>` on stderr, once), the boot port re-encoded (tools/reenc.sh) with
# R9D's launcher in the clone (the merged launcher + the R9D pair build broken tools — LOG 8:58 PM ET), its records swapped
# into the clone's tree for a :direct link, then the linked builder's own `core valuescript.wasm`. Every file restored on
# ANY exit: boot.vs, the launcher, the clone's boot records.
set -uo pipefail
T=/home/user/w/wt/tree; X=/home/user/w/wt/r10m; RN=/home/user/w/wt/renc; H=/home/user/valuescript/specs/fold-fix/race-nk
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH VS_PROCEDURE_STALE_OK=1
rm -rf $X; mkdir -p $X/keep $X/tmp; S=$X/summary; : > $S
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" >> $S; }
git -C $T log -1 --format=%s | grep -q '^R10: ' || { say "DIE clone not at R10"; exit 1; }
cp -a $T/src/vs/kernel/wasm/boot.vs $X/keep/boot.vs; cp -a $T/scripts/vs-wasm-leg $X/keep/vs-wasm-leg; cp -a $T/records/vs.kernel.wasm.boot $X/keep/
RESTORED=0
restore(){ [ $RESTORED = 1 ] && return; cp -a $X/keep/boot.vs $T/src/vs/kernel/wasm/boot.vs; cp -a $X/keep/vs-wasm-leg $T/scripts/vs-wasm-leg
  rm -rf $T/records/vs.kernel.wasm.boot; cp -a $X/keep/vs.kernel.wasm.boot $T/records/; RESTORED=1
  say "restored: boot.vs, launcher, boot records · clone status: $(git -C $T status --porcelain | wc -l) changes"; }
trap restore EXIT
git -C $T show 0625311c4:scripts/vs-wasm-leg > $T/scripts/vs-wasm-leg
python3 -I $H/r10/tools/mintoff_instr.py $T/src/vs/kernel/wasm/boot.vs >> $S 2>&1 || { say "DIE instr"; exit 1; }
t0=$(date +%s); bash $H/tools/reenc.sh boot vs.kernel.wasm.boot; rc=$?
say "reenc boot rc=$rc in $(( $(date +%s) - t0 )) s · $(grep -a 'REENC-DONE\|DIE' $RN/reenc-boot.log | tail -1 | cut -c1-200)"
grep -q "REENC-DONE boot" $RN/reenc-boot.log || exit 1
rm -rf $T/records/vs.kernel.wasm.boot; cp -a $RN/renc-boot/vs.kernel.wasm.boot $T/records/
t0=$(date +%s)
(cd $T && TMPDIR=$X/tmp timeout 600 python3 vs/toolchain/records.py linkstream vs/records $X/stream) > $X/link.log 2>&1 || { say "DIE linkstream $(grep -a STALE $X/link.log | head -3 | tr '\n' '|')"; exit 1; }
(cd $T && TMPDIR=$X/tmp KERNEL_KEYSTREAM=1 timeout 1800 vs/toolchain/byform-link $X/work $X/stream) >> $X/link.log 2>&1; rc=$?
say "link rc=$rc in $(( $(date +%s) - t0 )) s · $(grep -a 'byform VALID' $X/link.log | tail -1 | cut -c1-90)"
restore
[ $rc = 0 ] && [ -s $X/work/byform.wasm ] || exit 1
C=$X/core; mkdir -p $C; cp $X/work/byform.wasm $C/valuescript.wasm
(cd $C && timeout 600 wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir $C::/ valuescript.wasm core valuescript.wasm) > $C/core.out 2> $C/core.err; rc=$?
say "CORE rc=$rc · $(grep -a '^MINTOFF\|^E \|^M ' $C/core.out $C/core.err | tr '\n' '|' | cut -c1-300)"
say "MINTDIAG DONE"

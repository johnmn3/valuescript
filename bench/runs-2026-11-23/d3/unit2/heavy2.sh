#!/bin/bash
# lane D3 unit 2 — ONE heavy sequence, run under the box lock AFTER CP18 lands and this branch is rebased onto it:
#   flock /home/user/w/heavy.lock bash bench/runs-2026-11-23/d3/unit2/heavy2.sh
# Its inputs are frozen in the commit it starts from (rule 22). Self-contained: every helper is in this tree; work and logs
# go to $OUT (default /home/user/w/d3u2), never the scratchpad.
#   0 the kernel leg (hamt.vs THE MAP'S STEP): KERNEL_KEYSTREAM=1 kernel-rebuild in a fresh dir, wat2wasm, the K1 census,
#     the new exports present; installed as src/vs/kernel/wasm/kernel.wasm
#   1 harvest core.vs, analyzer.vs, macros.vs through THE SESSION
#   2 re-encode the program_runtime port's records (dsl-emit K1 reference, kernel-census, encode parity, kernel-records)
#   3 commit kernel.wasm and the records
#   4 the probe pair (linkstream, byform-link, byform-land) through a vs root whose `vs` is a RELATIVE link (cap-std
#     refuses an absolute symlink under the tools' `--dir /::/`, MEASURED in unit 1)
#   5 the named tests and the bars on the probe pair (its nine files in the worktree for the runs only, restored after)
set -u -o pipefail
V=$(cd "$(dirname "$0")/../../../.." && pwd)
OUT=${OUT:-/home/user/w/d3u2}
B=$V/bench/runs-2026-11-23/d3
mkdir -p $OUT; L=$OUT/heavy2.log
ts(){ TZ=America/New_York date '+%H:%M:%S'; }
say(){ echo "$(ts) ET $*" | tee -a $L; }
die(){ say "STOP $*"; exit 1; }
cd $V || exit 1
[ -z "$(git status --porcelain -- src records)" ] || die "the tree has uncommitted source or records changes"
say "BEGIN heavy2 · HEAD $(git rev-parse --short HEAD) · load $(cut -d' ' -f1-3 /proc/loadavg)"
# the vs root: $OUT/root/vs -> this tree, relative
mkdir -p $OUT/root; rm -f $OUT/root/vs
ln -s "$(python3 -c 'import os,sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "$V" "$OUT/root")" $OUT/root/vs
P=$OUT/root; [ -f $P/vs/toolchain/session-start.py ] || die "vs root"
# 0 the kernel leg
K=$OUT/krb; rm -rf $K; mkdir -p $K; t0=$(date +%s)
KERNEL_KEYSTREAM=1 KERNEL_REBUILD_DIR=$K/dir bash scripts/kernel-rebuild $K/kernel.wat 160 > $OUT/kernel-rebuild.log 2>&1 || die "kernel-rebuild ($OUT/kernel-rebuild.log)"
wat2wasm --enable-threads --enable-exceptions --enable-multi-memory $K/kernel.wat -o $K/kernel.wasm 2> $OUT/kernel-wat2wasm.log || die "kernel wat2wasm"
ks=$(wasm-objdump -x -j Export $K/kernel.wasm | grep -c '"ks_lowered"')
cur=$(wasm-objdump -x -j Export $K/kernel.wasm | grep -cE '"hm_cur_(init|next)"')
say "kernel leg $(( $(date +%s) - t0 )) s · $(stat -c %s $K/kernel.wasm) B · ks_lowered=$ks · hm_cur exports=$cur"
[ "$ks" -ge 1 ] && [ "$cur" = 2 ] || die "kernel census (K1 and both hm_cur exports required)"
cp $K/kernel.wasm src/vs/kernel/wasm/kernel.wasm
# 1 harvest
t0=$(date +%s)
( cd $P && python3 $P/vs/toolchain/session-start.py harvest $P/vs/src/vs/core.vs=src/vs/core.vs $P/vs/src/vs/analyzer.vs=src/vs/analyzer.vs $P/vs/src/vs/macros.vs=src/vs/macros.vs ) > $OUT/harvest.log 2>&1
say "harvest $(( $(date +%s) - t0 )) s · $(grep -E '^HARVEST' $OUT/harvest.log | tail -1 | cut -c1-200)"
grep -q '^HARVEST: src' $OUT/harvest.log || { grep -E '^E |REFUSED' $OUT/harvest.log | head -5 >> $L; die "harvest"; }
# 2 the port's records
W=.work/d3-renc; rm -rf $W; mkdir -p $W/out $W/refs
MINTER=$(sha256sum < src/vs/kernel/wasm/valuescript.wasm | cut -d' ' -f1)
t0=$(date +%s)
bash scripts/vs-wasm-leg --cli compile toolchain/kernel-encode.vs -o $W/kernel-encode.wasm > $W/compile-encode.log 2>&1 || die "kernel-encode compile"
bash scripts/vs-wasm-leg --cli compile src/vs/kernel/wasm/wat-port.vs -o $W/wat-port.wasm > $W/compile-wat-port.log 2>&1 || die "wat-port compile"
KERNEL_KEYSTREAM=1 bash toolchain/dsl-emit $W/wat-port.wasm src/vs/kernel/wasm/program_runtime.vs $W/pr-k1.wat $W/emit-pr > $W/emit-pr.log 2>&1 || die "program_runtime K1 emit ($W/emit-pr.log)"
wat2wasm --enable-threads --enable-exceptions $W/pr-k1.wat -o $W/refs/pr-ref.wasm || die "wat2wasm of the K1 emit"
say "program_runtime K1 reference $(wc -c < $W/refs/pr-ref.wasm) B · $(( $(date +%s) - t0 )) s"
t0=$(date +%s); d=$W/program_runtime
KERNEL_CENSUS_CHUNK=16 bash toolchain/kernel-census src/vs/kernel/wasm/program_runtime.vs k1 $W/kernel-encode.wasm $d > $W/census.log 2>&1 || die "census ($W/census.log)"
say "$(grep -E '^KERNEL-CENSUS' $W/census.log | cut -c1-200) · $(( $(date +%s) - t0 )) s"
grep -qE 'refused 0 · failed 0' $W/census.log || die "a refused or failed defn"
python3 -I toolchain/kernel-encode-parity $W/refs/pr-ref.wasm $d/encode.out > $W/parity.log 2>&1 || die "parity ($W/parity.log)"
say "$(tail -1 $W/parity.log)"
python3 -I toolchain/kernel-records src/vs/kernel/wasm/program_runtime.vs vs.kernel.wasm.program-runtime $d $d/encode.out $MINTER $W/out > $W/records.log 2>&1 || die "kernel-records"
[ -d $W/out/vs.kernel.wasm.program-runtime ] || die "no program-runtime records written"
rm -rf records/vs.kernel.wasm.program-runtime && cp -r $W/out/vs.kernel.wasm.program-runtime records/
python3 toolchain/records.py check records > $OUT/check.log 2>&1
say "records check: $(tail -1 $OUT/check.log | cut -c1-120) · content-stale $(grep RECORDS-STALE $OUT/check.log | grep -vc 'diverged\|unverified')"
# 3 commit
git add records src/vs/kernel/wasm/kernel.wasm >/dev/null 2>&1
printf 'TATWD lane D3 unit 2 (records + kernel): kernel.wasm rebuilt K1 with hamt.vs THE MAP'"'"'S STEP; core.vs, analyzer.vs, macros.vs harvested; the program_runtime port re-encoded — the probe pair'"'"'s source\n\nCo-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>\nClaude-Session: https://claude.ai/code/session_01SZEb4CXgvZmRE88zjQLu3G\n' > $OUT/msg.txt
git commit -q -F $OUT/msg.txt > $OUT/commit.log 2>&1 || { tail -5 $OUT/commit.log >> $L; die "commit"; }
SRC=$(git rev-parse HEAD); say "committed $(git rev-parse --short HEAD)"
# 4 the probe pair
PW=$OUT/pp; rm -rf $PW; mkdir -p $PW
cd $P/vs || die "root"
t0=$(date +%s); python3 toolchain/records.py linkstream records $PW/stream > $PW/linkstream.log 2>&1 || die "linkstream"
say "linkstream $(( $(date +%s) - t0 )) s"
t0=$(date +%s); bash toolchain/byform-link $PW/link $PW/stream > $PW/link.out 2>&1 || die "byform-link ($PW/link.out)"
say "byform-link $(( $(date +%s) - t0 )) s · $(grep -E 'VALID|ARM-CHECK|UNRESOLVED-CALLEES' $PW/link.out | tr '\n' ' ' | cut -c1-260)"
t0=$(date +%s); bash toolchain/byform-land $PW/link $SRC > $PW/land.out 2>&1 || die "byform-land ($PW/land.out)"
say "byform-land $(( $(date +%s) - t0 )) s · $(grep -E 'SPEED-GATE' $PW/land.out | cut -c1-200)"
cd $V
# 5 tests and bars on the probe pair
NINE="valuescript.wasm valuescript.names valuescript.symtab valuescript.manifest.json valuescript-core.wasm valuescript-core.names valuescript-core.symtab valuescript-core.manifest.json valuescript-core.modules"
restore(){ git -C $V checkout -- $(for f in $NINE; do echo src/vs/kernel/wasm/$f; done); say "restored the committed nine files"; }
trap restore EXIT
for f in $NINE; do cp $PW/link/land/$f src/vs/kernel/wasm/$f || die "install $f"; done
say "pair $(sha256sum < src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) installed for the runs"
PAT='^.*/(tatwd_d3_bars|tatwd_u3_view|tatwd_u2_kernel_rows|fold_fusion|native_reduce|pkt_a4_lazy|pkt_c5_misc|pkt_a5_meta|comp_transducers|step_protocol|canonical_form|hof_values|reduce_range_long|tl_04a_transducible_classification|fin_u1_core_names|up1_callpath_apply_multi_arity|direct_core_variadic|core_fn_arity|pkt_b3_arity|lazy_seq|lazy_map_filter|macros_by_name|fin_u12_map_entries|collate_a5a2smap)_test\.vs$'
VS_TEST_TIMEOUT=240 timeout 3600 bash scripts/vs-wasm-leg --cli test --jobs 3 "$PAT" > $OUT/tests.log 2>&1
say "tests $(grep VS-TEST: $OUT/tests.log)"; grep -vE '^PASS' $OUT/tests.log | grep -v VS-TEST | head -20 >> $L
WT=(wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864)
for prog in $B/d3_after.vs $B/mapattr.vs $B/unit2/afnrep2.vs; do
  n=$(basename $prog .vs)
  bash scripts/vs-wasm-leg --cli compile $prog -o $OUT/$n.wasm > $OUT/$n.compile.log 2>&1 || say "COMPILE-FAIL $n"
  timeout 1800 "${WT[@]}" $OUT/$n.wasm > $OUT/$n.log 2>&1; say "$n rc=$?"
done
say "END"

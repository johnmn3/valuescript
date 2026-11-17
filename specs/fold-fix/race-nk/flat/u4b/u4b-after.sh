#!/bin/bash
# u4b-after.sh [<vs root>] — the tests race-nk flat lane U4b's change names, run AFTER the landing that carries it (the
# pair installed at <vs root>, default /home/user/valuescript; its bin/vs runs everything). One log: flat/u4b/after/after.log.
# Sequential: one heavy process at a time (four cores shared).
#  (1) THE SITE: traced compiles (the in-process compile prints the hook's lines; 6 s for the record specimen):
#      vanilla_record.vs must show "U4b: the fold's value is the record vanilla-1brc/Stats", "VSF: stats is a flat def",
#      "site: stats takes the streamed row fold" and "VSF: stats read by cursor sites, no force" twice (the format's mapv
#      and MAIN rows' reduce) — on R8 it showed "ROW-OFF … F1 finds no reducible site" (F1-OFF ? purity fold-chunk);
#      vanilla_stream.vs must show its R8 lines (no U4b line: the slot vector).
#  (2) THE ANSWER AND THE TIME: vanilla_record.vs and vanilla_stream.vs on NK1 v500k / m5 at 1w and 4w, each hash =
#      cfast's (v500k 9259dd6c5f124c92, m5 4ca733e3dfa80073), repeat runs (the fold store on) and cold ones
#      (VS_MESH_FOLD=0), interleaved, best of 3: the record's wall within 10 % of vanilla's (the done bar).
#  (3) THE TWINS: sem/flatsem-rec.vs (stats read raw) and sem/flatsem-rec-forced.vs (read whole first) on r7/sem's three
#      inputs: byte-equal to each other AND to R8's own output of the same programs (sem/r8-*.out: R8 ran the as-written
#      fold, a HAMT of records — the "HAMT program" the flat rows must read as: =, hash, class, print).
#  (4) THE VECTOR PATH UNCHANGED: r7/sem/flatsem{,-forced}.vs byte-equal to their R6 baselines (the helpers' prelude and
#      __row-map's __row-mk are on the vector path too).
#  (5) the language's tests the change names (vs test): the fold tests (F1's gate now reads a record's factory pure:
#      fold_fusion, tl_04b_fusion_equals_unfused, fold_site, fold_par, fold_engine_reduced) and every file under test/vs
#      that defines a record (20 at f9845254b), each file's VS-TEST line.
B=${1:-/home/user/valuescript}
H=$(cd "$(dirname "$0")" && pwd)
R7=$H/../../r7/sem
V=/home/user/w/bench/v500k.txt; M=/home/user/w/bench/m5.txt
O=$H/after; mkdir -p "$O"; L=$O/after.log; : > "$L"
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" >> "$L"; }
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH
say "pair: builder $(sha256sum $B/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) core $(sha256sum $B/src/vs/kernel/wasm/valuescript-core.wasm | cut -c1-16)"
cp "$H/vanilla_record.vs" "$O/" && cp "$H/../../../probes/vanilla_stream.vs" "$O/"
cd "$O"
for p in vanilla_record vanilla_stream; do
  VS_ROW_TRACE=1 VS_LINK_CORE=0 VS_COMPILE_CACHE=0 timeout 900 $B/bin/vs compile $p.vs -o "$O/$p-trace.wasm" > "$O/$p-trace.out" 2>&1
  say "TRACE $p rc $?: $(grep -a 'VS_ROW_TRACE' $O/$p-trace.out | sed 's/VS_ROW_TRACE //' | cut -c1-140 | tr '\n' '|')"
done
for p in vanilla_record vanilla_stream; do timeout 900 $B/bin/vs mesh $p.vs --workers 1 -- $V 250000 > /dev/null 2>&1; done   # compile once
for i in 1 2 3; do for d in v500k m5; do for w in 1 4; do for fold in 1 0; do for p in vanilla_record vanilla_stream; do
  in=/home/user/w/bench/$d.txt
  a=$EPOCHREALTIME; VS_MESH_FOLD=$fold timeout 900 $B/bin/vs mesh $p.vs --workers $w -- $in 250000 phases > "$O/run.out" 2>&1; rc=$?
  ms=$(echo "($EPOCHREALTIME - $a) * 1000" | bc | cut -d. -f1)
  say "RUN $p $d ${w}w fold=$fold rep $i rc $rc wall $ms ms hash $(grep -E '^\{|^stations=' $O/run.out | sha256sum | cut -c1-16) $(grep -a '^MAIN' $O/run.out | cut -c1-110) load1 $(cut -d' ' -f1 /proc/loadavg)"
done; done; done; done; done
for n in 5 50 3000; do
  for p in flatsem-rec flatsem-rec-forced; do
    timeout 900 $B/bin/vs mesh "$H/sem/$p.vs" --workers 1 -- "$R7/sem$n.txt" 250000 > "$O/$p-$n.out" 2>&1
    if cmp -s "$O/$p-$n.out" "$H/sem/r8-$p-$n.out"; then say "TWIN $p sem$n = R8's HAMT program ($(wc -l < $O/$p-$n.out) lines)"
    else say "TWIN $p sem$n DIFFERS from R8's: $(diff $H/sem/r8-$p-$n.out $O/$p-$n.out | head -6 | tr '\n' '|' | cut -c1-600)"; fi
  done
  cmp -s "$O/flatsem-rec-$n.out" "$O/flatsem-rec-forced-$n.out" && say "TWINS sem$n equal" || say "TWINS sem$n DIFFER"
done
for n in 5 50 3000; do for p in flatsem flatsem-forced; do
  timeout 900 $B/bin/vs mesh "$R7/$p.vs" --workers 1 -- "$R7/sem$n.txt" 250000 > "$O/$p-$n.out" 2>&1
  cmp -s "$O/$p-$n.out" "$R7/r6-$p-$n.out" && say "VECTOR $p sem$n = R6's" || say "VECTOR $p sem$n DIFFERS: $(diff $R7/r6-$p-$n.out $O/$p-$n.out | head -4 | tr '\n' '|' | cut -c1-400)"
done; done
cd "$B"
for f in test/vs/fold_fusion_test.vs test/vs/tl_04b_fusion_equals_unfused_test.vs test/vs/fold_site_test.vs \
         test/vs/fold_par_test.vs test/vs/fold_engine_reduced_test.vs $(grep -l 'defrecord' test/vs/*.vs 2>/dev/null); do
  timeout 600 bin/vs test "$f" > "$O/test-$(basename $f .vs).out" 2>&1
  say "TEST $(basename $f): $(grep -a 'VS-TEST' $O/test-$(basename $f .vs).out | tail -1 | cut -c1-200)"
done
say "U4B-AFTER DONE"

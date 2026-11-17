#!/bin/bash
# r1-bars.sh — install the landed R1 pair into its own tree copy, compile vanilla_stream.vs (byte-identical specimen) and
# bench_stream.vs with R1 and with pair 13, then the bar table: best of N, every row interleaved, NK1 inputs.
set -uo pipefail
N=${N:-7}; W=/home/user/w; P=$W/wt/r1/pair; R=$W/r1tree; LOG=$W/runs/r1-bars.log
exec >>$LOG 2>&1
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
die(){ say "DIE $*"; exit 1; }
[ -s $P/valuescript.wasm ] || die "no landed R1 pair at $P"
if [ ! -d $R/.git ]; then git clone -q /home/user/w/wt/tree $R || die clone; fi
for f in $P/*; do cp -a $f $R/src/vs/kernel/wasm/; done
say "r1tree pair $(sha256sum $R/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) core $(sha256sum $R/src/vs/kernel/wasm/valuescript-core.wasm | cut -c1-16)"
SPEC=/home/user/valuescript/specs/fold-fix/probes/vanilla_stream.vs
[ "$(sha256sum $SPEC | cut -c1-16)" = a1ff1a59b289d1e0 ] || die "specimen changed"
$W/tools/build.sh $R vanr1 $SPEC || die "build vanr1"
grep -q "BUILD-DONE" $W/runs/build-vanr1.log || die "vanr1 build failed"
$W/tools/build.sh $R bsr1 /home/user/valuescript/bench/1brc/bench_stream.vs || die "build bsr1"
grep -q "BUILD-DONE" $W/runs/build-bsr1.log || die "bsr1 build failed"
say "vanr1 ROW names: $(grep -c '__row-' $W/bin/vanr1.names); rt-row-map refs: $(grep -c 'rt-row-map' $W/bin/vanr1.names)"
V=$W/bench/v500k.txt; M=$W/bench/m5.txt; B13=/home/user/valuescript
# THE HOST: vs-meshc (term/hosts/c, the C mesh host — no interpreter in the hot path; John 2:44 PM). Each module's
# precompiled entry is written before any timed run (VS_MESH_PRECOMPILE_ONLY), so no timed run compiles.
for m in vanr1 bsr1 van13 bs13; do VS_MESH_PRECOMPILE_ONLY=1 $B13/term/hosts/c/vs-meshc $W/bin/$m.threads.wasm --workers 1 || die "precompile $m"; done
python3 $W/tools/bars.py $N \
 "vanR1-v500k-1w|1|$V|c:$R:vanr1|250000 phases" "vanR1-v500k-4w|4|$V|c:$R:vanr1|250000 phases" \
 "vanR1-m5-1w|1|$M|c:$R:vanr1|250000 phases" "vanR1-m5-4w|4|$M|c:$R:vanr1|250000 phases" \
 "van13-v500k-1w|1|$V|c:$B13:van13|250000 phases" "van13-v500k-4w|4|$V|c:$B13:van13|250000 phases" \
 "van13-m5-1w|1|$M|c:$B13:van13|250000 phases" "van13-m5-4w|4|$M|c:$B13:van13|250000 phases" \
 "bsR1-v500k-1w|1|$V|c:$R:bsr1|1 8388608 phases" "bsR1-v500k-4w|4|$V|c:$R:bsr1|4 8388608 phases" \
 "bsR1-m5-1w|1|$M|c:$R:bsr1|1 8388608 phases" "bsR1-m5-4w|4|$M|c:$R:bsr1|4 8388608 phases" \
 "cfast-v500k-1w|1|$V|cfast" "cfast-v500k-4w|4|$V|cfast" "cfast-m5-1w|1|$M|cfast" "cfast-m5-4w|4|$M|cfast" > $W/runs/r1-bars.txt
cat $W/runs/r1-bars.txt
say "R1-BARS-DONE"

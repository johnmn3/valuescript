#!/usr/bin/env bash
# gates-speed.sh — CHANGE-LIST §8 on the LANDED pair: <phase> = build | g3 | d57 | g4 | g5
#   build  compile the new set with the landed pair (vanilla F5-on and VS_F5=0, bench_stream, bench_mmap; thread-transform)
#   g3     correctness: 500k plain ×3, vs-mesh 1w ×3 and 4w ×3 (hash f43829e4791bc3f2); 5M mesh 1w ×1 and 4w ×2
#          (7db216cc818c52a3); rewrite-off equality (VS_F5=0 output = F5-on output)
#   d57    D57's closure: 5M mesh 4w ×10 with the tally's counters — every run correct and unheld=0 (ovf recorded: D59)
#   g4     timings: old (G0, pair 756da5f9) vs new, 3 interleaved pairs at 500k plain wasmtime, each run on a quiet box;
#          new split/fold/format below old in every pair; new F5-on fold below new VS_F5=0 fold
#   g5     hand-tuned benches old vs new interleaved: bench_stream (vs-mesh 1w, 500k, block 8388608) ×3,
#          bench_mmap (VS_MESH_MMAP=1, 5M, 1w and 4w) ×3
set -u
PH=${1:?phase: build|g3|d57|g4|g5}
S=/tmp/claude-0/-home-user/0194aa4f-6eb4-5759-8933-3c73db4afd78/scratchpad; L=$S/landing; G=$L/speed/gates; G0=$L/speed/g0
V=/home/user/wt/integ/vs; D=$L/bench/data; MESH=$V/term/hosts/wasmtime/vs-mesh; W500=f43829e4791bc3f2; W5M=7db216cc818c52a3
export TMPDIR=$L/tmp; mkdir -p $TMPDIR $G
WT=(timeout 900 wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864)
ts(){ TZ=America/New_York date '+%H:%M:%S ET'; }
say(){ echo "GATE $* ($(ts))"; }
el(){ awk -v a=$1 -v b=$2 'BEGIN{printf "%.3f", b-a}'; }
hash(){ grep -E '^[{]|^stations=' $1 | sha256sum | cut -c1-16; }
others(){ pgrep -af '[v]s-mesh|[w]asmtime run|[b]yform|[m]int-records' | grep -v "$$" | cut -c1-60 | tr '\n' ';'; }
idle(){ local w=0; while [ -n "$(others)" ] && [ $w -lt 600 ]; do sleep 5; w=$((w+5)); done; echo -n "waited=${w}s load=$(cut -d' ' -f1 /proc/loadavg) "; }
mesh(){ ( cd $G && env -i PATH=$PATH HOME=$HOME TMPDIR=$TMPDIR ${3:-} timeout 900 python3 $MESH "$1" --workers $2 -- "${@:4}" ); }
say "$PH START pair $(sha256sum < $V/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) HEAD $(git -C $V rev-parse --short=13 HEAD)"
case $PH in
build)
  cp $V/bench/1brc/vanilla_1brc.vs $G/vanilla.vs; cp $V/bench/1brc/bench_stream.vs $G/stream.vs; cp $V/bench/1brc/bench_mmap.vs $G/mmap.vs
  for p in vanilla stream mmap; do
    ( cd $G && VS_COMPILE_CACHE=0 timeout 900 $V/bin/vs compile $p.vs -o $p.wasm ) > $G/$p.compile.log 2>&1; rc=$?
    python3 $V/wasm-threads/transform.py $G/$p.wasm $G/$p.names $G/$p.threads.wasm > $G/$p.transform.log 2>&1; rt=$?
    say "$p compile rc=$rc transform rc=$rt $(sha256sum < $G/$p.wasm | cut -c1-16)"; done
  ( cd $G && VS_F5=0 VS_COMPILE_CACHE=0 timeout 900 $V/bin/vs compile vanilla.vs -o vanilla-nof5.wasm ) > $G/vanilla-nof5.compile.log 2>&1
  say "vanilla-nof5 compile rc=$? · add-row__agg names in the F5 build: $(awk '{print $NF}' $G/vanilla.names | grep -cx 'vanilla-1brc/add-row__agg')"
  ;;
g3)
  for i in 1 2 3; do "${WT[@]}" --dir $D::/ $G/vanilla.wasm /v500k.txt 250000 phases > $G/p500-$i.out 2> $G/p500-$i.err
    h=$(hash $G/p500-$i.out); say "500k plain #$i $( [ $h = $W500 ] && echo CORRECT || echo WRONG:$h) $(grep MAIN $G/p500-$i.out | cut -c1-100)"; done
  for w in 1 4; do for i in 1 2 3; do mesh vanilla.threads.wasm $w "" $D/v500k.txt 250000 phases > $G/m500-$w-$i.out 2> $G/m500-$w-$i.err
    h=$(hash $G/m500-$w-$i.out); say "500k mesh ${w}w #$i $( [ $h = $W500 ] && echo CORRECT || echo WRONG:$h) $(grep -m1 MAIN $G/m500-$w-$i.out | cut -c1-100)"; done; done
  mesh vanilla.threads.wasm 1 "" $D/m5.txt 250000 phases > $G/m5-1.out 2> $G/m5-1.err
  h=$(hash $G/m5-1.out); say "5M mesh 1w $( [ $h = $W5M ] && echo CORRECT || echo WRONG:$h) $(grep -m1 MAIN $G/m5-1.out | cut -c1-110)"
  for i in 1 2; do mesh vanilla.threads.wasm 4 "" $D/m5.txt 250000 phases > $G/m5-4-$i.out 2> $G/m5-4-$i.err
    h=$(hash $G/m5-4-$i.out); say "5M mesh 4w #$i $( [ $h = $W5M ] && echo CORRECT || echo WRONG:$h) $(grep -m1 MAIN $G/m5-4-$i.out | cut -c1-110)"; done
  "${WT[@]}" --dir $D::/ $G/vanilla-nof5.wasm /v500k.txt 250000 phases > $G/nof5.out 2>/dev/null
  say "rewrite-off equality: VS_F5=0 $(hash $G/nof5.out) vs F5-on $(hash $G/p500-1.out) → $( [ "$(hash $G/nof5.out)" = "$(hash $G/p500-1.out)" ] && echo EQUAL || echo DIFFERENT)"
  ;;
d57)
  ok=0
  for i in $(seq 1 10); do mesh vanilla.threads.wasm 4 "VS_MESH_TALLY_STATS=1 VS_MESH_STATS=1" $D/m5.txt 250000 phases > $G/d57-$i.out 2> $G/d57-$i.err
    h=$(hash $G/d57-$i.out); uh=$(grep -o 'unheld=[0-9]*' $G/d57-$i.err); ov=$(grep -o 'ovf=[0-9]*' $G/d57-$i.err)
    say "d57 5M 4w #$i $( [ $h = $W5M ] && echo CORRECT || echo WRONG:$h) $uh $ov $(grep -o 'wall_ms=[0-9]*' $G/d57-$i.err)"
    [ $h = $W5M ] && [ "$uh" = "unheld=0" ] && ok=$((ok+1)); done
  say "D57 closure: $ok of 10 correct with unheld=0 (the D54 pair: 7 of 10)"
  ;;
g4)
  for i in 1 2 3; do
    idle; a=$EPOCHREALTIME; "${WT[@]}" --dir $D::/ $G0/vanilla.wasm /v500k.txt 250000 phases > $G/g4-old-$i.out 2>/dev/null
    say "G4 pair $i OLD wall=$(el $a $EPOCHREALTIME)s $(hash $G/g4-old-$i.out) $(grep MAIN $G/g4-old-$i.out | cut -c1-100)"
    idle; a=$EPOCHREALTIME; "${WT[@]}" --dir $D::/ $G/vanilla.wasm /v500k.txt 250000 phases > $G/g4-new-$i.out 2>/dev/null
    say "G4 pair $i NEW wall=$(el $a $EPOCHREALTIME)s $(hash $G/g4-new-$i.out) $(grep MAIN $G/g4-new-$i.out | cut -c1-100)"; done
  idle; a=$EPOCHREALTIME; "${WT[@]}" --dir $D::/ $G/vanilla-nof5.wasm /v500k.txt 250000 phases > $G/g4-nof5.out 2>/dev/null
  say "G4 new VS_F5=0 wall=$(el $a $EPOCHREALTIME)s $(grep MAIN $G/g4-nof5.out | cut -c1-100)"
  ;;
g5)
  for i in 1 2 3; do
    idle; mesh $G0/stream.threads.wasm 1 "" $D/v500k.txt 1 8388608 phases > $G/g5-so-$i.out 2>/dev/null
    say "G5 stream OLD #$i $(hash $G/g5-so-$i.out) $(grep -m1 WORKER $G/g5-so-$i.out | cut -c1-80) | $(grep -m1 MAIN $G/g5-so-$i.out | cut -c1-60)"
    idle; mesh stream.threads.wasm 1 "" $D/v500k.txt 1 8388608 phases > $G/g5-sn-$i.out 2>/dev/null
    say "G5 stream NEW #$i $(hash $G/g5-sn-$i.out) $(grep -m1 WORKER $G/g5-sn-$i.out | cut -c1-80) | $(grep -m1 MAIN $G/g5-sn-$i.out | cut -c1-60)"; done
  for w in 1 4; do for i in 1 2 3; do
    idle; a=$EPOCHREALTIME; mesh $G0/mmap.threads.wasm $w "VS_MESH_MMAP=1" $D/m5.txt $w 8388608 phases > $G/g5-mo-$w-$i.out 2>/dev/null
    say "G5 mmap ${w}w OLD #$i wall=$(el $a $EPOCHREALTIME)s $(hash $G/g5-mo-$w-$i.out) $(grep -m1 MAIN $G/g5-mo-$w-$i.out | cut -c1-70)"
    idle; a=$EPOCHREALTIME; mesh mmap.threads.wasm $w "VS_MESH_MMAP=1" $D/m5.txt $w 8388608 phases > $G/g5-mn-$w-$i.out 2>/dev/null
    say "G5 mmap ${w}w NEW #$i wall=$(el $a $EPOCHREALTIME)s $(hash $G/g5-mn-$w-$i.out) $(grep -m1 MAIN $G/g5-mn-$w-$i.out | cut -c1-70)"; done; done
  ;;
*) echo "unknown phase $PH"; exit 2;;
esac
say "$PH DONE"

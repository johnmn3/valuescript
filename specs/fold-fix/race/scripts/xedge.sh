#!/usr/bin/env bash
# xedge.sh <tag-a> <tree-a> <tag-b> <tree-b> — the same edge files through two programs (bench/bin/<tag>.threads.wasm),
# chunk sizes 1, 2 and 250000, one worker and four: the answer hash and exit code of each, and whether they agree
D=/home/user/build/bench; R=$D/runs; L=$R/xedge.log; : > $L
run(){ ( cd $D/bin && timeout 30 python3 $2/term/hosts/wasmtime/vs-mesh $1.threads.wasm --workers $4 -- $3 $5 > $R/xe.out 2> $R/xe.err ); rc=$?; echo "$rc:$(grep -aE '^\{|^stations=' $R/xe.out | sha256sum | cut -c1-12):$(grep -ac . $R/xe.out)"; }
for f in $D/xedge/*.txt; do for c in 1 2 250000; do for w in 1 4; do
  a=$(run $1 $2 $f $w $c); b=$(run $3 $4 $f $w $c)
  [ "$a" = "$b" ] && v=SAME || v=DIFFER
  echo "$v $(basename $f .txt) chunk=$c w=$w  $1=$a  $3=$b" >> $L
done; done; done
echo "XEDGE same=$(grep -c '^SAME' $L) differ=$(grep -c '^DIFFER' $L)" >> $L

#!/usr/bin/env bash
# T7 A/B on main c2b4803b580 (+T7): base = main's packed vs-aot, thin = vs-aot built from T7's vs-aot.c.
set -u
T=/workspace/t7ab; W=/workspace/t7ab-work; O=$T/src/engine/aot/out
cd $T
for round in 1 2; do
 for arm in base thin; do
  c=$W/c-$arm-$round; rm -rf $c; mkdir -p $c/vs; cp -al $W/ccw $c/vs/cc-wasm
  if [ $arm = base ]; then cp -a $O/vs-aot.main $O/vs-aot; else cp -a $O/vs-aot.t7 $O/vs-aot; fi
  echo "== $arm-$round $(date '+%F %T %Z') vs-aot $(sha256sum $O/vs-aot | cut -c1-12) $(uptime)"
  s=$(date +%s%N)
  VS_RUN_ENGINE=native VS_MAX_THREADS=1 VS_MESH_RUN_CACHE_SKIP=1 XDG_CACHE_HOME=$c bin/vs run test/perf/scoreboard/prim_rows.clj 1000 > $W/first-$arm-$round.log 2>&1
  rc=$?; e=$(date +%s%N); echo "   first build wall $(( (e-s)/1000000 )) ms rc=$rc"
  grep -h "thin link" $W/first-$arm-$round.log | tail -2
  s=$(date +%s%N)
  VS_RUN_ENGINE=native VS_MAX_THREADS=1 VS_MESH_RUN_CACHE_SKIP=1 XDG_CACHE_HOME=$c bin/vs run test/perf/scoreboard/prim_rows.clj 1000 > /dev/null 2>&1
  e=$(date +%s%N); echo "   warm rerun wall $(( (e-s)/1000000 )) ms"
  XDG_CACHE_HOME=$W/hc $O/vs-aot.main --host --inherit-env --dir /::/ $W/scoreboard.wasm --root $T --engine native --runs 3 --cache $c --out $W/rows-$arm-$round.tsv > $W/sb-$arm-$round.log 2>&1
  echo "   scoreboard rc=$? $(grep -h 'GEOMEAN' $W/sb-$arm-$round.log | tr '\n' ' ')"
  echo "   cache $(du -sh $c/vs 2>/dev/null | cut -f1) objs $(find $c -name '*.o' | wc -l) thin $(find $c -path '*thin*' -name '*.o' | wc -l)"
  rm -rf $c
 done
done
cp -a $O/vs-aot.t7 $O/vs-aot
echo "== done $(date '+%F %T %Z')"

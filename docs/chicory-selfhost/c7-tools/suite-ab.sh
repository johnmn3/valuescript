#!/bin/bash
# suite-ab.sh <chunk 1-4> <workdir> — C7 gate 1, one chunk, both fronts back to back on one box (STATUS "C7's gates",
# handoff 1-2). Self-contained: clones valuescript at $VS_REF (default claude/zealous-lamport-t99phl), sparse like the
# first native chunk (no records/, bench/, specs/: neither front links a macro image, both refuse it the same way),
# builds aot/out, then runs `bin/vs test -v --jobs 3` (wasmtime) and `aot/out/vs test -v --jobs 3` (native) over the
# chunk's patterns, each `--list`-checked, each under `timeout 2h`, each with its own private XDG_CACHE_HOME / TMPDIR
# (native: VS_AOT_CACHE too), VSROOT unset, VS_CLI_SESSION_IMAGE unset. Budget: half of the root's free space and
# inodes at the start; a watchdog stops the run at that line (every process carrying C7_RUN, process group or not).
# Needs: git, cc, java (21), python3, wasmtime 45.0.1 on PATH. Writes <workdir>/out/{wasmtime,native}.{list,log},
# run.log (stamps with load, df), verdict-diff.txt.
set -u
n=$1; W=$2; REF=${VS_REF:-claude/zealous-lamport-t99phl}
case $n in
 1) P=('/test/(cljs|core-census|veil|src-editing|reader-analyzer|perf|memstat)/' '/test/vs/[^/]+/' '/test/vs/[a-c][^/]*$');;
 2) P=('/test/vs/[d-l][^/]*$');; 3) P=('/test/vs/[m-q][^/]*$');; 4) P=('/test/vs/[r-z][^/]*$');;
 *) echo "chunk 1-4" >&2; exit 2;;
esac
mkdir -p $W/out; O=$W/out; R=$W/vs
stamp(){ echo "[$(TZ=America/New_York date '+%F %T %Z')] $* | load $(cut -d' ' -f1-3 /proc/loadavg) | $(df -h --output=avail / | tail -1) free, $(df --output=iavail / | tail -1) inodes" | tee -a $O/run.log; }
df -h / | tee -a $O/run.log; df -i / | tee -a $O/run.log
minkb=$(( $(df --output=avail / | tail -1) / 2 )); mini=$(( $(df --output=iavail / | tail -1) / 2 ))
wasmtime --version | tee -a $O/run.log | grep -q ' 45\.0\.1' || { stamp "STOP: wasmtime 45.0.1 not on PATH"; exit 3; }
if [ ! -d $R/.git ]; then
  git clone -q --filter=blob:none --no-checkout --single-branch --branch $REF https://github.com/johnmn3/valuescript.git $R || exit 4
  git -C $R sparse-checkout set --no-cone '/*' '!/records/' '!/bench/' '!/specs/' && git -C $R checkout -q $REF || exit 4
fi
stamp "tree $(git -C $R rev-parse --short=10 HEAD)"
( cd $R/spike/chicory-selfhost && mkdir -p aot/out && cc -o aot/out/build aot/build.c && aot/out/build ) > $O/build.log 2>&1 \
  || { stamp "STOP: aot build failed"; tail -20 $O/build.log; exit 5; }
stamp "aot build ok"
watch(){ tag=$1; sleep 5
  while grep -lsz "^C7_RUN=$tag\$" /proc/[0-9]*/environ >/dev/null 2>&1; do
    if [ $(df --output=avail / | tail -1) -lt $minkb ] || [ $(df --output=iavail / | tail -1) -lt $mini ]; then
      p=$(grep -lsz "^C7_RUN=$tag\$" /proc/[0-9]*/environ | cut -d/ -f3 | tr '\n' ' ')
      stamp "BUDGET STOP $tag: TERM $p"; kill -TERM $p 2>/dev/null; sleep 20
      p=$(grep -lsz "^C7_RUN=$tag\$" /proc/[0-9]*/environ | cut -d/ -f3 | tr '\n' ' '); [ -n "$p" ] && kill -KILL $p 2>/dev/null
      return; fi
    sleep 30; done; }
leg(){ front=$1; VS=$2; C=$W/cache-$front; mkdir -p $C/aot $C/xdg $C/tmp
  ( export C7_RUN=c7-$front-$n XDG_CACHE_HOME=$C/xdg TMPDIR=$C/tmp; unset VSROOT VS_CLI_SESSION_IMAGE
    [ $front = native ] && export VS_AOT_CACHE=$C/aot
    cd $R
    if [ $front = native ]; then stamp "native front warm-up start"; s=$SECONDS
      timeout 75m $VS --help > $O/native.front-warmup.log 2>&1; stamp "native front warm-up rc=$? $((SECONDS-s)) s"; fi
    timeout 30m $VS test --list "${P[@]}" > $O/$front.list 2>&1; stamp "$front list rc=$? files=$(grep -c . $O/$front.list)"
    stamp "$front start"; s=$SECONDS
    timeout 2h $VS test -v --jobs 3 "${P[@]}" > $O/$front.log 2>&1; stamp "$front end rc=$? $((SECONDS-s)) s"
    grep 'VS-TEST:' $O/$front.log | tail -1 | tee -a $O/run.log ) &
  lp=$!; ( export C7_RUN=x; watch c7-$front-$n ) & wp=$!; wait $lp; kill $wp 2>/dev/null; wait $wp 2>/dev/null; }
leg wasmtime $R/bin/vs
leg native $R/spike/chicory-selfhost/aot/out/vs
cmp -s <(sort $O/wasmtime.list) <(sort $O/native.list) && stamp "lists equal" || stamp "LISTS DIFFER"
python3 $R/docs/chicory-selfhost/c7-tools/verdict-diff.py --a $O/wasmtime.log --b $O/native.log --only-diff \
  --walls124 $O/walls124.txt > $O/verdict-diff.txt; tail -1 $O/verdict-diff.txt | tee -a $O/run.log
du -sh $W/cache-* | tee -a $O/run.log

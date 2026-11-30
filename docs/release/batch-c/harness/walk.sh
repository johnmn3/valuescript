# scratch runner for the Batch C merged-tree walkthroughs (not committed; receipts are)
R=/var/tmp/batch-c/repo; RC=/var/tmp/batch-c/receipts; B=/var/tmp/batch-c
step(){ # step <receipt> <cmd...>  (runs in cwd, env as set)
  local f=$1; shift; local t0=$(date +%s%3N) ts=$(date +%H:%M:%S) ld=$(cut -d' ' -f1 /proc/loadavg)
  "$@" > $B/.o 2> $B/.e; local rc=$?; local t1=$(date +%s%3N)
  echo "\$ $*   → rc=$rc ($((t1-t0)) ms, $ts ET, load $ld)" >> $f
  head -12 $B/.o | sed 's/^/  out| /' >> $f; head -8 $B/.e | sed 's/^/  err| /' >> $f; return $rc; }
shstep(){ local f=$1; shift; step $f sh -c "$*"; }

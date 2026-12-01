#!/bin/bash
# par-c.sh: 03-correctness parity on the built r3 launcher: each form with the caches off, on a miss (its run-e entry
# removed), and on a hit; stdout, stderr and exit code compared. Uses the gc1 cache (the front warm).
r=/workspace/jcb-r/vs; d=/workspace/jcb-r/g/gc1; export PATH=$r/spike/chicory-selfhost/aot/out:$PATH XDG_CACHE_HOME=$d/cache
cd $r; echo "commit $(git rev-parse HEAD) dirty lines $(git status --porcelain | wc -l)"
bad=0
one(){ local tag=$1; shift; local s=$(date +%s%N); out=$("$@" 2>$d/perr); rc=$?; err=$(tr '\n' '|' < $d/perr | sed 's/vs: -e: the entry of commit [^|]*|//'); ms=$(( ($(date +%s%N)-s)/1000000 )); }
run(){ local f="$1"; shift
  one nocache env VS_RUN_CACHE=0 vs -e "$f" "$@"; o0=$out r0=$rc e0=$err; echo "[nocache] $ms ms rc=$rc form=$f out=$(printf %q "$out") err=$err load $(cut -d' ' -f1 /proc/loadavg)"
  rm -rf $XDG_CACHE_HOME/vs/run-e
  one miss vs -e "$f" "$@"; echo "[miss] $ms ms rc=$rc form=$f out=$(printf %q "$out") err=$err"; [ "$out|$rc|$err" = "$o0|$r0|$e0" ] || { echo "  DIFF miss"; bad=$((bad+1)); }
  one hit vs -e "$f" "$@"; echo "[hit] $ms ms rc=$rc form=$f out=$(printf %q "$out") err=$err"; [ "$out|$rc|$err" = "$o0|$r0|$e0" ] || { echo "  DIFF hit"; bad=$((bad+1)); }
}
run '(println "a")'; run 'nil'; run '(def x 41)'; run '(do (println "hi") (+ 1 1))'; run '(str "x\n\n")'
run '(throw (ex-info "boom" {}))'; run '(prn *command-line-args*)' -- a b
echo "DONE differences $bad"

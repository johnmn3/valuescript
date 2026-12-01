#!/bin/bash
# dirty-c.sh: on a local throwaway branch (nn2, not pushed): commit vsdemo.answer 42, warm it, then edit it to 43 uncommitted.
r=/workspace/jcb-r/vs; d=/workspace/jcb-r/g/gc1; export PATH=$r/spike/chicory-selfhost/aot/out:$PATH XDG_CACHE_HOME=$d/cache
cd $r; git checkout -q -B nn2 bazel-grok/jolt-clj-body-vsc-commit-r3
t(){ local s=$(date +%s%N); out=$("$@" 2>$d/err); rc=$?; local e=$(( ($(date +%s%N)-s)/1000000 )); echo "  $* -> '$out' rc=$rc ${e} ms load $(cut -d' ' -f1 /proc/loadavg)"; sed 's/^/    stderr: /' $d/err | tail -3; }
F='(require (quote vsdemo.answer)) (vsdemo.answer/answer)'
mkdir -p src/vsdemo; printf '(ns vsdemo.answer)\n(defn answer [] 42)\n' > src/vsdemo/answer.vs; git add src/vsdemo; git commit -qm "nn2: answer 42"
echo "clean commit $(git rev-parse --short=11 HEAD) (vs.c ed597bf64c1 built)"
t vs -e "(+ 1 2 3)"; t vs -e "(+ 1 2 3)"; t vs -e "$F"; t vs -e "$F"; t vs -e "$F"
echo "uncommitted edit: answer 43"; sed -i 's/42/43/' src/vsdemo/answer.vs
t vs -e "$F"; t vs -e "$F"
e=$(grep -l vsdemo $XDG_CACHE_HOME/vs/run-e/*/paths | head -1); echo "  entry commit file: $(cat $(dirname $e)/commit 2>/dev/null || echo none)"
echo "reverted (git checkout): answer 42"; git checkout -q src/vsdemo/answer.vs
t vs -e "$F"; t vs -e "$F"; echo "  entry commit file: $(cat $(dirname $e)/commit 2>/dev/null || echo none)"

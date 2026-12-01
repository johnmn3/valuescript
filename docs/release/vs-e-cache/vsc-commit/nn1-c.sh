#!/bin/bash
# nn1-c.sh: N -> N+1 on the real native front, the built r3 launcher as `vs`, the gc1 cache (warm from the gate).
# Commits go on a local throwaway branch nn1 of the work clone; nothing is pushed.
r=/workspace/jcb-r/vs; d=/workspace/jcb-r/g/gc1; export PATH=$r/spike/chicory-selfhost/aot/out:$PATH XDG_CACHE_HOME=$d/cache
cd $r; git checkout -q -B nn1 bazel-grok/jolt-clj-body-vsc-commit-r3
t(){ local s=$(date +%s%N); out=$("$@" 2>$d/err); rc=$?; local e=$(( ($(date +%s%N)-s)/1000000 )); echo "  $* -> '$out' rc=$rc ${e} ms load $(cut -d' ' -f1 /proc/loadavg)"; sed 's/^/    stderr: /' $d/err | tail -4; }
stamp(){ echo "  front stamp: $(cat $(ls -d $XDG_CACHE_HOME/vs/aot/front/*/ | head -1)commit 2>/dev/null) ; front.wasm mtime $(stat -c %y $(ls -d $XDG_CACHE_HOME/vs/aot/front/*/ | head -1)front*.wasm 2>/dev/null | head -1)"; }
F='(require (quote vsdemo.answer)) (vsdemo.answer/answer)'
echo "N0: commit adds src/vsdemo/answer.vs (41)"; mkdir -p src/vsdemo
printf '(ns vsdemo.answer)\n(defn answer [] 41)\n' > src/vsdemo/answer.vs; git add src/vsdemo; git commit -qm "nn1 N0: vsdemo.answer 41"; echo "  HEAD $(git rev-parse --short=11 HEAD)"
t vs -e "$F"; t vs -e "$F"; t vs -e "(+ 1 2 3)"; stamp
echo "N1: README-only commit (entry sources unchanged: adopt)"
echo "nn1" >> README.md; git commit -qam "nn1 N1: README"; echo "  HEAD $(git rev-parse --short=11 HEAD)"
t vs -e "(+ 1 2 3)"; t vs -e "(+ 1 2 3)"; t vs -e "$F"; stamp
echo "N2: commit changes the library (41 -> 42): the entry not served, the front's -e builds the new one"
sed -i 's/41/42/' src/vsdemo/answer.vs; git commit -qam "nn1 N2: answer 42"; echo "  HEAD $(git rev-parse --short=11 HEAD)"
t vs -e "$F"; t vs -e "$F"; t vs -e "(+ 1 2 3)"; stamp
echo "N3: commit changes a front source (src/vs/main/fs.vs comment): the cached old front rebuilds the front"
sed -i '1s/$/ (nn1)/' src/vs/main/fs.vs; git commit -qam "nn1 N3: front source"; echo "  HEAD $(git rev-parse --short=11 HEAD)"
t vs -e "(+ 1 2 3)"; t vs -e "(+ 1 2 3)"; t vs -e "$F"; stamp
echo "dirty: uncommitted edit (answer 43): nothing certified"
sed -i 's/42/43/' src/vsdemo/answer.vs; t vs -e "$F"; t vs -e "$F"; stamp; git checkout -q src/vsdemo/answer.vs

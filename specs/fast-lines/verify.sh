#!/bin/bash
# verify.sh — rebuild the semantics probes + line-seq bench with the fastlines tree; check outputs
cd /workspace/jobs/vol/1brc/fastlines
cp repo/src/vs/interop.vs tree/vs/src/vs/; for f in FileInputStream InputStreamReader BufferedReader BufferedInputStream; do cp repo/src/java/io/$f.vs tree/vs/src/java/io/; done
for t in lsedge lsprobe ${EXTRA:-}; do ./build.sh $t || exit 1; done
cd bin; for m in ls rl; do env -i PATH="$PATH" HOME="$HOME" timeout 300 python3 ../tree/vs/term/hosts/wasmtime/vs-mesh $PWD/lsedge.threads.wasm --workers 1 -- $PWD/../data/edge.txt $m > ../runs/edge-$m.out 2> ../runs/edge-$m.err; cmp ../runs/edge-$m.out ../data/edge.expect && echo MATCH-edge-$m || echo MISMATCH-edge-$m; done; cd ..
for f in u8.txt bad8.txt; do NOGATE=1 CAP=120 ./run.sh lsprobe $PWD/data/$f >/dev/null; diff runs/lsprobe-$f.out runs/lsprobe-$f.before >/dev/null && echo SAME-$f || echo DIFF-$f; done
echo VERIFY-DONE

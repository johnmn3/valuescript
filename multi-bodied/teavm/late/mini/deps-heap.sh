#!/usr/bin/env bash
# Analysis-heap miniature (k-h #51/#53 body stall): TeaVM dependency analysis only (spike.depsOnly)
# on a built miniature, and the live heap its state holds going into the optimizer.
# Stock ReflectionDependencyListener: 1 consumer per reflectable method on Method.invoke's receiver,
# each with its own set of every receiver type -> ~2150 MB live, ~21 s. pin8 shared consumer:
# ~200 MB, ~5 s, identical reachable classes/methods (compare deps-classes.txt).
# usage: deps-heap.sh <mini-work-dir> [gate-mb, default 1024]   (~6 s)
set -eu
W=$(cd "$1" && pwd); GATE=${2:-1024}; M2=${M2:-$HOME/.m2/repository}
CLJ=$M2/org/clojure/clojure/1.12.0/clojure-1.12.0.jar; ASM=$M2/org/ow2/asm/asm/9.8/asm-9.8.jar; JZ=$M2/com/jcraft/jzlib/1.1.3/jzlib-1.1.3.jar
TV=$(ls $M2/org/teavm/*/0.14.1/*.jar | grep -v devserver | tr '\n' ':')
rm -rf "$W/out-deps"
java -Xmx${HEAP:-3g} -Dspike.depsOnly=true -Dspike.desyncAll=true -cp "$W/fix:$W/stubs:$W/plugin:$W/table:$W/res:$W/c:$CLJ:$TV:$ASM:$JZ" \
  spike.Build mini.Main "$W/out-deps" true 2 2>&1 | grep DEPS-ONLY | tee "$W/deps-heap.txt"
LIVE=$(sed -n 's/.*live-mb-after-analysis=\([0-9]*\).*/\1/p' "$W/deps-heap.txt")
[ -n "$LIVE" ] && [ "$LIVE" -le "$GATE" ] && echo "DEPS-HEAP-PASS live-mb=$LIVE gate=$GATE" || { echo "DEPS-HEAP-FAIL live-mb=${LIVE:-none} gate=$GATE"; exit 1; }

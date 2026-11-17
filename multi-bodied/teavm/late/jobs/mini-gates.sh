#!/usr/bin/env bash
# Lane U 3a — miniature + translator gates on stock TeaVM 0.14.1 (no fork build; light: ~2 min, <4 GB).
#   G2.3  per-class compile + install of run-time fn classes in-image (DEFINED ... us=, LATE-TOTALS)
#   MINI  in-image Compiler.eval through Late: (in-ns 'u.r) (def f (fn* [x] (inc x))) (f 41) => 42
#   COV   JVM-side translator coverage over clojure.core (+set/string/walk/edn/zip/data/template)
#         compiled WITHOUT direct linking (the shape in-image eval emits), and every translated
#         class validated as a Wasm module against the miniature base (host/validate.mjs)
#   G2.9  (G29ALL=1) every class file in clojure-1.12.0.jar compiled in as a resource; the image re-parses
#         each with clojure.asm and must match its build-time ClassDigest (G2.9-FULL PASS)
#   WORK=~/lane-u-mini PIN=<commit> [G29ALL=1] bash late/jobs/mini-gates.sh
set -u
WORK=${WORK:-$HOME/lane-u-mini}; PIN=${PIN:?PIN=<commit> required}
if [ ! -d $WORK/repo/.git ]; then mkdir -p $WORK && git clone --depth 1 --branch ${BRANCH:-vs-cohost} ${REPO_URL:-https://github.com/johnmn3/valuescript.git} $WORK/repo || { echo "PREFLIGHT-FAIL clone"; exit 3; }; fi
source $WORK/repo/multi-bodied/teavm/late/jobs/prep.sh
M2=$WORK/m2
for j in org/clojure/clojure/1.12.0/clojure-1.12.0.jar org/clojure/spec.alpha/0.5.238/spec.alpha-0.5.238.jar \
         org/clojure/core.specs.alpha/0.4.74/core.specs.alpha-0.4.74.jar org/ow2/asm/asm/9.8/asm-9.8.jar com/jcraft/jzlib/1.1.3/jzlib-1.1.3.jar \
         org/teavm/teavm-c-incremental/0.14.1/teavm-c-incremental-0.14.1.jar \
         org/teavm/teavm-classlib/0.14.1/teavm-classlib-0.14.1.jar \
         org/teavm/teavm-cli/0.14.1/teavm-cli-0.14.1.jar \
         org/teavm/teavm-core/0.14.1/teavm-core-0.14.1.jar \
         org/teavm/teavm-interop/0.14.1/teavm-interop-0.14.1.jar \
         org/teavm/teavm-jso-apis/0.14.1/teavm-jso-apis-0.14.1.jar \
         org/teavm/teavm-jso-impl/0.14.1/teavm-jso-impl-0.14.1.jar \
         org/teavm/teavm-jso/0.14.1/teavm-jso-0.14.1.jar \
         org/teavm/teavm-metaprogramming-api/0.14.1/teavm-metaprogramming-api-0.14.1.jar \
         org/teavm/teavm-metaprogramming-impl/0.14.1/teavm-metaprogramming-impl-0.14.1.jar \
         org/teavm/teavm-platform/0.14.1/teavm-platform-0.14.1.jar \
         org/teavm/teavm-relocated-libs-asm-analysis/0.14.1/teavm-relocated-libs-asm-analysis-0.14.1.jar \
         org/teavm/teavm-relocated-libs-asm-commons/0.14.1/teavm-relocated-libs-asm-commons-0.14.1.jar \
         org/teavm/teavm-relocated-libs-asm-tree/0.14.1/teavm-relocated-libs-asm-tree-0.14.1.jar \
         org/teavm/teavm-relocated-libs-asm-util/0.14.1/teavm-relocated-libs-asm-util-0.14.1.jar \
         org/teavm/teavm-relocated-libs-asm/0.14.1/teavm-relocated-libs-asm-0.14.1.jar \
         org/teavm/teavm-relocated-libs-commons-cli/0.14.1/teavm-relocated-libs-commons-cli-0.14.1.jar \
         org/teavm/teavm-relocated-libs-commons-io/0.14.1/teavm-relocated-libs-commons-io-0.14.1.jar \
         org/teavm/teavm-relocated-libs-hppc/0.14.1/teavm-relocated-libs-hppc-0.14.1.jar \
         org/teavm/teavm-relocated-libs-rhino/0.14.1/teavm-relocated-libs-rhino-0.14.1.jar \
         org/teavm/teavm-tooling/0.14.1/teavm-tooling-0.14.1.jar \
         ; do fetch $MVN_BASE/$j $M2/$j || { echo "PREFLIGHT-FAIL fetch $j"; exit 3; }; done
echo "M2 jars: $(find $M2 -name '*.jar' | wc -l)"
L=$TVM/late; J="env -u JAVA_TOOL_OPTIONS java"; JC="env -u JAVA_TOOL_OPTIONS javac -nowarn"
CLJ=$M2/org/clojure/clojure/1.12.0/clojure-1.12.0.jar; SPEC=$M2/org/clojure/spec.alpha/0.5.238/spec.alpha-0.5.238.jar:$M2/org/clojure/core.specs.alpha/0.4.74/core.specs.alpha-0.4.74.jar
TV=$(ls $M2/org/teavm/*/0.14.1/*.jar | tr '\n' ':')
# ---------- MINI + G2.3 ----------
(export PATH; M2=$M2 FULL=1 HEAP=${HEAP:-4g} G29ALL=${G29ALL:-0} timeout 900 bash $L/mini/build-mini.sh $WORK/mini) > $WORK/mini-build.log 2>&1; echo "mini-build rc=$?"
grep -E "GEN-BRIDGES|BUILD-MS|MINI-IMAGE" $WORK/mini-build.log
[ -f $WORK/mini/out/classes.wasm ] || { echo "MINI-GATE-FAIL no image"; tail -30 $WORK/mini-build.log; exit 4; }
for i in 1 2 3; do timeout 120 $NODEBIN $L/mini/run.mjs $WORK/mini/out/classes.wasm $WORK/mini/out/wasm-gc-runtime.js > $WORK/mini-run-$i.log 2>&1; echo "mini-run-$i rc=$?"; done
cat $WORK/mini-run-1.log | grep -vE '^\s+at '
grep -hE "LATE-TOTALS|REPL-EVAL-US|LOOP-1E6|MINI-" $WORK/mini-run-2.log $WORK/mini-run-3.log | sed 's/^/RUN23 /'
# ---------- COV ----------
rm -rf $WORK/corpus && mkdir -p $WORK/corpus/src $WORK/corpus/out $WORK/cov
(cd $WORK/corpus/src && unzip -q -o $CLJ '*.clj') && find $WORK/corpus/src -name '*.clj' -exec touch {} +
(cd $WORK/corpus && timeout 300 $J -Xss16m -Dclojure.compile.path=out -Dclojure.compiler.direct-linking=false -cp "src:out:$CLJ:$SPEC" clojure.lang.Compile \
   clojure.core clojure.set clojure.string clojure.walk clojure.edn clojure.zip clojure.data clojure.template) > $WORK/corpus.log 2>&1; echo "corpus rc=$? classes=$(find $WORK/corpus/out -name '*.class' | wc -l)"
mkdir -p $WORK/cov/spike/late && cp $WORK/mini/gen/spike/late/BridgesX.class $WORK/cov/spike/late/
$JC -d $WORK/cov -cp "$WORK/cov:$WORK/mini/fix:$WORK/mini/stubs:$CLJ:$TV" $(find $L/src -name '*.java') $WORK/mini/gen/spike/late/Bridges.java $WORK/mini/gen/spike/late/Hosts.java $WORK/mini/gen/spike/late/S[0-9]*.java $L/gen/spike/late/Coverage.java
set -- $($NODEBIN $L/host/validate.mjs $WORK/mini/out/classes.wasm idx)
$J -Dcov.objIdx=$1 -Dcov.thrIdx=$2 -Dcov.dump=$WORK/blobs -cp "$WORK/cov:$CLJ:$TV" spike.late.Coverage $WORK/corpus/out > $WORK/cov.log 2>&1; echo "cov rc=$?"
head -20 $WORK/cov.log
$NODEBIN $L/host/validate.mjs $WORK/mini/out/classes.wasm $WORK/blobs
P=0; grep -q MINI-PASS $WORK/mini-run-1.log || P=5
# G29ALL=1 (C2 G2.9 full): every clojure-1.12.0.jar class file re-parsed in-image equals its build-time parse
if [ "${G29ALL:-0}" = 1 ]; then
  W29=$(unzip -Z1 $CLJ | grep -c '\.class$')
  for i in 1 2 3; do grep -h "^G29-MINI" $WORK/mini-run-$i.log | sed "s/^/RUN$i /"; done
  if grep -q "^G29-MINI classes=$W29 equal=$W29 " $WORK/mini-run-1.log; then echo "G2.9-FULL PASS classes=$W29"; else echo "G2.9-FULL FAIL want classes=$W29 equal=$W29"; grep -h "^G29-DIFF" $WORK/mini-run-1.log | head -20; P=7; fi
fi
echo "LANE-U-MINI-GATES-DONE rc=$P"; exit $P

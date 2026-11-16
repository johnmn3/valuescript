#!/usr/bin/env bash
# Lane U 3a — in-image REPL proof on the c1 base (fork TeaVM, build.sh LATE=1).
# The image's main is lateu.repl (late/repl/src): forms are read and evaluated IN the
# image with clojure.core/eval; every fn*, ns expansion and non-def form compiles to a
# JVM class in-image and becomes a late-linked Wasm GC module (spike.late.Late).
#
#   WORK=~/lane-u-repl PIN=<commit> LEGS="proof bench jvm late0" bash late/jobs/repl-proof.sh
#
# LEGS (any subset, in this order):
#   proof  REPL-PROOF: (ns u.r) (defn f [x] (inc x)) (f 41) => 42 and 10 more forms
#   bench  G2.1/G2.2: E7 eval bench, 6 shapes, 3 reps in one process (ROW lines)
#   cold   G2.2 cold: 3 fresh processes x 1 rep (ROW lines, take the median per shape)
#   jvm    the same proof + bench on a stock JVM from the same AOT classes (values must match)
#   life   G2.6: 100000 fresh-class evals, LATE-MEM every 10000 modules
#   open   G2.4: definterface/deftype/reify/defrecord/defprotocol/extend in-image (OPEN-PROOF PASS) + JVM control
#   late0  G2.10: LATE=0 build of the same app (image-size delta) + its proof leg (control:
#          expected the pre-U refusal "defineClass: no runtime class definition")
set -u
WORK=${WORK:-$HOME/lane-u-repl}; PIN=${PIN:?PIN=<commit> required}
LEGS=${LEGS:-proof bench jvm late0}
HERE=$(cd "$(dirname "$0")" && pwd)
# prep.sh comes from the pinned clone (cloned first if absent)
if [ ! -d $WORK/repo/.git ]; then mkdir -p $WORK && git clone --depth 1 --branch ${BRANCH:-vs-cohost} ${REPO_URL:-https://github.com/johnmn3/valuescript.git} $WORK/repo || { echo "PREFLIGHT-FAIL clone"; exit 3; }; fi
source $WORK/repo/multi-bodied/teavm/late/jobs/prep.sh
prep_fork
seed_work $WORK/w-repl
CLJ="$LIBSRC/clojure-1.12.0.jar:$LIBSRC/spec.alpha-0.5.238.jar:$LIBSRC/core.specs.alpha-0.4.74.jar"
RUN() { (cd $WORK/out-repl && timeout $1 $NODEBIN --experimental-wasm-exnref run-gc.js classes.wasm "${@:2}"); }

# ---------- build: LATE=1 ----------
cd $TVM
if [ ! -f $WORK/out-repl/classes.wasm ]; then
  HEAP=${HEAP:-10g} DESYNC_ALL=1 OUTLINE=1 XSS=256m timeout 2700 bash build.sh $WORK/w-repl lateu.repl $WORK/out-repl $TVM/late/repl/src \
    > $WORK/build-repl.log 2>&1; echo "build rc=$?"
fi
grep -E "GEN-BRIDGES|namespaces:|BUILD-MS|severe|OUTLINER" $WORK/build-repl.log | tail -8
[ -f $WORK/out-repl/classes.wasm ] || { echo "BUILD-GATE-FAIL no image (tail of $WORK/build-repl.log below)"; tail -40 $WORK/build-repl.log; exit 4; }
echo "IMAGE bytes=$(stat -c %s $WORK/out-repl/classes.wasm) sha256=$(sha256sum $WORK/out-repl/classes.wasm | cut -c1-16)"
echo BUILD-GATE-PASS
RC=0
for leg in $LEGS; do
  case $leg in
    proof)
      RUN 900 > $WORK/proof.log 2>&1; echo "proof rc=$?"
      grep -E "^REPL|^LATE-|LATE-CONTRACT|FAIL|load .*ms main" $WORK/proof.log | head -60
      grep -q "REPL-PROOF PASS" $WORK/proof.log || RC=5 ;;
    bench)
      RUN 1800 bench 3 > $WORK/bench.log 2>&1; echo "bench rc=$?"
      grep -E "^ROW|EVALBENCH|LATE-REFUSE|LATE-LINK|FAIL" $WORK/bench.log | head -40 ;;
    cold)
      for i in 1 2 3; do RUN 1200 bench 1 > $WORK/cold-$i.log 2>&1; echo "cold-$i rc=$?"; grep -E "^ROW|FAIL" $WORK/cold-$i.log | sed "s/^/COLD$i /"; done ;;
    jvm)
      JCP="$WORK/w-repl/c/app:$CLJ"
      (timeout 300 env -u JAVA_TOOL_OPTIONS java -cp "$JCP" lateu.repl > $WORK/jvm-proof.log 2>&1); echo "jvm-proof rc=$?"
      grep -E "REPL-F41|REPL-PROOF" $WORK/jvm-proof.log | sed 's/^/JVM /'
      (timeout 600 env -u JAVA_TOOL_OPTIONS java -cp "$JCP" lateu.repl bench 3 > $WORK/jvm-bench.log 2>&1); echo "jvm-bench rc=$?"
      grep -E "^ROW" $WORK/jvm-bench.log | sed 's/^/JVM /' ;;
    life)
      (cd $WORK/out-repl && LATE_MEM_EVERY=10000 timeout 3600 $NODEBIN --experimental-wasm-exnref run-gc.js classes.wasm life 100000) > $WORK/life.log 2>&1; echo "life rc=$?"
      grep -E "^LIFE|LATE-MEM|LATE-CONTRACT|FAIL|load .*ms main" $WORK/life.log | head -40 ;;
    open)
      # G2.4 open world: definterface, deftype through it, (class x), instance?, reify IDeref,
      # defrecord (keyword lookup, assoc, =, hash, print), defprotocol + extend-protocol /
      # extend-type / inline impls, satisfies?: lateu.repl/open-forms, values checked in-image
      RUN 900 open > $WORK/open.log 2>&1; echo "open rc=$?"
      grep -E "^OPEN|LATE-REFUSE|LATE-LINK" $WORK/open.log | head -60
      grep -q "OPEN-PROOF PASS" $WORK/open.log || RC=6
      JCP="$WORK/w-repl/c/app:$CLJ"
      (timeout 300 env -u JAVA_TOOL_OPTIONS java -cp "$JCP" lateu.repl open > $WORK/jvm-open.log 2>&1); echo "jvm-open rc=$?"
      grep -E "OPEN-PROOF|OPEN-FAIL|OPEN-MISMATCH" $WORK/jvm-open.log | sed 's/^/JVM /' ;;
    late0)
      seed_work $WORK/w-repl0
      if [ ! -f $WORK/out-repl0/classes.wasm ]; then
        LATE=0 HEAP=${HEAP:-10g} DESYNC_ALL=1 OUTLINE=1 XSS=256m timeout 2700 bash build.sh $WORK/w-repl0 lateu.repl $WORK/out-repl0 $TVM/late/repl/src \
          > $WORK/build-repl0.log 2>&1; echo "build0 rc=$?"
      fi
      grep -E "BUILD-MS|severe" $WORK/build-repl0.log | tail -2
      if [ -f $WORK/out-repl0/classes.wasm ]; then
        B1=$(stat -c %s $WORK/out-repl/classes.wasm); B0=$(stat -c %s $WORK/out-repl0/classes.wasm)
        echo "G2.10 IMAGE-DELTA late1=$B1 late0=$B0 delta=$((B1 - B0))"
        (cd $WORK/out-repl0 && timeout 600 $NODEBIN --experimental-wasm-exnref run-gc.js classes.wasm) > $WORK/proof0.log 2>&1; echo "proof0 rc=$?"
        grep -E "^REPL" $WORK/proof0.log | head -6; grep -E "REPL-CAUSE" $WORK/proof0.log | sort | uniq -c | head -4
      fi ;;
  esac
done
echo "LANE-U-REPL-PROOF-DONE legs=[$LEGS] rc=$RC"
exit $RC

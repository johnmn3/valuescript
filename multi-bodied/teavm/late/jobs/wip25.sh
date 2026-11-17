#!/usr/bin/env bash
# Lane U pin25 candidate (wip25) venue gates — everything the teavm-driver box could not hold (two global OOM kills).
# One process at a time; peak RSS ~5-6 GB (HEAP=4g TeaVM, then node), fits an 8 GB cap. Steps, each with an EXACT
# pass line (WIP25-...); the job passes only when every one prints:
#   0. prep: clone + pin check + JDK 21 / Node 24 + lib set + Maven jars + the FORK jars built from THIS tree
#      (fork classlib carries the TString.substring StringIndexOutOfBoundsException fix; strict mode via -Dteavm.spike.strict)
#   1. default mini (stock TeaVM):          WIP25-MINI PASS ok=168
#   2. strict Eve-fill mini (fork jars, EVEFILL=1, MINI_JAVA_PROPS=-Dteavm.spike.strict=true):
#        WIP25-EVEFILL PASS 13/13 · WIP25-OPEN PASS 40/40 (all of #63's open forms, printed as the JVM's)
#        WIP25-EXC PASS 28/28 (late/mini/exc-forms.edn: aget 5 / -1, subs, nth vector / string, NPE x2, long-array aset,
#          quot/rem/mod by zero (long + int), MIN / -1, Math/round, sqrt, pow, %e)
#   3. strict Eve-fill + COHOST mini (= the driver's c25.sh): route2/body.clj's cohost arm in-image, then cohost's battery
#        WIP25-COHOST-PAST-NS-EVAL YES · WIP25-COHOST-EVAL PASS 4/4 · WIP25-BATTERY PASS 221/221
#   strict images: WIP25-DIVCHECK PASS <image> (late/mini/divcalls.mjs: WasmGCSupport idiv/irem/ldiv/lrem called, from
#     clojure.lang.Numbers::quotient* and spike.late.Late::idiv/ldiv/irem/lrem)
#   every image: WIP25-FNSIZES PASS <image> (each spike.late.Bridges* function body < 65536 bytes, the fork's limit)
#   4. U preflights (JVM): WIP25-PREFLIGHT-COHOST PASS 1704/1704 · WIP25-PREFLIGHT-REPL PASS 1372/1372
#   WORK=<fresh dir> PIN=<sha> BRANCH=vs-cohost bash late/jobs/wip25.sh   (REPO_URL names another clone source)
set -u
WORK=${WORK:-$HOME/lane-u-wip25}; PIN=${PIN:?PIN=<commit> required}; export BRANCH=${BRANCH:-vs-cohost}
if [ ! -d $WORK/repo/.git ]; then mkdir -p $WORK && git clone --depth 1 --branch $BRANCH ${REPO_URL:-https://github.com/johnmn3/valuescript.git} $WORK/repo || { echo "PREFLIGHT-FAIL clone"; exit 3; }; fi
# LOAD_GATE=<n> (shared boxes, not the venue): before each heavy step wait for load1 < n and >= 6 GB MemAvailable
heavy() { [ -n "${LOAD_GATE:-}" ] || return 0; while :; do l=$(cut -d' ' -f1 /proc/loadavg); m=$(awk '/MemAvailable/{print int($2/1048576)}' /proc/meminfo)
  awk -v l=$l -v g=$LOAD_GATE -v m=$m 'BEGIN{exit !(l<g && m>=6)}' && { echo "[gate $(date +%H:%M:%S)] load1=$l mem=${m}G go: $1"; return 0; }; sleep 30; done; }
source $WORK/repo/multi-bodied/teavm/late/jobs/prep.sh
echo "--- df / free at start"; df -h $WORK | tail -1; free -g | head -2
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
heavy fork-jars; prep_fork
export PATH NODEBIN M2
L=$TVM/late; MINI=$L/mini; HEAP=${HEAP:-4g}; P=0
FNS() { local o; o=$($NODEBIN $MINI/fnsizes.mjs $1/out/classes.wasm spike.late.Bridges 2>&1); echo "$o" | sed "s/^/[$2] /"
  if echo "$o" | grep -q '^FN-SIZES PASS'; then echo "WIP25-FNSIZES PASS $2"; else echo "WIP25-FNSIZES FAIL $2"; P=1; fi; }
DIVC() { local o; o=$($NODEBIN $MINI/divcalls.mjs $1/out/classes.wasm 2>&1); echo "$o" | sed "s/^/[$2] /"
  if echo "$o" | grep -q '^DIVCHECK PASS'; then echo "WIP25-DIVCHECK PASS $2"; else echo "WIP25-DIVCHECK FAIL $2"; P=1; fi; }
gate() { if [ "$2" = 1 ]; then echo "$1"; else echo "$3"; P=1; fi; }
peak() { ps -o rss= -p $1 2>/dev/null; }
# ---------- 1. default mini (stock TeaVM 0.14.1) ----------
say "1. default mini"; heavy mini
(M2=$M2 HEAP=$HEAP timeout 1500 bash $MINI/build-mini.sh $WORK/m) > $WORK/m.log 2>&1; echo "mini-build rc=$?"; grep -E "BUILD-MS|MINI-IMAGE" $WORK/m.log
timeout 300 $NODEBIN --experimental-wasm-exnref $MINI/run.mjs $WORK/m/out/classes.wasm $WORK/m/out/wasm-gc-runtime.js > $WORK/m.run 2>&1; echo "mini-run rc=$?"
N=$(grep -c '^OK ' $WORK/m.run); grep -E '^FAIL|MINI-FAIL' $WORK/m.run | head -10
gate "WIP25-MINI PASS ok=168" $(grep -q '^MINI-PASS' $WORK/m.run && [ "$N" = 168 ] && echo 1 || echo 0) "WIP25-MINI FAIL ok=$N"
FNS $WORK/m mini; rm -rf $WORK/m
# ---------- 2. strict Eve-fill mini ----------
say "2. strict Eve-fill mini"; heavy evefill
(M2=$M2 HEAP=$HEAP FORK_CP=$FORK_CP EVEFILL=1 MINI_JAVA_PROPS=-Dteavm.spike.strict=true timeout 1800 bash $MINI/build-mini.sh $WORK/e) > $WORK/e.log 2>&1; echo "evefill-build rc=$?"; grep -E "BUILD-MS|MINI-IMAGE|exceeds" $WORK/e.log
EVE_SNAP=$WORK/snap-e timeout 600 $NODEBIN --experimental-wasm-exnref $MINI/run.mjs $WORK/e/out/classes.wasm $WORK/e/out/wasm-gc-runtime.js evefill > $WORK/e.fill 2>&1; echo "evefill-run rc=$?"
grep -E 'EVEFILL [0-9]+ FAIL|EVEFILL-DONE' $WORK/e.fill | cut -c1-400
gate "WIP25-EVEFILL PASS 13/13" $(grep -q '^EVEFILL-DONE ok=13/13$' $WORK/e.fill && echo 1 || echo 0) "WIP25-EVEFILL FAIL"
NODEBIN=$NODEBIN bash $MINI/open-forms.sh $WORK/e > $WORK/e.open 2>&1; cat $WORK/e.open | cut -c1-400
gate "WIP25-OPEN PASS 40/40" $(grep -q '^OPEN-MINI 40/40$' $WORK/e.open && echo 1 || echo 0) "WIP25-OPEN FAIL"
NODEBIN=$NODEBIN bash $MINI/open-forms.sh $WORK/e $MINI/exc-forms.edn > $WORK/e.exc 2>&1; cat $WORK/e.exc | cut -c1-400
gate "WIP25-EXC PASS 28/28" $(grep -q '^FORMS-MINI 28/28$' $WORK/e.exc && echo 1 || echo 0) "WIP25-EXC FAIL"
FNS $WORK/e evefill-strict; DIVC $WORK/e evefill-strict; rm -rf $WORK/e $WORK/snap-e
# ---------- 3. strict Eve-fill + COHOST mini: the body's cohost arm + battery ----------
say "3. strict Eve-fill + COHOST mini"; heavy cohost
(M2=$M2 HEAP=$HEAP FORK_CP=$FORK_CP EVEFILL=1 COHOST=1 MINI_JAVA_PROPS=-Dteavm.spike.strict=true timeout 1800 bash $MINI/build-mini.sh $WORK/c) > $WORK/c.log 2>&1; echo "cohost-build rc=$?"; grep -E "BUILD-MS|MINI-IMAGE|COHOST:|exceeds" $WORK/c.log
FNS $WORK/c cohost-strict; DIVC $WORK/c cohost-strict
(cd $MINI && EVE_SNAP=$WORK/snap-c timeout 1800 $NODEBIN --experimental-wasm-exnref run.mjs $WORK/c/out/classes.wasm $WORK/c/out/wasm-gc-runtime.js evefill cohost battery) > $WORK/c.run 2>&1 &
CP=$!; PK=0; while kill -0 $CP 2>/dev/null; do r=$(ps -o rss= --ppid $CP 2>/dev/null | sort -n | tail -1); r=${r:-0}; [ "$r" -gt "$PK" ] && PK=$r; sleep 5; done; wait $CP; echo "cohost-run rc=$? peak-node-rss-kb=$PK"
grep -E "MARK|COHOST|ADAPTER|STEP-FAIL|^  cause|^battery|RuntimeError" $WORK/c.run | head -30 | cut -c1-400; grep -A10 RuntimeError $WORK/c.run | sed 's/ (wasm.*//' | head -12
gate "WIP25-COHOST-PAST-NS-EVAL YES" $(grep -q '^ADAPTER= ' $WORK/c.run && echo 1 || echo 0) "WIP25-COHOST-PAST-NS-EVAL NO"
E=0; for w in '=> 500500 ' '=> 610 ' '=> {:n 1, :k [1 2]} ' '=> "1.12.0" '; do grep '^COHOST-EVAL= ' $WORK/c.run | grep -qF "$w" && E=$((E+1)); done
gate "WIP25-COHOST-EVAL PASS 4/4" $([ $E = 4 ] && echo 1 || echo 0) "WIP25-COHOST-EVAL FAIL $E/4"
gate "WIP25-BATTERY PASS 221/221" $(grep -q '^battery: 221/221 stock behaviors pass' $WORK/c.run && echo 1 || echo 0) "WIP25-BATTERY FAIL $(grep '^battery:' $WORK/c.run | head -1)"
grep -E '^(FAIL|  FAIL|battery-fail)' $WORK/c.run | head -20 | cut -c1-300
rm -rf $WORK/c $WORK/snap-c
# ---------- 4. U preflights (JVM; GenBridges' new type buckets compile here too) ----------
say "4. preflights"; heavy preflights
M2=$M2 timeout 900 bash $L/preflight/preflight.sh $WORK/pfc cohost > $WORK/pfc.log 2>&1; echo "preflight-cohost rc=$?"; grep -E "SEAT-BOOTED|^battery|RECORDED|PREFLIGHT" $WORK/pfc.log | cut -c1-200
gate "WIP25-PREFLIGHT-COHOST PASS 1704/1704" $(grep -q '^PREFLIGHT-PASS classes=1704 compiled=1704 refused=0 ' $WORK/pfc.log && echo 1 || echo 0) "WIP25-PREFLIGHT-COHOST FAIL"
M2=$M2 timeout 900 bash $L/preflight/preflight.sh $WORK/pfr repl > $WORK/pfr.log 2>&1; echo "preflight-repl rc=$?"; grep -E "PROOF|RECORDED|PREFLIGHT" $WORK/pfr.log | cut -c1-200
gate "WIP25-PREFLIGHT-REPL PASS 1372/1372" $(grep -q '^PREFLIGHT-PASS classes=1372 compiled=1372 refused=0 ' $WORK/pfr.log && echo 1 || echo 0) "WIP25-PREFLIGHT-REPL FAIL"
rm -rf $WORK/pfc $WORK/pfr
echo "--- df / du at end"; df -h $WORK | tail -1; du -sh $WORK 2>/dev/null | tail -1
echo "WIP25-DONE rc=$P"; exit $P

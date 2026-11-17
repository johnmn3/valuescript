#!/usr/bin/env bash
# C2 3a static preflight (pin12): run the in-image LateCompiler ON THE JVM over every class the Compiler defines
# for a workload, against the census GenBridges builds for that body, so each "no base bridge" / host-shape
# refusal shows up in seconds, all at once, instead of one per 12g venue run.
#   1. AOT the body's namespaces (as build.sh / cohost-boot.sh do: direct linking)
#   2. run the workload on a JVM seat with gap.Agent recording every DynamicClassLoader class in definition order
#      (no direct linking: the image's Compiler has none)
#   3. GenBridges + GenHosts over the AOT app (the body's contract), then spike.late.Preflight compiles the recorded
#      classes in order with that census (forward declarations, bindSlots as Late.defineClass; rebadge's type
#      resolutions since pin24 (Late.resolveTypes: a record naming itself, #63); no link).
# Negative control: pin8's producer -> V IPersistentMap valAt(OO) (ember #19), pin9's -> RT.seqOrElse (ember #23).
# usage: preflight.sh <work-dir> repl|cohost [GenBridges.java]     (~20 s; JDK 21, ~/.m2 clojure/spec/asm/teavm 0.14.1)
# cohost: the JVM seat runs cohost.boot/boot! on the stock core.clj + make-user-ns! + the 221-behavior battery.
#   cohost.memory-eve refusals are JVM-seat only (boot! loads it when host-name is :clj; the image's is :teavm).
set -eu
HERE=$(cd "$(dirname "$0")" && pwd); LATE=$(dirname "$HERE"); TVM=$(dirname "$LATE"); MB=$(dirname "$TVM"); REPO=$(dirname "$MB")
W=$(mkdir -p "$1" && cd "$1" && pwd); MODE=$2; GB=${3:-$LATE/gen/spike/late/GenBridges.java}
M2=${M2:-$HOME/.m2/repository}
CLJJ=$M2/org/clojure/clojure/1.12.0/clojure-1.12.0.jar
SPECS="$M2/org/clojure/spec.alpha/0.5.238/spec.alpha-0.5.238.jar $M2/org/clojure/core.specs.alpha/0.4.74/core.specs.alpha-0.4.74.jar"
CLJ=$CLJJ:$(echo $SPECS | tr ' ' ':')
ASM=$M2/org/ow2/asm/asm/9.8/asm-9.8.jar; TVCL=$M2/org/teavm/teavm-classlib/0.14.1/teavm-classlib-0.14.1.jar
TVA=$(ls $M2/org/teavm/*/0.14.1/*.jar | grep -v devserver | tr '\n' ':'); TV=$(echo "$TVA" | tr ':' '\n' | grep -v classlib | tr '\n' ':')
rm -rf "$W"/{agent,app,pre,rec,gc,g,hc,stubs} && mkdir -p "$W"/{agent,app,pre,gc,g,hc/spike/late,stubs}
javac -nowarn -d "$W/agent" "$HERE/src/gap/Agent.java" && printf 'Premain-Class: gap.Agent\n' > "$W/agent/m.txt" && jar cfm "$W/agent.jar" "$W/agent/m.txt" -C "$W/agent" gap
javac -nowarn -d "$W/stubs" -cp "$TVA" $(find "$TVM/stubs" -name '*.java' -not -path '*/org/xml/*') 2>/dev/null || true
if [ "$MODE" = repl ]; then
  SRC=$LATE/repl/src; XCP=$W/pre
  java -cp "$SRC:$CLJ:$W/app" clojure.main -e "(binding [*compile-path* \"$W/app\"] (compile 'clojure.core.specs.alpha) (compile 'lateu.repl))" > /dev/null
  java -javaagent:"$W/agent.jar=$W/rec" -cp "$W/app:$CLJ" clojure.main -e "(require 'lateu.repl) (lateu.repl/-main \"open\") (lateu.repl/-main) (lateu.repl/-main \"bench\" \"1\")" 2>&1 | grep -E "PROOF|DONE"
else
  EVE=""; for r in src apps/network-atoms/src adapters/slab-io/protocol/src adapters/http/java/src adapters/http-server/jdk/src adapters/crypto/teavm/src adapters/crypto/portable/src adapters/core/clojure/src adapters/completion/clojure/src adapters/coll/jvm/src adapters/slab/heap/src adapters/region/teavm/src adapters/encoding/java/src adapters/int32/jvm/src adapters/codec/byte-array/src adapters/process/java/src adapters/thread/jvm/src adapters/types/jvm/src adapters/types/js/src adapters/journal-file/teavm/src; do EVE="$EVE:$REPO/eve/$r"; done
  SRC="$MB/route2-teavm:$MB/route2-teavm/src:$MB/src$EVE:$MB/route2-teavm/vendor"; XCP=$W/pre
  javac -nowarn -encoding UTF-8 -d "$W/pre" -cp "$TVA" "$MB"/route2-teavm/src/*.java "$MB"/route2-teavm/basecompare/*.java
  java -Dclojure.compiler.direct-linking=true -Dclojure.spec.skip-macros=true -cp "$W/app:$W/pre:$SRC:$CLJ" clojure.main \
    -e "(binding [*compile-path* \"$W/app\"] (compile 'clojure.core.specs.alpha) (compile 'route2.body) (compile 'cohost.boot) (compile 'cohost.battery))" > /dev/null 2>&1
  RES=$W/cohost-res/clojure-1.12.0; mkdir -p "$RES"; (cd "$RES" && for j in $CLJJ $SPECS; do unzip -o -q "$j" 'clojure/*'; done)
  java -Xss256m -javaagent:"$W/agent.jar=$W/rec" -cp "$W/app:$W/pre:$SRC:$CLJ:$TVA" clojure.main -e "(require 'route2.body 'cohost.hosts.teavm 'cohost.boot 'cohost.battery) ((resolve 'cohost.boot/boot!) {:root \"$RES\"}) (println \"SEAT-BOOTED\") ((resolve 'cohost.boot/make-user-ns!)) ((resolve 'cohost.battery/run-battery!) (resolve 'cohost.boot/eval-str))" 2>&1 | grep -E "SEAT-BOOTED|^battery:"
fi
echo "RECORDED $(wc -l < "$W/rec/order.txt") classes"
# pin20: census-only AOT of the namespaces a body loads from source at run time (late/census-ns.txt), as build.sh
rm -rf "$W/census" && mkdir -p "$W/census"
java -Dclojure.compiler.direct-linking=true -Dclojure.spec.skip-macros=true -Dcensus.dir="$W/census" -Dcensus.list="$LATE/census-ns.txt" -cp "$W/app:$XCP:$SRC:$CLJ" clojure.main -e "$(cat "$LATE/census-ns.clj")" > "$W/census.log" 2>&1 || { tail -5 "$W/census.log"; echo "PREFLIGHT-FAIL census-ns AOT"; exit 1; }
grep "^CENSUS-NS" "$W/census.log"
javac -nowarn -d "$W/gc" -cp "$CLJJ:$ASM" "$GB" "$LATE/gen/spike/late/GenHosts.java"
java -Dlate.classlib="$TVCL:$W/stubs" -cp "$W/gc:$ASM:$W/app:$XCP:$CLJ" spike.late.GenBridges "$W/g" - "$W/app" $CLJJ $SPECS "census:$W/census" | grep "GEN-BRIDGES scanned"
java -cp "$W/gc:$W/app:$XCP:$CLJ" spike.late.GenHosts "$W/g" 32 64 "$LATE/shapes.txt" "$W/g/host-shapes.txt" > /dev/null
cp "$W/g/spike/late/BridgesX.class" "$W/hc/spike/late/"
javac -nowarn -d "$W/hc" -cp "$W/hc:$W/app:$XCP:$CLJ:$TV" $(find "$HERE/src/spike" "$HERE/src/org" -name '*.java') "$LATE"/src/spike/late/*.java "$W"/g/spike/late/*.java
java -cp "$W/hc:$W/app:$XCP:$CLJ:$TV" spike.late.Preflight "$W/rec" > "$W/preflight.txt" 2>&1 && RC=0 || RC=$?
grep -v "^PREFLIGHT-REFUSE" "$W/preflight.txt"
exit $RC

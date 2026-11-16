#!/usr/bin/env bash
# 3a miniature: fixture AOT on the JVM -> bridge census -> in-image late compiler + fixtures
# + an in-image eval REPL (Compiler.eval -> FnExpr -> DynamicClassLoader.defineClass -> Late)
# -> stock TeaVM 0.14.1 wasm-gc with c1's fix/ shadows, stubs and StubPlugin (fast analysis,
# ADVANCED, DESYNC_ALL like the c1 v4 proof) -> node.
# usage: build-mini.sh <work-dir>      env: M2 (default ~/.m2/repository), HEAP (default 4g),
#        FULL=1 (census the clojure/spec jars too: the full base contract c1 carries)
# needs: JDK 21 on PATH, node >= 22, ~/.m2 with clojure 1.12.0, asm 9.8, jzlib 1.1.3 and the
# org.teavm 0.14.1 artifacts (fetch-deps.sh fetches them with Maven if absent).
set -eu
HERE=$(cd "$(dirname "$0")" && pwd); LATE=$(dirname "$HERE"); TVM=$(dirname "$LATE")
W=$(mkdir -p "$1" && cd "$1" && pwd)
M2=${M2:-$HOME/.m2/repository}; HEAP=${HEAP:-4g}
CLJ=$M2/org/clojure/clojure/1.12.0/clojure-1.12.0.jar
ASM=$M2/org/ow2/asm/asm/9.8/asm-9.8.jar
SPEC=$M2/org/clojure/spec.alpha/0.5.238/spec.alpha-0.5.238.jar:$M2/org/clojure/core.specs.alpha/0.4.74/core.specs.alpha-0.4.74.jar
JZ=$M2/com/jcraft/jzlib/1.1.3/jzlib-1.1.3.jar
TV=$(ls $M2/org/teavm/*/0.14.1/*.jar | grep -v devserver | tr '\n' ':')
TVCL=$M2/org/teavm/teavm-classlib/0.14.1/teavm-classlib-0.14.1.jar
# FORK_CP=<fork-classpath.sh output> (pin23): build on the fork's jars (the body image's TeaVM) instead of stock 0.14.1
if [ -n "${FORK_CP:-}" ]; then TV="$FORK_CP:"; TVCL=$(echo "$FORK_CP" | tr ':' '\n' | grep -E 'classlib/build/libs/classlib-[^/]*\.jar$' | head -1); fi
t0=$(date +%s)
say() { echo "[mini +$(( $(date +%s) - t0 ))s] $*"; }
rm -rf "$W"/{fx,c,gen,out,fixsrc,fix,stubs,genc,table,res,ressrc,plugin,empty} && mkdir -p "$W"/{fx,c,gen,out,fix,stubs,genc,table,res,ressrc,plugin,empty}
say "1. fixture AOT"
javac -nowarn -d "$W/c" "$HERE/dflt/MiniDflt.java"   # base class in the default package (TeaVM classpath via $W/c)
java -cp "$CLJ:$SPEC:$HERE/fixture:$W/c" clojure.main -e "(binding [*compile-path* \"$W/fx\"] (compile 'u.m))"
rm -f "$W/fx/u/m__init.class" "$W/fx/u/m\$fn__"*.class "$W/fx/u/m\$loading__"*.class
python3 - "$W" <<'PY'
import os, sys, struct
w = sys.argv[1]; root = os.path.join(w, "fx")
def header(b):
    n = struct.unpack('>H', b[8:10])[0]; p = 10; i = 1; utf = {}; clsn = {}
    while i < n:
        t = b[p]; p += 1
        if t == 1:
            l = struct.unpack('>H', b[p:p+2])[0]; utf[i] = b[p+2:p+2+l].decode('utf-8', 'replace'); p += 2 + l
        elif t in (5, 6): p += 8; i += 1
        elif t == 7: clsn[i] = struct.unpack('>H', b[p:p+2])[0]; p += 2
        elif t in (8, 16, 19, 20): p += 2
        elif t == 15: p += 3
        else: p += 4
        i += 1
    acc, this, sup = struct.unpack('>HHH', b[p:p+6])
    return acc, utf.get(clsn.get(sup))
def is_iface(b): return bool(header(b)[0] & 0x200)
def is_obj(b): return not is_iface(b) and header(b)[1] == 'java/lang/Object'
cls = []
for dp, _, fns in os.walk(os.path.join(root, "u")):
    for fn in fns:
        if fn.endswith(".class"):
            path = os.path.join(dp, fn); b = open(path, "rb").read()
            cls.append((os.path.relpath(path, root)[:-6].replace(os.sep, "."), b))
# run-time interfaces first, then deftype/reify classes (super Object), then inner classes first
# (a class's referents are defined before it)
cls.sort(key=lambda c: (not is_iface(c[1]), not is_obj(c[1]), -c[0].count('$'), c[0]))
names, hexes = [], []
for n, b in cls:
    names.append(n); hexes.append(b.hex())
src = ["package mini;\n/** GENERATED fixture class bytes (inner classes first). */\nfinal class Fixtures {\n  static final String[] NAMES = {" + ", ".join('"%s"' % x for x in names) + "};\n  static final String[] HEX = {\n"]
for h in hexes:
    src.append("    " + " + ".join('"%s"' % h[i:i+2000] for i in range(0, len(h), 2000)) + ",\n")
src.append("  };\n  static byte[] bytes(int i) { String h = HEX[i]; byte[] b = new byte[h.length() / 2];\n    for (int k = 0; k < b.length; k++) b[k] = (byte) Integer.parseInt(h.substring(2 * k, 2 * k + 2), 16); return b; }\n}\n")
os.makedirs(os.path.join(w, "gen/mini"), exist_ok=True)
open(os.path.join(w, "gen/mini/Fixtures.java"), "w").write("".join(src))
PY
# EVEFILL=1 (pin23): the in-image Eve fill miniature. Eve's namespaces (the cohost body's adapter roots, TeavmHeap
# included) and cohost.memory are AOT-compiled into the base app (NsTable inits); cohost.memory-eve stays SOURCE
# (a resource, loaded in-image by require, as boot! does) and joins the census through late/census-ns.txt.
# pin25: lateu.census joins the app as in the repl image (its host shapes: CensusBag's IFn/ILookup/Counted/IType; its
# bridges: Stream.map/reduce, MethodHandles), so open-forms.sh runs all of #63's open forms in this image.
APP="$W/empty"; INITS="$W/inits.txt"; EVERES=""; EVECP=""
if [ "${EVEFILL:-0}" = 1 ]; then
  say "2b. EVEFILL: Eve + cohost.memory AOT, memory-eve census"
  # COHOST=1 (pin25, #62's stand-in): also the body's cohost arm (cohost.boot / battery / hosts.teavm AOT, as the
  # cohost preflight compiles them) and the stock .clj tree boot! slurps, as /cohost-res/clojure-1.12.0/... resources
  COHOSTNS=""; COHOSTCP=""; COHOSTREQ=""
  if [ "${COHOST:-0}" = 1 ]; then COHOSTNS=" cohost.boot cohost.battery cohost.hosts.teavm"; COHOSTREQ=" 'cohost.hosts.teavm 'cohost.boot 'cohost.battery"
    COHOSTCP=":$(dirname "$TVM")/route2-teavm:$(dirname "$TVM")/route2-teavm/src:$(dirname "$TVM")/src"; fi
  MB=$(dirname "$TVM"); REPO=$(dirname "$MB"); APP="$W/app"; rm -rf "$W/app" "$W/census" && mkdir -p "$W/app" "$W/census"
  for r in src apps/network-atoms/src adapters/slab-io/protocol/src adapters/http/java/src adapters/http-server/jdk/src adapters/crypto/teavm/src adapters/crypto/portable/src adapters/core/clojure/src adapters/completion/clojure/src adapters/coll/jvm/src adapters/slab/heap/src adapters/region/teavm/src adapters/encoding/java/src adapters/int32/jvm/src adapters/codec/byte-array/src adapters/process/java/src adapters/thread/jvm/src adapters/types/jvm/src adapters/types/js/src adapters/journal-file/teavm/src; do EVECP="$EVECP:$REPO/eve/$r"; done
  EVECP="${EVECP#:}:$MB/route2-teavm/vendor"
  javac -nowarn -encoding UTF-8 -d "$W/app" -cp "$TV" "$MB"/route2-teavm/src/*.java "$MB"/route2-teavm/basecompare/*.java   # the body's PRE classes
  java -Dclojure.compiler.direct-linking=true -Dclojure.spec.skip-macros=true -cp "$W/app:$EVECP:$CLJ:$SPEC:$LATE/repl/src$COHOSTCP" clojure.main -e "(binding [*compile-path* \"$W/app\"] (doseq [n '[clojure.core.specs.alpha cohost.memory eve.deftype-proto.alloc eve.mem eve.vec eve.map eve.set eve.list eve.atom eve.codec lateu.census$COHOSTNS]] (compile n)))" > "$W/evefill-aot.log" 2>&1 || { tail -20 "$W/evefill-aot.log"; exit 3; }
  # inits: the namespaces a JVM run of the fill's load path initialises (clojure.core and the clojure.* it pulls in
  # included), recorded the way build.sh step 4 records the body's (-verbose:class), plus every AOT'd app namespace
  java -verbose:class -Dclojure.compiler.direct-linking=true -Dclojure.spec.skip-macros=true -cp "$W/app:$EVECP:$CLJ:$SPEC$COHOSTCP" clojure.main -e "(require 'clojure.core.specs.alpha 'clojure.java.io 'cohost.memory 'cohost.memory-eve$COHOSTREQ)" > "$W/evefill-verbose.log" 2>&1 || { tail -20 "$W/evefill-verbose.log"; exit 3; }
  { grep -oE "\] [a-zA-Z][A-Za-z0-9_.\$]*__init " "$W/evefill-verbose.log" | awk '{print $2}'
    (cd "$W/app" && find . -name '*__init.class' | sed 's|^\./||; s|\.class$||; s|/|.|g'); } | sort -u > "$W/inits-eve.txt"; INITS="$W/inits-eve.txt"
  java -Dclojure.compiler.direct-linking=true -Dclojure.spec.skip-macros=true -Dcensus.dir="$W/census" -Dcensus.list="$LATE/census-ns.txt" -cp "$W/app:$EVECP:$CLJ:$SPEC$COHOSTCP" clojure.main -e "$(cat "$LATE/census-ns.clj")" > "$W/census.log" 2>&1; grep "^CENSUS-NS" "$W/census.log"
  EVERES="cohost/memory_eve.clj"
  say "EVEFILL app: $(find "$W/app" -name '*.class' | wc -l) classes, $(wc -l < "$INITS") namespaces"
fi
say "3. c1 support: fix/ shadows (stock-jar form), stubs, ns table, resources, plugin"
# FORK_CP: fix/ is absorbed into the fork jars (build.sh never compiles it) and its copies are older than the fork's
# (WasmGCGenerationVisitor lacks the fork's strict checks) - shadowing them over FORK_CP built a stale backend into the
# image (pin25: the strict div/rem check never reached). Shadow only the classlib overlay below, which is the fork's own.
if [ -n "${FORK_CP:-}" ]; then mkdir -p "$W/fixsrc"; else cp -r "$TVM/fix" "$W/fixsrc"; fi
# open world (G2.4): the classlib overlay for run-time classes (rebadged pool classes,
# MethodInfo-less reflective members) lives in the fork; the miniature shadows it the same way
FCL="$TVM/fork/classlib/src/main/java/org/teavm/classlib"
mkdir -p "$W/fixsrc/org/teavm/classlib/java/lang/reflect" "$W/fixsrc/org/teavm/classlib/impl"
cp "$FCL/java/lang/TClass.java" "$W/fixsrc/org/teavm/classlib/java/lang/"
cp "$FCL/java/lang/reflect/TExecutable.java" "$FCL/java/lang/reflect/TMethod.java" "$FCL/java/lang/reflect/TConstructor.java" "$FCL/java/lang/reflect/TField.java" "$W/fixsrc/org/teavm/classlib/java/lang/reflect/"
cp "$FCL/java/lang/TLateOverlay.java" "$W/fixsrc/org/teavm/classlib/java/lang/"
# EVEFILL: Eve's JVM thread adapter (the body's EVE_ROOTS) names Thread.ofVirtual and Runtime.addShutdownHook: the fork's TThread / TRuntime supply them
[ "${EVEFILL:-0}" = 1 ] && cp "$FCL/java/lang/TThread.java" "$FCL/java/lang/TRuntime.java" "$W/fixsrc/org/teavm/classlib/java/lang/"
grep -rl 'com.carrotsearch.hppc' "$W/fixsrc" | xargs -r sed -i 's/com\.carrotsearch\.hppc/org.teavm.hppc/g'
javac -nowarn -d "$W/fix" -cp "$TV:$ASM" $(find "$W/fixsrc" -name '*.java') 
javac -nowarn -d "$W/stubs" -cp "$W/fix:$TV" $(find "$TVM/stubs" -name '*.java' -not -path '*/org/xml/*')
javac -nowarn --release 8 -d "$W/stubs" -cp "$W/fix:$TV" $(find "$TVM/stubs/org/xml" -name '*.java')
cp -r "$TVM/stubs/META-INF" "$W/stubs/"
javac -nowarn -d "$W/genc" -cp "$ASM:$CLJ" "$TVM/gen/spike/GenNsTable.java" "$TVM/gen/spike/GenResources.java"
: > "$W/inits.txt"
# EVEFILL: the Clojure jars are roots too, as in build.sh step 5 (clojure.core__init and the clojure.* inits the
# recorded list names resolve only there; without them GenNsTable drops them and core never loads in-image)
# and the spec jars, as in build.sh (its CLJ carries them): the ns macro's spec check loads clojure.spec.alpha and
# clojure.core.specs.alpha (AOT'd into the app above, as cohost-boot.sh prebuilds it) in-image
NSROOTS=""; [ "${EVEFILL:-0}" = 1 ] && NSROOTS=$(echo "$CLJ:$SPEC" | tr ":" " ")
java -cp "$W/genc:$ASM" spike.GenNsTable "$W/table" "$INITS" "$APP" "$W/stubs" "$TVCL" $NSROOTS
# G2.9 class reader (pin13): a sample of clojure.* class files (every 24th, plus clojure/core__init and
# clojure/lang/Compiler) compiled in as resources, with the build-time ClassDigest of each; the image re-parses them
G29="clojure/core__init.class clojure/lang/Compiler.class $(unzip -Z1 "$CLJ" | grep '^clojure/.*\.class$' | grep -v '^clojure/asm/' | awk 'NR % 24 == 1' | tr '\n' ' ')"
# G29ALL=1 (pin15, the full G2.9): EVERY class file in clojure-1.12.0.jar (3669, 7.3 MB) as resources
# (GenResources shards past 256 resources)
[ "${G29ALL:-0}" = 1 ] && G29="$(unzip -Z1 "$CLJ" | grep '\.class$' | tr '\n' ' ')"
rm -rf "$W/g29" && mkdir -p "$W/g29/late-g29" "$W/g29c"
javac -nowarn -d "$W/g29c" -cp "$CLJ" "$LATE/src/spike/late/ClassDigest.java"
java -cp "$W/g29c:$CLJ" spike.late.ClassDigest $G29 > "$W/g29/late-g29/digests.txt"
# EVEFILL: the body's resource set (build.sh RESOURCES=clojure/version.properties, core's *clojure-version* reads it)
# plus memory-eve's source. Not the G2.9 sample: with clojure/core__init.class AND clojure/core.clj as resources at
# equal timestamps RT.load takes the source path, and RT.<clinit> never loads clojure.core.
RESLIST="clojure/core.clj late-g29/digests.txt $G29"; [ "${EVEFILL:-0}" = 1 ] && RESLIST="clojure/version.properties $EVERES"
# COHOST=1: the stock tree boot! slurps by its :root-prefixed path (cohost-boot.sh's jar fallback: the .clj sources of
# the clojure / spec jars). Prefixed names only: unprefixed clojure/*.clj would send RT.load down the source path.
CRES=""
if [ "${COHOST:-0}" = 1 ]; then CRES="$W/cres"; rm -rf "$CRES"; mkdir -p "$CRES/cohost-res/clojure-1.12.0"
  for j in $(echo "$CLJ:$SPEC" | tr ':' ' '); do (cd "$CRES/cohost-res/clojure-1.12.0" && unzip -o -q "$j" 'clojure/*.clj' 2>/dev/null); done
  RESLIST="$RESLIST $(cd "$CRES" && find cohost-res -type f -name '*.clj' | sort | tr '\n' ' ')"
  say "COHOST: $(find "$CRES" -type f | wc -l) cohost-res files"; fi
java -cp "$W/genc:$HERE/res:$W/g29:$CLJ${EVECP:+:$EVECP}${CRES:+:$CRES}" spike.GenResources "$W/ressrc" $RESLIST
javac -nowarn -d "$W/res" "$W/ressrc/spike/Resources.java"
javac -nowarn -d "$W/plugin" -cp "$W/fix:$TV:$ASM:$W/table:$W/res" $(find "$TVM/plugin" -name '*.java') 
cp -r "$TVM/plugin/META-INF" "$W/plugin/"
say "4. bridge census (FULL=1: also every Clojure-emitted class in the clojure/spec jars, the c1 contract)"
CENSUS="$W/fx"; [ "${FULL:-1}" = 1 ] && CENSUS="$CENSUS $(echo "$CLJ:$SPEC" | tr ':' ' ')"
[ "${EVEFILL:-0}" = 1 ] && CENSUS="$CENSUS $W/app census:$W/census"
javac -nowarn -d "$W/gen" -cp "$CLJ:$ASM" "$LATE/gen/spike/late/GenBridges.java"
java -Dlate.classlib="$TVCL:$W/stubs" -cp "$W/gen:$CLJ:$ASM:$W/c:$APP" spike.late.GenBridges "$W/gen" - $CENSUS
say "5. late compiler + open-world host pool + mini app"
javac -nowarn -d "$W/gen" -cp "$CLJ" "$LATE/gen/spike/late/GenHosts.java"
java -cp "$W/gen:$CLJ:$W/fx:$W/c:$APP" spike.late.GenHosts "$W/gen" ${POOL:-16} ${NIFACES:-32} "$LATE/shapes.txt" "$W/gen/host-shapes.txt"
mkdir -p "$W/c/spike/late" && cp "$W/gen/spike/late/BridgesX.class" "$W/c/spike/late/"
javac -nowarn -d "$W/c" -cp "$W/c:$W/fix:$W/stubs:$W/res:$APP:$CLJ:$TV" $(find "$LATE/src" -name '*.java') "$W/gen/spike/late/Bridges.java" "$W/gen/spike/late/Hosts.java" "$W/gen"/spike/late/S[0-9]*.java "$W/gen/mini/Fixtures.java" $(find "$HERE/src" -name '*.java') "$TVM/driver/spike/Build.java" 
say "6. TeaVM (fast analysis, ADVANCED, desyncAll)"
OUTLINE_PROP=""; [ -n "${FORK_CP:-}" ] && OUTLINE_PROP="-Dteavm.wasm.outlineOversized=true"   # the fork refuses >64 KiB bodies unless outlined (build.sh OUTLINE=1)
java -Xmx$HEAP -Dspike.desyncAll=true $OUTLINE_PROP ${MINI_JAVA_PROPS:-} -cp "$W/fix:$W/stubs:$W/plugin:$W/table:$W/res:$W/c:$APP:$CLJ${NSROOTS:+:$SPEC}:$TV:$ASM:$JZ" spike.Build mini.Main "$W/out" true 2 > "$W/teavm.log" 2>&1 || { tail -30 "$W/teavm.log"; exit 3; }
grep -E 'BUILD-MS|SEVERE|ERROR' "$W/teavm.log" | head -20
RTJAR=$M2/org/teavm/teavm-core/0.14.1/teavm-core-0.14.1.jar; [ -n "${FORK_CP:-}" ] && RTJAR=$(echo "$FORK_CP" | tr ':' '\n' | grep -E '/fork/core/build/libs/core-[^/]*\.jar$' | head -1)
(cd "$W/out" && unzip -o -q -j "$RTJAR" org/teavm/backend/wasm/wasm-gc-runtime.js)
say "MINI-IMAGE $(stat -c %s "$W/out/classes.wasm") bytes"

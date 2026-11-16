#!/usr/bin/env bash
# Pre-compile a Clojure program to Wasm GC with the owned TeaVM fork
# (multi-bodied/teavm/fork). The compiler classpath is the per-module
# jars from that tree. fix/ is absorbed into those jars and is not
# compiled again here. stubs/ fills JDK gaps, plugin/ rewrites
# Clojure's class-by-name and resource lookups and turns TeaVM's
# coroutine primitives synchronous.
#
# usage: build.sh <work-dir> <main-ns> <out-dir> <source-root>...
# env:   OPT=1|2|3      TeaVM optimisation level (default 2 = ADVANCED)
#        INITS=<file>   namespace __init classes to support; default:
#                       recorded by running the program once on a stock JVM
#        RECORD_ARGS    extra args for that recording run (default: none)
#        PREBUILT=<dir> extra AOT-compiled classes copied into the app
#                       root after step 3 (see step 3b)
#        RESOURCES="a b" class-path resources to compile in
#                       (default clojure/version.properties)
#        HEAP=4g        build JVM heap
#        DESYNC_ALL=1   Stage-1 all-desync baseline arm (default:
#                       the selective keep-set arm — spike.desyncAll
#                       is the arm, read by plugin and driver alike)
#        OUTLINE=1     arm the fork's segment-aware outlining pass
#                       (-Dteavm.wasm.outlineOversized=true) for
#                       oversized synchronous functions
#        FORK_REBUILD=1 rebuild the fork jars before compiling
#        LATE=0        leave out the C2 3a late-module compiler (step 3c)
# needs: java 21 (javac), python3, node, curl
set -eu
WORK=$(mkdir -p "$1" && cd "$1" && pwd); MAIN=$2; OUT=$(mkdir -p "$3" && cd "$3" && pwd); shift 3
SRC_ROOTS=("$@")
# The entry class is named under its MUNGED name (gen-class munges
# hyphens to underscores) wherever it is used below, including by
# callers that pass INITS= and skip the recording run in step 4.
MAIN_CLASS=${MAIN//-/_}
HERE=$(cd "$(dirname "$0")" && pwd)
FORK="$HERE/fork"
OPT=${OPT:-2}; HEAP=${HEAP:-4g}; RESOURCES=${RESOURCES:-clojure/version.properties}
# XSS (optional, e.g. XSS=256m): thread stack for the spike.Build JVM.
# STRICT (pin25, default 1 on this U branch): TeaVM strict mode (-Dteavm.spike.strict=true -> setStrict), so array
#   bounds / null checks throw the JVM's exceptions instead of trapping the Wasm (#62's battery stopped on
#   (aget (to-array [1]) 5)). STRICT=0 restores the non-strict image (J-pins battery builds must not take it).
# Unset = the JVM default, today's exact command line. Programmes whose
# call graph is deep enough overflow AsyncMethodFinder's DFS at the
# default stack (measured on route2.body, 2026-11-13: StackOverflowError
# in org.teavm.model.util.AsyncMethodFinder.add); the knob exists for
# those, set by the calling driver, one variable per number.
XSS_ARG=""; [ -n "${XSS:-}" ] && XSS_ARG="-Xss$XSS"
STRICT_PROP=""; [ "${STRICT:-1}" = 1 ] && STRICT_PROP="-Dteavm.spike.strict=true"
J="env -u JAVA_TOOL_OPTIONS java"; JC="env -u JAVA_TOOL_OPTIONS javac -nowarn -encoding UTF-8"
say() { echo "[build $(date +%H:%M:%S)] $*"; }

fetch() {
  local url=$1 dest=$2
  if [ ! -f "$dest" ]; then
    say "fetching $(basename "$dest")"
    # Maven Central throttles bursts from venue egress (ember #7/#9/#10:
    # 429 on the 2nd GET within ~1 s). Space GETs and back off on failure.
    local i
    for i in 1 2 3 4 5; do
      sleep 2
      curl -fsSL -o "$dest.part" "$url" && mv "$dest.part" "$dest" && return 0
      rm -f "$dest.part"
      [ "$i" = 5 ] && break
      say "fetch $(basename "$dest") failed (try $i); backing off $((i*30))s"
      sleep $((i*30))
    done
    return 1
  fi
}

# 1. Clojure and ASM (the generator). TeaVM itself comes from the fork.
if [ ! -f "$WORK/lib/.done" ]; then
  mkdir -p "$WORK/lib"
  fetch https://repo1.maven.org/maven2/org/clojure/clojure/1.12.0/clojure-1.12.0.jar "$WORK/lib/clojure-1.12.0.jar"
  fetch https://repo1.maven.org/maven2/org/clojure/spec.alpha/0.5.238/spec.alpha-0.5.238.jar "$WORK/lib/spec.alpha-0.5.238.jar"
  fetch https://repo1.maven.org/maven2/org/clojure/core.specs.alpha/0.4.74/core.specs.alpha-0.4.74.jar "$WORK/lib/core.specs.alpha-0.4.74.jar"
  fetch https://repo1.maven.org/maven2/org/ow2/asm/asm/9.8/asm-9.8.jar "$WORK/lib/asm-9.8.jar"
  touch "$WORK/lib/.done"
fi
# jzlib is on the TeaVM CP below (step 6); fetch it outside the .done guard so
# existing lib dirs pick it up too.
fetch https://repo1.maven.org/maven2/com/jcraft/jzlib/1.1.3/jzlib-1.1.3.jar "$WORK/lib/jzlib-1.1.3.jar"
L="$WORK/lib"
CLJ="$L/clojure-1.12.0.jar:$L/spec.alpha-0.5.238.jar:$L/core.specs.alpha-0.4.74.jar"

# 1b. fork module jars (per-module, not the CLI shadow jar)
if [ "${FORK_REBUILD:-}" = 1 ] || [ ! -f "$FORK/core/build/libs/core-0.14.1-c1.jar" ]; then
  say "building fork jars"
  # relocateJar is the jar the classpath loads. :jar writes *-original.jar
  # and leaves the relocated jar stale.
  (cd "$FORK" && ./gradlew \
      :core:relocateJar :classlib:relocateJar :platform:relocateJar :tools:core:relocateJar \
      :jso:apis:relocateJar :jso:impl:relocateJar :jso:core:relocateJar \
      :metaprogramming:api:relocateJar :metaprogramming:impl:relocateJar :interop:core:relocateJar \
      :relocated:libs:hppc:relocateJar :relocated:libs:asm:relocateJar \
      :relocated:libs:asm-commons:relocateJar :relocated:libs:asm-tree:relocateJar \
      :relocated:libs:asm-util:relocateJar :relocated:libs:asm-analysis:relocateJar \
      :relocated:libs:rhino:relocateJar :relocated:libs:commons-io:relocateJar \
      -Pteavm.localNodeJS=true --no-daemon)
fi
FORK_CP=$("$HERE/fork-classpath.sh" "$FORK")

# 2. the stubs, the driver and the generators. fix/ is already in the fork jars.
say "compiling stubs, driver, generators"
rm -rf "$WORK/c" && mkdir -p "$WORK/c"/{stubs,driver,gen,plugin,table,res,app}
$JC -d "$WORK/c/stubs" -cp "$FORK_CP" $(find "$HERE/stubs" -name '*.java' -not -path '*/org/xml/*')
# org.xml.sax lives on the classpath under its real JDK names
# (stubs/org/xml/**): no teavm.properties mapping covers org.*, and
# ordinary classpath inclusion works there. Compiled in legacy mode:
# JPMS otherwise refuses sources in java.xml-module packages.
$JC -nowarn --release 8 -d "$WORK/c/stubs" -cp "$FORK_CP" $(find "$HERE/stubs/org/xml" -name '*.java')
# TeaVM classpath mapping rules (javax T-stubs -> javax.*): TeaVM reads
# META-INF/teavm.properties from classpath roots; the classlib jar's
# file maps only org.teavm.classlib.java, so ours replicates it and
# adds the javax mapping (see stubs/META-INF/teavm.properties).
mkdir -p "$WORK/c/stubs/META-INF"
cp "$HERE/stubs/META-INF/teavm.properties" "$WORK/c/stubs/META-INF/teavm.properties"
$JC -d "$WORK/c/driver" -cp "$FORK_CP" $(find "$HERE/driver" -name '*.java')
$JC -d "$WORK/c/gen" -cp "$L/asm-9.8.jar" $(find "$HERE/gen" -name '*.java')

# 3. the program, AOT-compiled with direct linking
say "AOT-compiling $MAIN"
SRC_CP=$(IFS=:; echo "${SRC_ROOTS[*]}")
# A split image (LATE_PARTS) compiles its program WITHOUT direct linking: the classes that leave the core become
# late modules, and a late module reaches another class's fn through its Var, as code the in-image compiler emits
# at run time does. Direct-linked, they call invokeStatic on classes of the core (clojure.core$first) and of other
# parts, for which the core exports no bridge (measured: 2,850 of 3,870 excluded classes refused that way).
APP_DIRECT=true; [ "${LATE_PARTS:-0}" != 0 ] && APP_DIRECT=false
$J -Dclojure.compiler.direct-linking=$APP_DIRECT -Dclojure.spec.skip-macros=true -cp "$SRC_CP:$WORK/c/app:$CLJ" clojure.main \
  -e "(binding [*compile-path* \"$WORK/c/app\"] (compile '$MAIN))"

# 3b. extra prebuilt classes (env PREBUILT=<dir>): classes AOT-compiled
# elsewhere (e.g. a test suite compiled namespace-by-namespace, for a
# main that loads them by name at runtime) copied into the app root, so
# the INITS recording run, the NsTable scan and the TeaVM classpath all
# see them.
if [ -n "${PREBUILT:-}" ]; then
  say "copying prebuilt classes from $PREBUILT"
  cp -r "$PREBUILT"/. "$WORK/c/app/"
fi

# 3c. C2 3a late-module path (lane-m/teavm-u-repl): the in-image compiler
# that turns DynamicClassLoader.defineClass bytes into late-linked Wasm GC
# modules (late/src), plus its base contract: one exported bridge per base
# member that Clojure-emitted classes reference (census over the app root and
# the clojure/spec jars), filtered to what the fork classlib + stubs supply.
# LATE=0 skips it (the pre-U image: defineClass stays the StubPlugin thrower).
# Runs too when LATE_PARTS is set (a split image: Coverage / LateCompiler need spike.late.Bridges, and the core must
# export the contract the late parts import).
if [ "${LATE:-1}" = 1 ] || [ "${LATE_PARTS:-0}" != 0 ]; then
  say "late compiler + bridge census"
  LATE_CLASSLIB=$(echo "$FORK_CP" | tr ':' '\n' | grep -E 'classlib/build/libs/classlib-[^/]*\.jar$' | head -1)
  test -n "$LATE_CLASSLIB" || { echo "build.sh: fork classlib jar not found in FORK_CP" >&2; exit 1; }
  rm -rf "$WORK/c/lategen" && mkdir -p "$WORK/c/lategen"
  $JC -d "$WORK/c/lategen" -cp "$CLJ:$L/asm-9.8.jar" "$HERE/late/gen/spike/late/GenBridges.java"
  # pin20: census-only AOT of the namespaces a body loads from source at run time (late/census-ns.txt); never in the app
  rm -rf "$WORK/c/census" && mkdir -p "$WORK/c/census"
  $J -Dclojure.compiler.direct-linking=true -Dclojure.spec.skip-macros=true -Dcensus.dir="$WORK/c/census" -Dcensus.list="$HERE/late/census-ns.txt" \
    -cp "$WORK/c/app:$SRC_CP:$CLJ" clojure.main -e "$(cat "$HERE/late/census-ns.clj")" || { echo "late: census-ns AOT failed"; exit 1; }
  $J -Dlate.classlib="$LATE_CLASSLIB:$WORK/c/stubs" -cp "$WORK/c/lategen:$L/asm-9.8.jar:$WORK/c/app:$CLJ:$FORK_CP" \
    spike.late.GenBridges "$WORK/c/lategen" - "$WORK/c/app" $(echo "$CLJ" | tr ':' ' ') "census:$WORK/c/census"
  # open world (C2 G2.4): the host pool run-time deftype / reify / defrecord classes rebadge
  # (one shape per exact base-interface set in late/shapes.txt) and the run-time interface pool
  $JC -d "$WORK/c/lategen" -cp "$CLJ" "$HERE/late/gen/spike/late/GenHosts.java"
  $J -cp "$WORK/c/lategen:$WORK/c/app:$CLJ" spike.late.GenHosts "$WORK/c/lategen" "${LATE_POOL:-$([ "${LATE_PARTS:-0}" != 0 ] && echo 128 || echo 32)}" "${LATE_IFACES:-64}" "$HERE/late/shapes.txt" "$WORK/c/lategen/host-shapes.txt"
  # BridgesX: bytecode bridges (ASM) for base types Java source cannot name (default package, shadowed package)
  mkdir -p "$WORK/c/app/spike/late" && cp "$WORK/c/lategen/spike/late/BridgesX.class" "$WORK/c/app/spike/late/"
  $JC -d "$WORK/c/app" -cp "$WORK/c/stubs:$WORK/c/app:$CLJ:$FORK_CP" \
    $(find "$HERE/late/src" -name '*.java') "$WORK/c/lategen/spike/late/Bridges.java" \
    "$WORK/c/lategen/spike/late/Hosts.java" "$WORK/c/lategen"/spike/late/S[0-9]*.java
fi

# 4. which namespaces the program loads
if [ -z "${INITS:-}" ]; then
  say "recording loaded namespaces (one run on a stock JVM)"
  # The recording run invokes the main as a JVM class, so the namespace
  # name must be munged the way gen-class munges it (hyphens -> 
  # underscores). Unmunged, a hyphenated main (basecompare.journal-roundtrip)
  # dies ClassNotFoundException, the || true below swallows it, and the
  # grep records ZERO namespaces -- TeaVM then analyzes against an
  # empty class-by-name table and NPEs in EntryPointTransformation
  # (BASE-10, base-compare v9; hyphenless mains shim/domain recorded 18/71).
  # shellcheck disable=SC2086
  $J -verbose:class -cp "$WORK/c/app:$CLJ" "$MAIN_CLASS" ${RECORD_ARGS:-} > "$WORK/verbose.log" 2>&1 || true
  grep -oE "\] [a-zA-Z][A-Za-z0-9_.\$]*__init " "$WORK/verbose.log" | awk '{print $2}' | sort -u > "$WORK/inits.txt"
  INITS="$WORK/inits.txt"
  # An empty recording is never legitimate for a gen-class main: fail
  # here, named, instead of one build later inside TeaVM analysis.
  if [ ! -s "$INITS" ]; then
    say "BUILD-INCOMPLETE: recording loaded 0 namespaces for $MAIN (see $WORK/verbose.log tail)"
    tail -5 "$WORK/verbose.log"
    exit 4
  fi
fi
say "namespaces: $(wc -l < "$INITS")"

# 5. the class-by-name table and the compiled-in resources, then the plugin
# R1 pre-step (2026-11-13): the fork classlib jar is a GenNsTable root
# so every JDK class answers to its name (SIS-1 falsifier, CRC32 arm):
# the roots ARE the class-by-name universe. Extracted from FORK_CP; the
# guard stops the build here rather than tabling a partial universe.
FORK_CLASSLIB=$(echo "$FORK_CP" | tr ':' '\n' | grep -E 'classlib/build/libs/classlib-[^/]*\.jar$' | head -1)
test -n "$FORK_CLASSLIB" || { echo "build.sh: fork classlib jar not found in FORK_CP" >&2; exit 1; }
$J -cp "$WORK/c/gen:$L/asm-9.8.jar" spike.GenNsTable "$WORK/c/table" "$INITS" "$WORK/c/app" "$WORK/c/stubs" "$FORK_CLASSLIB" $(echo "$CLJ" | tr ':' ' ')
mkdir -p "$WORK/ressrc"
$J -cp "$WORK/c/gen:$CLJ:$SRC_CP" spike.GenResources "$WORK/ressrc" $RESOURCES
$JC -d "$WORK/c/res" "$WORK/ressrc/spike/Resources.java"
$JC -d "$WORK/c/plugin" -cp "$FORK_CP:$L/asm-9.8.jar:$WORK/c/table:$WORK/c/res" $(find "$HERE/plugin" -name '*.java')
cp -r "$HERE/plugin/META-INF" "$WORK/c/plugin/"

# 6. TeaVM: fast (class-hierarchy) analysis, the requested level, names kept
say "TeaVM build (OPT=$OPT)"
CP="$WORK/c/driver:$WORK/c/stubs:$WORK/c/plugin:$WORK/c/table:$WORK/c/res:$WORK/c/app:$CLJ:$FORK_CP:$L/asm-9.8.jar:$L/jzlib-1.1.3.jar"
rm -rf "$OUT" && mkdir -p "$OUT"
REGION_PROP=""
if [ -n "${REGION_PAGES:-}" ]; then REGION_PROP="-Dteavm.wasm.regionMemory=$REGION_PAGES"; fi
OBF_PROP=""
if [ "${OBFUSCATE:-}" = 1 ]; then OBF_PROP="-Dteavm.spike.obfuscate=true"; fi
DESYNC_PROP=""
if [ "${DESYNC_ALL:-}" = 1 ]; then DESYNC_PROP="-Dspike.desyncAll=true"; fi
OUTLINE_PROP=""
if [ "${OUTLINE:-}" = 1 ]; then OUTLINE_PROP="-Dteavm.wasm.outlineOversized=true"; fi
EXCLUDE_PROP=""
# When LATE_PARTS=K, the core must drop those application classes (bodies
# move to K late modules). If the caller did not pass LATE_EXCLUDE, build
# it from LATE_AOT_CLASSES (default $WORK/c/app), keeping the entry class
# and its inners in the core so main stays reachable.
if [ "${LATE_PARTS:-0}" != 0 ] && [ -z "${LATE_EXCLUDE:-}" ]; then
  CLS=${LATE_AOT_CLASSES:-$WORK/c/app}
  mkdir -p "$OUT"
  LATE_EXCLUDE=$WORK/late-exclude.txt
  : > "$LATE_EXCLUDE"
  if [ -d "$CLS" ]; then
    find "$CLS" -name '*.class' | while read -r f; do
      rel=${f#"$CLS"/}
      rel=${rel%.class}
      name=${rel//\//.}
      case "$name" in
        "$MAIN_CLASS"|"$MAIN_CLASS"\$*|"$MAIN_CLASS"__*) continue ;;
        # Late runtime + bridge census must stay in the core; parts import "b".
        spike.late.*) continue ;;
      esac
      printf '%s\n' "$name"
    done > "$LATE_EXCLUDE"
  fi
  say "LATE_EXCLUDE generated $(wc -l < "$LATE_EXCLUDE") classes from $CLS (kept $MAIN_CLASS)"
fi
# A class leaves the core only if the late compiler takes it. The candidates are compiled here, before the core is
# emitted (acceptance needs the bridge census and the host shapes, not the core), and every class it refuses stays in
# the core; a class that named a refused one is refused on the next round (no bridge reaches a core class the census
# never saw), so the rounds repeat until nothing is refused. Measured on base-compare's domain image, round 1: 3,829
# of 3,870 taken; the 41 were eve.flat.chunk's proxies (a run-time class cannot extend APersistentMap), what names
# them, and namespace loaders past the host pool (LATE_POOL, below).
if [ "${LATE_PARTS:-0}" != 0 ] && [ -n "${LATE_EXCLUDE:-}" ] && [ -s "$LATE_EXCLUDE" ] && [ -z "${LATE_EXCLUDE_ASIS:-}" ]; then
  CLS=${LATE_AOT_CLASSES:-$WORK/c/app}
  COVC=$WORK/c/covcheck; rm -rf "$COVC" && mkdir -p "$COVC"
  $JC --release 21 -d "$COVC" "$HERE/late/preflight/src/org/teavm/classlib/java/lang/TLateOverlay.java"
  $JC --release 21 -cp "$COVC:$WORK/c/app:$WORK/c/stubs:$CLJ:$FORK_CP" -d "$COVC" "$HERE"/late/src/spike/late/*.java "$HERE/late/gen/spike/late/Coverage.java"
  for round in 1 2 3 4 5 6 7 8; do
    SET=$WORK/c/covset; rm -rf "$SET" && mkdir -p "$SET"
    while IFS= read -r name; do
      [ -z "$name" ] && continue
      rel=${name//./\/}.class
      [ -f "$CLS/$rel" ] && { mkdir -p "$SET/$(dirname "$rel")"; cp -l "$CLS/$rel" "$SET/$rel" 2>/dev/null || cp "$CLS/$rel" "$SET/$rel"; }
    done < "$LATE_EXCLUDE"
    $J -Xmx2g -Dcov.refused="$WORK/late-refused.txt" -cp "$COVC:$WORK/c/app:$WORK/c/stubs:$CLJ:$FORK_CP" spike.late.Coverage "$SET" | head -1
    R=$(wc -l < "$WORK/late-refused.txt")
    say "LATE_EXCLUDE round $round: $(wc -l < "$LATE_EXCLUDE") candidates, $R refused"
    [ "$R" = 0 ] && break
    grep -vxFf "$WORK/late-refused.txt" "$LATE_EXCLUDE" > "$LATE_EXCLUDE.next" || true
    mv "$LATE_EXCLUDE.next" "$LATE_EXCLUDE"
    [ "$round" = 8 ] && { say "BUILD-INCOMPLETE: LATE_EXCLUDE still refusing after 8 rounds"; exit 3; }
  done
  rm -rf "$SET"
fi
if [ -n "${LATE_EXCLUDE:-}" ]; then EXCLUDE_PROP="-Dspike.late.exclude=$LATE_EXCLUDE"; fi
# The entry class must exist under its MUNGED name (gen-class munges
# hyphens to underscores); a name-form miss here is the base-compare v9/v10
# defect family — fail named at this step, not inside TeaVM analysis.
ENTRY_CLASS_FILE="$WORK/c/app/${MAIN_CLASS//.//}.class"
if [ ! -f "$ENTRY_CLASS_FILE" ]; then
  say "BUILD-INCOMPLETE: entry class $MAIN_CLASS not in app root ($ENTRY_CLASS_FILE missing)"
  exit 4
fi
# DEPS_FIRST=1: measure before building — the same JVM and classpath, stopped when TeaVM's
# dependency analysis ends (spike.depsOnly). Prints DEPS-ONLY classes/methods/instructions and the
# live heap the analysis state holds into the optimizer. DEPS_GATE_MB=<n>: stop (exit 5) when that
# live heap is over n MB, instead of handing a build that cannot fit to the optimizer.
if [ "${DEPS_FIRST:-}" = 1 ]; then
  $J -Xmx$HEAP $XSS_ARG -XX:+UseParallelGC -Dteavm.spike.optWithFast=true -Dspike.depsOnly=true $REGION_PROP $OBF_PROP $DESYNC_PROP $OUTLINE_PROP $STRICT_PROP $EXCLUDE_PROP -cp "$CP" spike.Build "$MAIN_CLASS" "$OUT/deps" true "$OPT" > "$WORK/deps-only.log" 2>&1 && DRC=0 || DRC=$?
  say "deps-only rc=$DRC $(grep -h DEPS-ONLY "$WORK/deps-only.log" || true)"
  LIVE=$(sed -n 's/.*live-mb-after-analysis=\([0-9]*\).*/\1/p' "$WORK/deps-only.log")
  if [ -n "${DEPS_GATE_MB:-}" ] && { [ -z "$LIVE" ] || [ "$LIVE" -gt "$DEPS_GATE_MB" ]; }; then
    say "DEPS-GATE-FAIL live-mb=${LIVE:-none} gate=$DEPS_GATE_MB (see $WORK/deps-only.log)"; tail -20 "$WORK/deps-only.log"; exit 5
  fi
  say "DEPS-GATE-OK live-mb=$LIVE gate=${DEPS_GATE_MB:-none}"
  rm -rf "$OUT/deps"
fi
# CAPTURE=<dir>: GC log of the build JVM, and its main-thread stack + heap summary every 60 s.
CAPTURE_PROP=""
if [ -n "${CAPTURE:-}" ]; then
  mkdir -p "$CAPTURE"; CTAG=$(basename "$OUT")
  CAPTURE_PROP="-Xlog:gc*:file=$CAPTURE/gc-$CTAG.log:uptime,level,tags"
fi
$J -Xmx$HEAP $XSS_ARG -XX:+UseParallelGC -Dteavm.spike.optWithFast=true $CAPTURE_PROP $REGION_PROP $OBF_PROP $DESYNC_PROP $OUTLINE_PROP $STRICT_PROP $EXCLUDE_PROP -cp "$CP" spike.Build "$MAIN_CLASS" "$OUT" true "$OPT" &
BPID=$!
if [ -n "${CAPTURE:-}" ]; then
  JCMD="env -u JAVA_TOOL_OPTIONS jcmd"
  ( while kill -0 $BPID 2>/dev/null; do sleep 60; kill -0 $BPID 2>/dev/null || break
      { echo "=== $(date +%H:%M:%S)"; $JCMD $BPID GC.heap_info 2>&1 | head -12
        $JCMD $BPID Thread.print 2>&1 | awk '/^"main"/{p=1} p&&/^$/{exit} p' | head -40; } >> "$CAPTURE/stacks-$CTAG.log"
    done ) > /dev/null 2>&1 &
  CPID=$!
fi
wait $BPID || { BRC=$?; [ -n "${CPID:-}" ] && kill $CPID 2>/dev/null; say "TeaVM build rc=$BRC"; [ -n "${CAPTURE:-}" ] && tail -45 "$CAPTURE/stacks-$CTAG.log" 2>/dev/null; exit $BRC; }
[ -n "${CPID:-}" ] && { kill $CPID 2>/dev/null || true; }

# 7. the runtime glue the module needs under Node
CORE_JAR=$(echo "$FORK"/core/build/libs/core-*.jar)
(cd "$OUT" && unzip -o -q -j "$CORE_JAR" org/teavm/backend/wasm/wasm-gc-runtime.js)
cp "$HERE/run/run-gc.js" "$OUT/"
# the late host (C2 3a) beside the image, for runners that link late modules
{ [ "${LATE:-1}" = 1 ] || [ "${LATE_PARTS:-0}" != 0 ]; } && cp "$HERE/late/host/late-host.mjs" "$OUT/"
if [ -n "${LATE_EXCLUDE:-}" ] && [ -f "$LATE_EXCLUDE" ]; then cp "$LATE_EXCLUDE" "$OUT/late-exclude.txt"; fi
say "done: $OUT/classes.wasm ($(stat -c %s "$OUT/classes.wasm") bytes); run: node $OUT/run-gc.js $OUT/classes.wasm"
# AOT late partitions (K=LATE_PARTS) from LATE_AOT_CLASSES (default: $WORK/c/app)
if [ "${LATE_PARTS:-0}" != 0 ]; then
  K=$LATE_PARTS; CLS=${LATE_AOT_CLASSES:-$WORK/c/app}
  say "AOT late partitions K=$K from $CLS"
  # contract indices: late-host against the just-emitted core.
  # build.sh runs under set -u; callers (including base-compare.sh before
  # it exported NODE) may not pass NODE in the environment.
  if [ -z "${NODE:-}" ]; then
    NODE=node
    if node --experimental-wasm-exnref -e 1 2>/dev/null; then
      NODE="node --experimental-wasm-exnref"
    fi
  fi
  OBJ_THR=$($NODE "$HERE/late/host/contract-idx.mjs" "$OUT/classes.wasm")
  export OBJ_IDX=${OBJ_THR%% *}; export THR_IDX=${OBJ_THR##* }
  export TEAVM_CP="${TEAVM_CP:-$CP}"
  # Only the excluded classes belong in late modules. Passing all of
  # $WORK/c/app would also late-compile the keep-set (entry, __init,
  # spike.late.Hosts$I* pool) and fight the core.
  AOT_CLS=$OUT/late-aot-classes
  rm -rf "$AOT_CLS" && mkdir -p "$AOT_CLS"
  EXCL=${LATE_EXCLUDE:-$OUT/late-exclude.txt}
  if [ -s "$EXCL" ]; then
    while IFS= read -r name; do
      [ -z "$name" ] && continue
      rel=${name//./\/}.class
      if [ -f "$CLS/$rel" ]; then
        mkdir -p "$AOT_CLS/$(dirname "$rel")"
        cp -l "$CLS/$rel" "$AOT_CLS/$rel" 2>/dev/null || cp "$CLS/$rel" "$AOT_CLS/$rel"
      fi
    done < "$EXCL"
  else
    say "BUILD-INCOMPLETE: LATE_EXCLUDE missing or empty; refusing to AOT all of $CLS"
    exit 3
  fi
  say "AOT late class set: $(find "$AOT_CLS" -name '*.class' | wc -l) files from $EXCL"
  bash "$HERE/late/jobs/aot-partitions.sh" "$OUT/classes.wasm" "$AOT_CLS" "$OUT" "$K" || {
    say "AOT late partitions failed"; exit 3;
  }
fi

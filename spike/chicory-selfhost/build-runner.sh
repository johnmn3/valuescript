#!/usr/bin/env bash
# Build the Chicory/Endive spike runner through the TeaVM sister's own steps
# (docs/chicory-selfhost/SPEC.md D6).
#
#   build-runner.sh <sister-dir> <work-dir> <out-dir> <p.wasm>
#
# <sister-dir>  atom.broker@8023e82ae:multi-bodied/teavm, its fork jars already
#               built (the sister's build.sh step 1b; STATUS.md has the exact
#               gradle line this spike ran).
# <p.wasm>      the contract program (SCOPE §0.4), compiled into the image as
#               a class-path resource with add.wasm (D5). "none": neither (the
#               launcher's build, aot/vs-aot-build, whose image holds one AOT
#               program's .meta via EXTRA_RES; wasm-tools is then not needed).
# env: OPT=1|2|3 (default 2, as build.sh), HEAP (default 4g), MAIN, SRCDIR, PREBUILT
#
# The sister's build.sh steps, minus the Clojure-only ones (3 AOT, 4 INITS
# recording: there is no Clojure in the runner), each marked with its
# build.sh line at 8023e82ae:
#   2  stubs + driver + generators           build.sh:102-115
#   3b app root = runner classes + Endive    build.sh:123-131 (as PREBUILT)
#   5  NsTable, Resources, plugin            build.sh:185-190
#   6  spike.Build over the same CP order    build.sh:194, :238
#   7  wasm-gc-runtime.js + run-gc.js        build.sh:241-243
# needs: java 21 (javac), unzip, curl, sha256sum; wasm-tools for add.wat
set -eu
SIS=$(cd "$1" && pwd); WORK=$(mkdir -p "$2" && cd "$2" && pwd); OUT=$(mkdir -p "$3" && cd "$3" && pwd)
if [ "$4" = none ]; then PWASM=none; else PWASM=$(cd "$(dirname "$4")" && pwd)/$(basename "$4"); fi
HERE=$(cd "$(dirname "$0")" && pwd)
FORK="$SIS/fork"
OPT=${OPT:-2}; HEAP=${HEAP:-4g}
# MAIN / SRCDIR: the entry class and its sources (default: the runner; the
# miniatures in mini/ set them, STATUS.md step 1)
MAIN=${MAIN:-spike.chicory.Runner}; SRCDIR=${SRCDIR:-$HERE/src}
WASM_TOOLS=${WASM_TOOLS:-wasm-tools}
J="env -u JAVA_TOOL_OPTIONS java"; JC="env -u JAVA_TOOL_OPTIONS javac -nowarn -encoding UTF-8"
say() { echo "[runner $(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }

# Maven Central jars, pinned by sha256 (pins.sha256). Endive 1.2.0 is Chicory
# under its current home (Bytecode Alliance; group run.endive). The Chicory
# 1.7.5 pin this spike first measured is commit 17c8c9fdf. Google's Central
# mirror first: Central answers this box's bursts with 429 (STATUS.md); the
# sha256 check below makes the source irrelevant.
L="$WORK/lib"; mkdir -p "$L"
fetch() {
  local path=$1 dest=$L/$(basename "$1") base
  [ -f "$dest" ] && return 0
  for base in https://maven-central.storage-download.googleapis.com/maven2 https://repo1.maven.org/maven2; do
    curl -fsSL -o "$dest.part" "$base/$path" && mv "$dest.part" "$dest" && return 0
    rm -f "$dest.part"
  done
  echo "build-runner.sh: cannot fetch $path" >&2; return 1
}
fetch run/endive/runtime/1.2.0/runtime-1.2.0.jar
fetch run/endive/wasm/1.2.0/wasm-1.2.0.jar
fetch org/ow2/asm/asm/9.8/asm-9.8.jar
fetch com/jcraft/jzlib/1.1.3/jzlib-1.1.3.jar
(cd "$L" && sha256sum -c "$HERE/pins.sha256")
CHICORY="$L/runtime-1.2.0.jar:$L/wasm-1.2.0.jar"

FORK_CP=$("$SIS/fork-classpath.sh" "$FORK")
FORK_CLASSLIB=$(echo "$FORK_CP" | tr ':' '\n' | grep -E 'classlib/build/libs/classlib-[^/]*\.jar$' | head -1)
test -n "$FORK_CLASSLIB" || { echo "build-runner.sh: fork classlib jar not found in FORK_CP" >&2; exit 1; }

# 2. stubs, driver, generators (build.sh:102-115, verbatim), plus the
# spike's sister patches: files at their sister paths under sister-patches/
# (STATUS.md lists them). A stub patch compiles with the sister's stubs/,
# exactly as the same file placed in stubs/ would. SISTER_PATCHES=0 builds
# the sister as pinned (the step-1 kill).
PATCH_STUBS=()
if [ "${SISTER_PATCHES:-1}" = 1 ] && [ -d "$HERE/sister-patches/stubs" ]; then
  mapfile -t PATCH_STUBS < <(find "$HERE/sister-patches/stubs" -name '*.java')
  say "sister patches (stubs): ${#PATCH_STUBS[@]}"
fi
say "compiling stubs, driver, generators"
rm -rf "$WORK/c" && mkdir -p "$WORK/c"/{stubs,driver,gen,plugin,table,res,app}
$JC -d "$WORK/c/stubs" -cp "$FORK_CP" $(find "$SIS/stubs" -name '*.java' -not -path '*/org/xml/*') ${PATCH_STUBS[@]+"${PATCH_STUBS[@]}"}
$JC -nowarn --release 8 -d "$WORK/c/stubs" -cp "$FORK_CP" $(find "$SIS/stubs/org/xml" -name '*.java')
mkdir -p "$WORK/c/stubs/META-INF"
cp "$SIS/stubs/META-INF/teavm.properties" "$WORK/c/stubs/META-INF/teavm.properties"
$JC -d "$WORK/c/driver" -cp "$FORK_CP" $(find "$SIS/driver" -name '*.java')
# driver patches (sister-patches/driver/**): compiled over the sister's driver classes (STATUS.md, native runner)
if [ "${SISTER_PATCHES:-1}" = 1 ] && [ -d "$HERE/sister-patches/driver" ]; then
  $JC -d "$WORK/c/driver" -cp "$FORK_CP" $(find "$HERE/sister-patches/driver" -name '*.java')
fi
$JC -d "$WORK/c/gen" -cp "$L/asm-9.8.jar" $(find "$SIS/gen" -name '*.java')

# 3b. app root: the runner, compiled against Endive, and Endive's classes
# (module-info.class and META-INF are not classes anything reaches; both jars
# carry a root module-info.class, so unpacking both would overwrite one)
say "app root: runner + Endive 1.2.0 classes"
# PREBUILT=<dir>: classes copied into the app root before the sources compile against them (build.sh:123-131's
# PREBUILT): here, a guest module that Endive's build-time compiler turned into JVM bytecode (STATUS.md, speed)
if [ -n "${PREBUILT:-}" ]; then
  say "copying prebuilt classes from $PREBUILT"
  cp -r "$PREBUILT"/. "$WORK/c/app/"
fi
SRCS=()
for d in $SRCDIR; do mapfile -t -O "${#SRCS[@]}" SRCS < <(find "$d" -name '*.java'); done
$JC --release 11 -d "$WORK/c/app" -cp "$CHICORY:$WORK/c/app:$FORK_CP" "${SRCS[@]}"   # FORK_CP: org.teavm.interop for image-only sources
for jar in "$L/runtime-1.2.0.jar" "$L/wasm-1.2.0.jar"; do
  unzip -o -q "$jar" -d "$WORK/c/app" -x 'module-info.class' 'META-INF/*'
done
# Endive patches (endive-patches/<module>/src/main/java/**, files at their Endive 1.2.0 paths): compiled against
# the pinned jars and laid over their classes in the app root, the way the sister's fix/ shadows TeaVM's
# (STATUS.md, speed). ENDIVE_PATCHES=0 builds Endive as released.
if [ "${ENDIVE_PATCHES:-1}" = 1 ] && [ -d "$HERE/endive-patches" ]; then
  rm -rf "$WORK/c/endive-patched" && mkdir -p "$WORK/c/endive-patched"
  mapfile -t EP < <(find "$HERE/endive-patches" -name '*.java')
  $JC --release 11 -d "$WORK/c/endive-patched" -cp "$CHICORY" "${EP[@]}"
  cp -r "$WORK/c/endive-patched"/. "$WORK/c/app/"
  say "endive patches: ${#EP[@]}"
fi
# ENDIVE_IMAGE_PATCHES=1: endive-patches-image/ laid over those (image-only variants, e.g. a MemoryDefaults that
# keeps ByteBufferMemory unreachable so TeaVM can devirtualize Memory)
if [ "${ENDIVE_IMAGE_PATCHES:-}" = 1 ] && [ -d "$HERE/endive-patches-image" ]; then
  rm -rf "$WORK/c/endive-image-patched" && mkdir -p "$WORK/c/endive-image-patched"
  mapfile -t EIP < <(find "$HERE/endive-patches-image" -name '*.java')
  $JC --release 11 -d "$WORK/c/endive-image-patched" -cp "$CHICORY:$WORK/c/endive-patched" "${EIP[@]}"
  cp -r "$WORK/c/endive-image-patched"/. "$WORK/c/app/"
  say "endive image patches: ${#EIP[@]}"
fi

# the two modules the runner loads, as class-path resources (D5)
rm -rf "$WORK/resroot" && mkdir -p "$WORK/resroot"
RES_NAMES=()
if [ "$PWASM" != none ]; then
  "$WASM_TOOLS" parse "$HERE/add.wat" -o "$WORK/resroot/add.wasm"
  cp "$PWASM" "$WORK/resroot/p.wasm"
  RES_NAMES=(add.wasm p.wasm)
fi
# EXTRA_RES="<name>=<path> ...": more modules compiled in under <name> — the :runner door of a build dep's
# materialized output (PROVIDER-SPEC P3; the miniature, P6)
for kv in ${EXTRA_RES:-}; do
  mkdir -p "$WORK/resroot/$(dirname "${kv%%=*}")"
  cp "${kv#*=}" "$WORK/resroot/${kv%%=*}"
  RES_NAMES+=("${kv%%=*}")
done

# 5. class-by-name table (no Clojure namespaces: an empty inits list),
# compiled-in resources, the plugin (build.sh:185-190)
: > "$WORK/inits.txt"
$J -cp "$WORK/c/gen:$L/asm-9.8.jar" spike.GenNsTable "$WORK/c/table" "$WORK/inits.txt" "$WORK/c/app" "$WORK/c/stubs" "$FORK_CLASSLIB"
rm -rf "$WORK/ressrc" && mkdir -p "$WORK/ressrc"
$J -cp "$WORK/c/gen:$WORK/resroot" spike.GenResources "$WORK/ressrc" ${RES_NAMES[@]+"${RES_NAMES[@]}"}
$JC -d "$WORK/c/res" "$WORK/ressrc/spike/Resources.java"
$JC -d "$WORK/c/plugin" -cp "$FORK_CP:$L/asm-9.8.jar:$WORK/c/table:$WORK/c/res" $(find "$SIS/plugin" -name '*.java')
cp -r "$SIS/plugin/META-INF" "$WORK/c/plugin/"

# 6. TeaVM, the sister's driver, the build.sh CP order without $CLJ (build.sh:194, :238)
say "TeaVM build (OPT=$OPT)"
CP="$WORK/c/driver:$WORK/c/stubs:$WORK/c/plugin:$WORK/c/table:$WORK/c/res:$WORK/c/app:$FORK_CP:$L/asm-9.8.jar:$L/jzlib-1.1.3.jar"
rm -rf "$OUT" && mkdir -p "$OUT"
set +e
# the sister's own knobs, as build.sh passes them (build.sh:200-203): OUTLINE=1 arms the fork's outlining of
# functions over its 64 KiB body cap (WasmFunctionBodyLimit); DESYNC_ALL=1 the all-desync arm
KNOBS=()
[ "${OUTLINE:-}" = 1 ] && KNOBS+=(-Dteavm.wasm.outlineOversized=true)
[ "${DESYNC_ALL:-}" = 1 ] && KNOBS+=(-Dspike.desyncAll=true)
# MAX_BODY=<bytes>: the fork's function-body cap, a property since the spike's fork patch
# (sister-patches/fork/.../WasmFunctionBodyLimit.java; default 64 KiB, the wasmtime host's)
[ -n "${MAX_BODY:-}" ] && KNOBS+=(-Dteavm.wasm.maxFunctionBodyBytes="$MAX_BODY")
# BUFFERS_HEAP=1: upstream's linear-memory heap (org.teavm.runtime.heap.Heap), restored by the spike's fork patch
# (sister-patches/fork/.../WasmGCTarget.java); image code may then own linear memory via Address
[ "${BUFFERS_HEAP:-}" = 1 ] && KNOBS+=(-Dteavm.wasm.buffersHeap=true)
# NULLABLE_LOCALS=1: the spike's renderer patch (non-null ref locals declared nullable + ref.as_non_null on get)
[ "${NULLABLE_LOCALS:-}" = 1 ] && KNOBS+=(-Dteavm.wasm.nullableLocals=true)
# INLINE_SMALL=<complexity>: the spike's TeaVM inlining patch (sister-patches/fork/.../DefaultInliningStrategy.java):
# also inline small multiply-used methods of Endive and the spike (INLINE_PREFIXES, default run.endive.,spike.)
[ -n "${INLINE_SMALL:-}" ] && KNOBS+=(-Dteavm.inline.smallMethodMax="$INLINE_SMALL" \
  -Dteavm.inline.smallMethodPrefixes="${INLINE_PREFIXES:-run.endive.,spike.}")
# INLINE_LARGE=1: the same small methods also into callers past TeaVM's per-caller budget (big guest functions)
[ "${INLINE_LARGE:-}" = 1 ] && KNOBS+=(-Dteavm.inline.smallIntoLarge=true)
# INLINE_ALWAYS=<ClassSuffix>.<methodPrefix>,...: methods that always inline whatever their size (the same patch)
[ -n "${INLINE_ALWAYS:-}" ] && KNOBS+=(-Dteavm.inline.always="$INLINE_ALWAYS")
# TARGET=c: the fork's C backend (the driver patch, sister-patches/driver/spike/Build.java): the image is
# $OUT/all.c, built below by $CC into $OUT/runner. C_MIN_HEAP / C_MAX_HEAP: the C runtime's GC heap, MiB.
[ "${TARGET:-}" = c ] && KNOBS+=(-Dspike.target=C -Dspike.c.minHeapMiB="${C_MIN_HEAP:-4}" \
  -Dspike.c.maxHeapMiB="${C_MAX_HEAP:-128}")
$J -Xmx$HEAP -XX:+UseParallelGC -Dteavm.spike.optWithFast=true ${KNOBS[@]+"${KNOBS[@]}"} -cp "$CP" spike.Build "$MAIN" "$OUT" true "$OPT"
rc=$?
set -e
say "spike.Build rc=$rc"
[ "$rc" = 0 ] || exit "$rc"

# 7c. TARGET=c: one C compiler call, no runtime glue (CC, CFLAGS; TeaVM's runtime needs libm and, on Linux, librt).
# C_ONLY=1 stops at the C: the universal artifact (aot/vs-aot-build), compiled per host by the launcher.
if [ "${TARGET:-}" = c ] && [ "${C_ONLY:-}" = 1 ]; then
  say "done: $OUT/all.c ($(du -sh "$OUT" | cut -f1) of C; C_ONLY)"
  exit 0
fi
if [ "${TARGET:-}" = c ]; then
  CC=${CC:-cc}; CFLAGS=${CFLAGS:--O2}
  say "C compile: $CC $CFLAGS all.c ($(du -sh "$OUT" | cut -f1) of C)"
  t0=$(date +%s)
  # shellcheck disable=SC2086
  (cd "$OUT" && $CC $CFLAGS -o runner all.c -lm -lrt -pthread)
  say "done: $OUT/runner ($(stat -c %s "$OUT/runner") bytes, cc $(( $(date +%s) - t0 )) s); run: $OUT/runner add"
  exit 0
fi
# 7. the runtime glue (build.sh:241-243)
CORE_JAR=$(echo "$FORK"/core/build/libs/core-*.jar)
(cd "$OUT" && unzip -o -q -j "$CORE_JAR" org/teavm/backend/wasm/wasm-gc-runtime.js)
cp "$SIS/run/run-gc.js" "$OUT/"
say "done: $OUT/classes.wasm ($(stat -c %s "$OUT/classes.wasm") bytes); run: node $OUT/run-gc.js $OUT/classes.wasm add"

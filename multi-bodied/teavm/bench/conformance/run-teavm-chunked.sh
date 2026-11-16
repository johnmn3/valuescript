#!/usr/bin/env bash
# TeaVM body seat, CHUNKED: one TeaVM build + Node run per namespace group,
# mirroring run-jvm-chunked.sh so the two pass lists are directly diffable.
# Per chunk NN: the chunk's test namespaces are AOT-compiled on the JVM
# into a prebuilt dir (namespaces that fail to compile there are skipped
# with a PRECOMPILE-SKIP line — they LOADFAIL on the body just as on the
# JVM), build.sh compiles conformance.mainNN (dynamic design: it calls
# conformance.runner/run! over the chunk list; run! requires each
# namespace at runtime inside try/catch) with PREBUILT=<that dir>, then
# the wasm runs under Node via run-gc.js.
#
# usage: run-teavm-chunked.sh <suite-repo-root> <build-work-dir> <out-dir> [chunk numbers...]
# env:   HEAP (build JVM heap, default 2500m — build.sh's 10g default
#        exceeds this shared ~6 GB box), OPT (TeaVM opt level, default 2)
set -u
export PATH=/home/hatch/workspace/teavm-work/conformance/tools/jdk-21.0.13+9/bin:/home/hatch/.local/bin:$PATH
HERE=$(cd "$(dirname "$0")" && pwd)
TEAVM_DIR=$(cd "$HERE/../.." && pwd)
REPO=$1; BUILDWORK=$2; OUTDIR=$3; shift 3
SUITE="$REPO/test"
M2=/home/hatch/m2repo/org/clojure
mkdir -p "$OUTDIR" "$OUTDIR/tmp"
# Source roots for the AOT compile: suite tests, conformance sources
# (runner + per-chunk mains), the javac'd test/java helper classes, and
# the suite's dep jars as classpath roots (test.check et al. ship .clj).
SRC_ROOTS=("$SUITE" "$HERE/src" "/home/hatch/workspace/teavm-work/conformance/chunks-jvm2/test-java"
  "$M2/test.check/1.1.1/test.check-1.1.1.jar"
  "$M2/test.generative/1.1.0/test.generative-1.1.0.jar"
  "$M2/data.generators/1.1.0/data.generators-1.1.0.jar")
cd "$REPO"
if [ $# -eq 0 ]; then set -- 01 02 03 04 05 06 07; fi
for n in "$@"; do
  OUT="$OUTDIR/chunk-$n.out.txt"; BLOG="$OUTDIR/chunk-$n.build.log"; TOUT="$OUTDIR/teavm-chunk-$n"
  PREBUILT="$OUTDIR/prebuilt-$n"; PLOG="$OUTDIR/chunk-$n.precompile.log"
  echo "=== teavm chunk-$n precompile start $(TZ=America/New_York date '+%F %T %Z') load=$(cut -d' ' -f1 /proc/loadavg) ==="
  T0=$(date +%s)
  rm -rf "$PREBUILT" && mkdir -p "$PREBUILT"
  TESTJAVA=/home/hatch/workspace/teavm-work/conformance/chunks-jvm2/test-java
  [ -d "$TESTJAVA" ] && cp -r "$TESTJAVA"/. "$PREBUILT"/
  PCP="$SUITE:$TESTJAVA:$HERE/src"
  for j in clojure/1.12.0/clojure-1.12.0.jar spec.alpha/0.5.238/spec.alpha-0.5.238.jar \
           core.specs.alpha/0.4.74/core.specs.alpha-0.4.74.jar \
           test.check/1.1.1/test.check-1.1.1.jar \
           test.generative/1.1.0/test.generative-1.1.0.jar \
           data.generators/1.1.0/data.generators-1.1.0.jar; do
    PCP="$PCP:$M2/$j"
  done
  NSLIST=$(paste -sd' ' "$HERE/chunk-$n-namespaces.txt")
  timeout 900 java -Xmx1g -Djava.io.tmpdir="$OUTDIR/tmp" \
    -Dclojure.compiler.direct-linking=true -Dclojure.spec.skip-macros=true \
    -cp "$PCP" clojure.main \
    -e "(binding [*compile-path* \"$PREBUILT\"] (doseq [ns-sym '($NSLIST)] (try (compile ns-sym) (catch Throwable e (println \"PRECOMPILE-SKIP\" ns-sym (.getMessage e))))) (shutdown-agents) (System/exit 0))" \
    > "$PLOG" 2>&1
  echo "=== teavm chunk-$n precompile wall=$(( $(date +%s) - T0 ))s classes=$(find "$PREBUILT" -name '*.class' | wc -l) skips=$(grep -c '^PRECOMPILE-SKIP' "$PLOG" || true) ==="
  echo "=== teavm chunk-$n build start $(TZ=America/New_York date '+%F %T %Z') load=$(cut -d' ' -f1 /proc/loadavg) ==="
  T0=$(date +%s)
  PREBUILT="$PREBUILT" HEAP=${HEAP:-2500m} bash "$TEAVM_DIR/build.sh" "$BUILDWORK" "conformance.main$n" "$TOUT" "${SRC_ROOTS[@]}" > "$BLOG" 2>&1
  EC=$?
  echo "=== teavm chunk-$n build exit=$EC wall=$(( $(date +%s) - T0 ))s ==="
  if [ $EC -ne 0 ]; then echo "BUILDFAIL chunk-$n exit=$EC (see chunk-$n.build.log)" > "$OUT"; continue; fi
  echo "=== teavm chunk-$n run start $(TZ=America/New_York date '+%F %T %Z') ==="
  T0=$(date +%s)
  timeout 1200 node "$TOUT/run-gc.js" "$TOUT/classes.wasm" > "$OUT" 2> "$OUT.err"
  EC=$?
  echo "=== teavm chunk-$n run exit=$EC wall=$(( $(date +%s) - T0 ))s conform=$(grep -c '^CONFORM ' "$OUT") loadfail=$(grep -c '^LOADFAIL' "$OUT") ==="
done
echo "ALL TEAVM CHUNKS DONE $(TZ=America/New_York date '+%F %T %Z')"

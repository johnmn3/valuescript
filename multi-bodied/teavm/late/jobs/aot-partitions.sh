#!/usr/bin/env bash
# AOT-late-compile application classes into K wasm-gc modules against a core image.
# Usage: bash aot-partitions.sh CORE.wasm CLASSES_DIR OUT_DIR [K]
# Env: JAVA_HOME, CLJ (clojure jar), TEAVM_CP (must include spike.late.Bridges
#      and this tree's compiled late classes), OBJ_IDX, THR_IDX (contract of CORE;
#      default: read via late-host if not set — pass them when known).
set -euo pipefail
CORE=$1; CLASSES=$2; OUT=$3; K=${4:-4}
HERE=$(cd "$(dirname "$0")" && pwd)
LATE=$(cd "$HERE/.." && pwd)
JAVA=${JAVA_HOME:+$JAVA_HOME/bin/java}
JAVA=${JAVA:-java}
JAVAC=${JAVA_HOME:+$JAVA_HOME/bin/javac}
JAVAC=${JAVAC:-javac}
CLJ=${CLJ:-$HOME/.m2/repository/org/clojure/clojure/1.12.0/clojure-1.12.0.jar}
NODE=${NODE:-/usr/bin/node}
if [ -z "${OBJ_IDX:-}" ] || [ -z "${THR_IDX:-}" ]; then
  OT=$("$NODE" "$LATE/host/contract-idx.mjs" "$CORE")
  OBJ_IDX=${OBJ_IDX:-${OT%% *}}
  THR_IDX=${THR_IDX:-${OT##* }}
fi
mkdir -p "$OUT/classes" "$OUT/blobs" "$OUT"
# compile LateCompiler + Coverage if needed
CP_SRC="$OUT/classes"
if [ ! -f "$CP_SRC/spike/late/Coverage.class" ] || [ ! -f "$CP_SRC/spike/late/LateCompiler.class" ]; then
  [ -n "${TEAVM_CP:-}" ] || { echo "aot-partitions: set TEAVM_CP to a classpath that contains spike.late.Bridges"; exit 2; }
  "$JAVAC" --release 21 -cp "$TEAVM_CP:$CLJ" -d "$CP_SRC" \
    "$LATE/src/spike/late/"*.java "$LATE/gen/spike/late/Coverage.java"
fi
# The late compiler runs here on the JVM: TLateOverlay's image natives (cloneLateFn, per-fn Class objects) have no
# JVM body ('UnsatisfiedLinkError: TLateOverlay.cloneLateFn()', 3,567 of 3,870 classes), so the preflight's JVM
# stand-in is compiled ahead of the fork classlib on this run's classpath, as late/preflight/preflight.sh does.
"$JAVAC" --release 21 -nowarn -d "$CP_SRC" "$LATE/preflight/src/org/teavm/classlib/java/lang/TLateOverlay.java"
"$JAVA" -Xmx512m -Dcov.objIdx="$OBJ_IDX" -Dcov.thrIdx="$THR_IDX" -Dcov.dump="$OUT/blobs" \
  -cp "$CP_SRC:${TEAVM_CP:-}:$CLJ" spike.late.Coverage "$CLASSES"
NODE=${NODE:-/usr/bin/node}
# NODE may carry a flag (node --experimental-wasm-exnref): it is a command line, not a path
$NODE "$LATE/host/assemble-parts.mjs" "$CORE" "$OUT/blobs" "$OUT" "$K" "$CLASSES"
echo "AOT-PARTITIONS k=$K out=$OUT"

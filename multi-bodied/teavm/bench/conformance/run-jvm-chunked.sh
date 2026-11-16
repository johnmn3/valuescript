#!/usr/bin/env bash
# JVM reference seat, CHUNKED: one JVM process per namespace group
# (chunk-NN-namespaces.txt, ~12 ns), heap capped at -Xmx1g, so a shared
# ~6 GB box cannot OOM-kill the whole reference run (the monolith died
# exit=137 at 873 s after 74/82 ns). Per-chunk pass lists are banked
# individually and concatenated for the final jvm-pass-list.txt.
#
# Invocation discipline (the chunk-02..04 bug): namespace names are passed
# as PLAIN arguments (word-split from the chunk file). Quoting them as
# '(quote clojure...)' forms makes every namespace a spurious LOADFAIL.
#
# cwd is the suite repo root so relative-path tests (e.g.
# clojure.test-clojure.sequences test-iteration reading readme.txt)
# resolve the same way upstream's own runner resolves them.
#
# usage: run-jvm-chunked.sh <suite-repo-root> <chunks-dir> <out-dir> [chunk numbers...]
set -u
export PATH=/home/hatch/.local/bin:$PATH
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$1; CHUNKS=$2; OUTDIR=$3; shift 3
# Classpath root is test/ itself: ns clojure.test-clojure.agents lives at
# test/clojure/test_clojure/agents.clj. (test/clojure as root finds nothing.)
SUITE="$REPO/test"
mkdir -p "$OUTDIR" "$OUTDIR/tmp"
M2=/home/hatch/m2repo/org/clojure
# $OUTDIR/test-java = javac'd test/java helpers (upstream's build compiles
# them onto the test classpath; without them genclass / generated-adapters /
# java-interop / param-tags / reflect LOADFAIL on the JVM too).
CP="$SUITE:$OUTDIR/test-java:$HERE/src"
for j in clojure/1.12.0/clojure-1.12.0.jar spec.alpha/0.5.238/spec.alpha-0.5.238.jar \
         core.specs.alpha/0.4.74/core.specs.alpha-0.4.74.jar \
         test.check/1.1.1/test.check-1.1.1.jar \
         test.generative/1.1.0/test.generative-1.1.0.jar \
         data.generators/1.1.0/data.generators-1.1.0.jar; do
  CP="$CP:$M2/$j"
done
cd "$REPO"
if [ $# -eq 0 ]; then set -- 01 02 03 04 05 06 07; fi
for n in "$@"; do
  OUT="$OUTDIR/chunk-$n.out.txt"
  echo "=== chunk-$n start $(TZ=America/New_York date '+%F %T %Z') load=$(cut -d' ' -f1 /proc/loadavg) ==="
  T0=$(date +%s)
  # shellcheck disable=SC2046
  java -Xmx1g -Djava.io.tmpdir="$OUTDIR/tmp" -cp "$CP" clojure.main -m conformance.runner \
    $(cat "$CHUNKS/chunk-$n-namespaces.txt") > "$OUT" 2> "$OUT.err"
  EC=$?
  echo "=== chunk-$n exit=$EC wall=$(( $(date +%s) - T0 ))s conform=$(grep -c '^CONFORM ' "$OUT") loadfail=$(grep -c '^LOADFAIL' "$OUT") ==="
done
echo "ALL CHUNKS DONE $(TZ=America/New_York date '+%F %T %Z')"

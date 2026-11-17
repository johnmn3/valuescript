#!/usr/bin/env bash
# JVM reference seat: run conformance.runner over Clojure 1.12.0's own test
# namespaces on stock HotSpot, one JVM process for the whole list.
# usage: run-jvm.sh <suite-test-root> <out-file> [ns ...]
#   with no explicit ns list, all namespaces from gen_ns_list.py are used.
set -u
export PATH=/home/hatch/.local/bin:$PATH
HERE=$(cd "$(dirname "$0")" && pwd)
SUITE=$1; OUT=$2; shift 2
M2=/home/hatch/m2repo/org/clojure
CP="$SUITE:$HERE/src"
for j in clojure/1.12.0/clojure-1.12.0.jar spec.alpha/0.5.238/spec.alpha-0.5.238.jar \
         core.specs.alpha/0.4.74/core.specs.alpha-0.4.74.jar \
         test.check/1.1.1/test.check-1.1.1.jar \
         test.generative/1.1.0/test.generative-1.1.0.jar \
         data.generators/1.1.0/data.generators-1.1.0.jar; do
  CP="$CP:$M2/$j"
done
if [ $# -eq 0 ]; then
  set -- $(python3 "$HERE/gen_ns_list.py" "$SUITE")
fi
echo "namespaces: $#" >&2
T0=$(date +%s)
java -cp "$CP" clojure.main -m conformance.runner "$@" > "$OUT" 2>"$OUT.err"
EC=$?
echo "exit=$EC wall: $(( $(date +%s) - T0 )) s" >&2

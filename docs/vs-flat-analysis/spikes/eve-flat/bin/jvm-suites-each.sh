#!/usr/bin/env bash
# jvm-suites-each.sh <eve-tree> [ns...] — the flat suites on the JVM, ONE JVM PER NAMESPACE (a heap domain a test
# leaves behind cannot starve the next namespace), each bounded at 10 minutes.
set -uo pipefail
tree="$1"; shift
cd "$tree" || exit 1
if [ -f .EXPORTED-FROM ]; then echo "## tree export: $(cat .EXPORTED-FROM)"; else
echo "## tree $(git rev-parse HEAD) $(git rev-parse --abbrev-ref HEAD) dirty=$(git status --porcelain | wc -l)"; git status --porcelain | head -20; fi
echo "## java: $(java -version 2>&1 | grep -v JAVA_TOOL_OPTIONS | head -1)"
CP="$(clojure -A:jvm-test -Spath 2>/dev/null)"
NSES=("$@")
if [ ${#NSES[@]} -eq 0 ]; then NSES=(eve.flat.chunk-test eve.flat.check-test eve.flat.io-test eve.flat.column-test eve.flat.container-test
  eve.flat.contract-test eve.flat.requirements-test eve.flat.sister-test eve.flat.proto-types-test eve.flat.own-type-delivery-test
  eve.flat.list-test eve.flat.dataset-batch-test eve.flat.tally-count-test eve.flat.stream-test eve.flat.build-test eve.flat.image-test
  eve.flat.place-test eve.flat.alloc-run-test eve.flat.host-suite-test eve.flat-smoke-test eve.flat.journal-test eve.flat.disk-test
  eve.flat.transfer-test); fi
for n in "${NSES[@]}"; do
  timeout 600 java -Xmx4g --add-opens java.base/java.lang=ALL-UNNAMED --enable-native-access=ALL-UNNAMED -Dio.netty.tryReflectionSetAccessible=true \
    -cp "$CP" clojure.main /tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/eve-flat/bin/flat_suites.clj "$n" 2>&1 | grep -v "JAVA_TOOL_OPTIONS\|^Reflection warning\|^SUITES java\|^SUITES-TOTAL"
  rc=${PIPESTATUS[0]}; [ "$rc" -ne 0 ] && echo "SUITE-JVM-RC $n rc=$rc"
done
echo "EACH-DONE"

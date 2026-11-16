#!/usr/bin/env bash
# jvm-run.sh <eve-tree> <clj-file> [args...]  — run one .clj on the JVM over the tree's :jvm classpath
# (deps.edn :paths = src + hosts.edn :jvm roots) plus test/, as the :jvm-test alias composes it. JVM_OPTS adds java options.
set -uo pipefail
tree="$1"; file="$2"; shift 2
cd "$tree" || exit 1
if [ -f .EXPORTED-FROM ]; then echo "## tree export: $(cat .EXPORTED-FROM)"; else
echo "## tree $(git rev-parse HEAD) $(git rev-parse --abbrev-ref HEAD) dirty=$(git status --porcelain | wc -l)"; git status --porcelain | head -12; fi
echo "## java: $(java -version 2>&1 | grep -v JAVA_TOOL_OPTIONS | head -1)  clojure-cli: $(clojure --version 2>&1 | grep -v JAVA_TOOL | tail -1)  load: $(cut -d' ' -f1-3 /proc/loadavg)"
CP="$(clojure -A:jvm-test -Spath 2>/dev/null)"
exec java ${JVM_OPTS:-} --add-opens java.base/java.lang=ALL-UNNAMED --enable-native-access=ALL-UNNAMED -cp "$CP" clojure.main "$file" "$@"

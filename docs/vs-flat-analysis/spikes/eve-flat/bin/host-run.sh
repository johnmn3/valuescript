#!/usr/bin/env bash
# host-run.sh <host: jolt|bb|jank> <eve-tree> <ns...> — the shared tests on another host, from a given tree, each run
# bounded at 10 minutes. Mirrors bb.edn's test:<host> tasks (roots from the tree's own hosts.edn).
set -uo pipefail
host="$1"; tree="$2"; shift 2
cd "$tree" || exit 1
if [ -f .EXPORTED-FROM ]; then echo "## tree export: $(cat .EXPORTED-FROM)"; else
echo "## tree $(git rev-parse HEAD) dirty=$(git status --porcelain | wc -l)"; fi
case "$host" in
  jolt) echo "## $(jolt --version 2>&1 | head -1)"
        CP="$(bb classpath jolt 2>/dev/null):$PWD/test"
        timeout 600 jolt -Scp "$CP" -m eve.runner.jolt-main test "$@" 2>&1 | tail -60; echo "HOST-RC jolt ${PIPESTATUS[0]}";;
  bb)   echo "## $(bb --version)"
        CP="$(bb classpath bb 2>/dev/null):$PWD/test:$PWD/apps/aegis/test:$PWD/apps/network-atoms/test"
        timeout 600 bb -cp "$CP" -m eve.runner.bb-main test "$@" 2>&1 | tail -60; echo "HOST-RC bb ${PIPESTATUS[0]}";;
  jank) echo "## jank $(jank version 2>&1 | head -1)"
        CP="$(bb classpath jank 2>/dev/null):$PWD/adapters/completion/jank/test:$PWD/adapters/slab-io/test:$PWD/test"
        LC_ALL=en_US.UTF-8 timeout 900 jank --module-path "$CP" run-main eve.runner.jank-main -- test "$@" 2>&1 | tail -60; echo "HOST-RC jank ${PIPESTATUS[0]}";;
  *) echo "unknown host $host"; exit 2;;
esac

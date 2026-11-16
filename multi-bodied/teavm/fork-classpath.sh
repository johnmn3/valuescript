#!/usr/bin/env bash
# Colon-separated classpath of the fork's per-module jars.
# Not the CLI shadow jar: that jar's merged TeaVMPlugin service file
# keeps only JCLPlugin.
# usage: fork-classpath.sh <fork-dir>
set -eu
FORK=$(cd "$1" && pwd)
VER=$(sed -n 's/^teavm.project.version=//p' "$FORK/gradle.properties")
test -n "$VER"
j() { echo "$FORK/$1/build/libs/$2-$VER.jar"; }
paths=(
  "$(j tools/core core)"
  "$(j core core)"
  "$(j classlib classlib)"
  "$(j platform platform)"
  "$(j jso/apis apis)"
  "$(j jso/impl impl)"
  "$(j jso/core core)"
  "$(j metaprogramming/api api)"
  "$(j metaprogramming/impl impl)"
  "$(j interop/core core)"
  "$(j relocated/libs/hppc hppc)"
  "$(j relocated/libs/asm asm)"
  "$(j relocated/libs/asm-commons asm-commons)"
  "$(j relocated/libs/asm-tree asm-tree)"
  "$(j relocated/libs/asm-util asm-util)"
  "$(j relocated/libs/asm-analysis asm-analysis)"
  "$(j relocated/libs/rhino rhino)"
  "$(j relocated/libs/commons-io commons-io)"
)
for p in "${paths[@]}"; do
  if [ ! -f "$p" ]; then
    echo "missing fork jar: $p" >&2
    echo "build them with: (cd $FORK && ./gradlew :core:jar :classlib:jar :platform:jar :tools:core:jar :jso:apis:jar :jso:impl:jar :jso:core:jar :metaprogramming:api:jar :metaprogramming:impl:jar :interop:core:jar -Pteavm.localNodeJS=true --no-daemon)" >&2
    exit 1
  fi
done
IFS=:
echo "${paths[*]}"

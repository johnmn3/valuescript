#!/usr/bin/env bash
# Compile Hello with the fork (module jars, no -p — the form M21 measured)
# and run it on Node. The line is longer than 32 bytes so a missing
# JsConsolePrintStream off+=count fix fails the grep.
# The CLI shadow jar is not the classpath: its merged TeaVMPlugin service
# file keeps only JCLPlugin (measured). Module jars keep each service entry.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
FORK=$(cd "$HERE/../fork" && pwd)
EXPECT="c1-fork-ok 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
cd "$FORK"
./gradlew :tools:cli:shadowJar \
  :core:relocateJar :classlib:relocateJar :platform:relocateJar :tools:core:relocateJar \
  :jso:apis:relocateJar :jso:impl:relocateJar :jso:core:relocateJar \
  :metaprogramming:api:relocateJar :metaprogramming:impl:relocateJar :interop:core:relocateJar \
  -Pteavm.localNodeJS=true --no-daemon
CLI=$(find "$HOME/.gradle/caches/modules-2/files-2.1/commons-cli/commons-cli/1.10.0" -name 'commons-cli-1.10.0.jar' | head -1)
test -n "$CLI"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
javac -d "$WORK/classes" "$HERE/hello/Hello.java"
CP="$CLI"
CP="$CP:$FORK/tools/cli/build/classes/java/main"
CP="$CP:$FORK/tools/core/build/libs/core-0.14.1-c1.jar"
CP="$CP:$FORK/core/build/libs/core-0.14.1-c1.jar"
CP="$CP:$FORK/classlib/build/libs/classlib-0.14.1-c1.jar"
CP="$CP:$FORK/platform/build/libs/platform-0.14.1-c1.jar"
CP="$CP:$FORK/jso/apis/build/libs/apis-0.14.1-c1.jar"
CP="$CP:$FORK/jso/impl/build/libs/impl-0.14.1-c1.jar"
CP="$CP:$FORK/jso/core/build/libs/core-0.14.1-c1.jar"
CP="$CP:$FORK/metaprogramming/api/build/libs/api-0.14.1-c1.jar"
CP="$CP:$FORK/metaprogramming/impl/build/libs/impl-0.14.1-c1.jar"
CP="$CP:$FORK/interop/core/build/libs/core-0.14.1-c1.jar"
CP="$CP:$FORK/relocated/libs/hppc/build/libs/hppc-0.14.1-c1.jar"
CP="$CP:$FORK/relocated/libs/asm/build/libs/asm-0.14.1-c1.jar"
CP="$CP:$FORK/relocated/libs/asm-commons/build/libs/asm-commons-0.14.1-c1.jar"
CP="$CP:$FORK/relocated/libs/asm-tree/build/libs/asm-tree-0.14.1-c1.jar"
CP="$CP:$FORK/relocated/libs/asm-util/build/libs/asm-util-0.14.1-c1.jar"
CP="$CP:$FORK/relocated/libs/asm-analysis/build/libs/asm-analysis-0.14.1-c1.jar"
CP="$CP:$FORK/relocated/libs/rhino/build/libs/rhino-0.14.1-c1.jar"
CP="$CP:$WORK/classes"
java -cp "$CP" org.teavm.cli.TeaVMRunner -t wasm-gc -d "$WORK/out" -O1 Hello
test -f "$WORK/out/classes.wasm"
unzip -p "$FORK/tools/cli/build/libs/cli-0.14.1-c1-all.jar" org/teavm/backend/wasm/wasm-gc-runtime.js > "$WORK/out/wasm-gc-runtime.js"
cp "$HERE/../run/run-gc.js" "$WORK/out/run-gc.js"
LINE=$(node "$WORK/out/run-gc.js" "$WORK/out/classes.wasm" | head -1)
printf '%s\n' "$LINE"
test "$LINE" = "$EXPECT"
echo "fork-hello OK ($(wc -c < "$WORK/out/classes.wasm") bytes)"

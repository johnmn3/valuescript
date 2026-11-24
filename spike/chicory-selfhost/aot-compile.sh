#!/usr/bin/env bash
# Compile a guest module ahead of time with Endive's build-time compiler (Wasm -> JVM bytecode), for the runner's
# AOT path (STATUS.md, speed). Output: <out>/classes (the machine), <out>/src (the wrapper source to compile with
# the runner), <out>/wasm (the .meta resource).
#   aot-compile.sh <module.wasm> <work> <out> [<class prefix, default spike.aot.VsProgram>]
# The patched Shaded (endive-patches-compiler/) goes first on the compiler's class path: Endive copies Shaded's
# bytecode into every program it generates (Shader reads it as a class-path resource).
set -eu
WASM=$(cd "$(dirname "$1")" && pwd)/$(basename "$1"); WORK=$(mkdir -p "$2" && cd "$2" && pwd)
OUT=$(mkdir -p "$3" && cd "$3" && pwd); PREFIX=${4:-spike.aot.VsProgram}
HERE=$(cd "$(dirname "$0")" && pwd)
J="env -u JAVA_TOOL_OPTIONS java"; JC="env -u JAVA_TOOL_OPTIONS javac -nowarn -encoding UTF-8"
if [ ! -f "$WORK/lib/.done" ]; then
  cat > "$WORK/settings.xml" <<'X'
<settings><mirrors><mirror><id>central-gcs</id><mirrorOf>central</mirrorOf>
<url>https://maven-central.storage-download.googleapis.com/maven2/</url></mirror></mirrors></settings>
X
  cat > "$WORK/pom.xml" <<'X'
<project xmlns="http://maven.apache.org/POM/4.0.0"><modelVersion>4.0.0</modelVersion>
<groupId>spike</groupId><artifactId>aot</artifactId><version>1</version>
<dependencies><dependency><groupId>run.endive</groupId><artifactId>build-time-compiler-cli-experimental</artifactId>
<version>1.2.0</version></dependency></dependencies></project>
X
  (cd "$WORK" && mvn -q -s settings.xml dependency:copy-dependencies -DoutputDirectory=lib)
  touch "$WORK/lib/.done"
fi
CP=$(ls "$WORK"/lib/*.jar | tr '\n' ':')
rm -rf "$WORK/patched" && mkdir -p "$WORK/patched"
mapfile -t PS < <(find "$HERE/endive-patches-compiler" -name '*.java')
$JC --release 11 -d "$WORK/patched" -cp "$CP" "${PS[@]}"
rm -rf "$OUT" && mkdir -p "$OUT/classes" "$OUT/src" "$OUT/wasm"
$J -Xmx4g -cp "$WORK/patched:$CP" run.endive.experimental.compiler.cli.Cli --prefix="$PREFIX" \
  --class-dir="$OUT/classes" --source-dir="$OUT/src" --wasm-dir="$OUT/wasm" "$WASM"
echo "aot-compile: $(find "$OUT/classes" -name '*.class' | wc -l) classes, meta $(find "$OUT/wasm" -type f)"

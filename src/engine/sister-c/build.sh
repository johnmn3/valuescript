#!/usr/bin/env bash
# Build a Java program as the TeaVM sister on VS's native engine: TeaVM 0.14.1's C target (Track B's driver ejt.Build,
# its teavm-patches and the wasi-port runtime) plus this directory's patches (the vs.host bridge client, sockets, the
# event queue's idle wait), then wasi-sdk clang to wasm32-wasip1. The module runs under the native host, which serves
# the bridge: src/engine/aot/out/vs-aot --host <out>.wasm
#   build.sh <Main class> <java source dir> <out.wasm>
# Inputs come from Track B's fixture cache (src/engine/endive-jit-teavm/test/fixtures.vs builds it):
#   EJT_FIXTURE_CACHE (default $HOME/.cache/ejt-track-b): the pinned jars (dl/<sha>), classes-<key>/, wasi-sdk-<key>/
#   EJT_M2 (default $HOME/.m2/repository): a Maven-layout mirror of the pinned jars, as fixtures.vs reads it
#   SISTER_CP: more jars (colon-separated) the program is compiled against and TeaVM reads (seat.sh: the served classes)
set -eu
MAIN=$1; SRC=$(cd "$2" && pwd); OUT=$(cd "$(dirname "$3")" && pwd)/$(basename "$3")
HERE=$(cd "$(dirname "$0")" && pwd); EJT=$(cd "$HERE/../endive-jit-teavm" && pwd)
CACHE=${EJT_FIXTURE_CACHE:-$HOME/.cache/ejt-track-b}
J="env -u JAVA_TOOL_OPTIONS java"; JC="env -u JAVA_TOOL_OPTIONS javac -nowarn -encoding UTF-8"
say() { echo "[sister-c $(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }

TCP=""
while read -r kind name sha ref; do
  [ "$kind" = jar ] && [ "$name" = tcp ] || continue
  f="$CACHE/dl/$sha"; [ -f "$f" ] || f="${EJT_M2:-$HOME/.m2/repository}/$ref"
  [ -f "$f" ] || { echo "build.sh: jar $ref not in $CACHE/dl (run fixtures.vs)" >&2; exit 1; }
  TCP="$TCP:$f"
done < <(grep -v '^#' "$EJT/test/fixtures/pins.txt")
TCP=${TCP#:}
CLS=$(ls -dt "$CACHE"/classes-* 2>/dev/null | head -1); SDK=$(ls -dt "$CACHE"/wasi-sdk-*/wasi-sdk-27.0-x86_64-linux 2>/dev/null | head -1)
[ -d "$CLS/overlay" ] && [ -x "$SDK/bin/clang" ] || { echo "build.sh: no classes-*/ or wasi-sdk-*/ in $CACHE (run fixtures.vs)" >&2; exit 1; }

W=$(mktemp -d "${TMPDIR:-/tmp}/sister-c.XXXXXX")
# SISTER_KEEP=1 keeps the work directory (the generated C) and names it
if [ "${SISTER_KEEP:-}" = 1 ]; then echo "build.sh: keeping $W"; else trap 'rm -rf "$W"' EXIT; fi
say "javac patches + $MAIN"
$JC -d "$W/spatch" -cp "$TCP" $(find "$HERE/patches" -name '*.java')
$JC -d "$W/app" -cp "$W/spatch:$TCP${SISTER_CP:+:$SISTER_CP}" $(find "$SRC" -name '*.java')
say "TeaVM C generation"
$JC -d "$W/driver" -cp "$TCP" "$HERE"/driver/sister/*.java
$J -Xmx3g -cp "$CLS/overlay:$CLS/tpatch-gc:$W/spatch:$CLS/tpatch:$TCP${SISTER_CP:+:$SISTER_CP}:$W/driver:$W/app" sister.Build "$MAIN" "$W/c" 2
cp "$W/c/reachable.txt" "${OUT%.wasm}.reachable.txt"
cp "$HERE/c/vsbridge.h" "$W/c/"
say "clang (wasi-sdk) -> $OUT"
(cd "$W/c" && "$SDK/bin/clang" --target=wasm32-wasip1 -O2 -w -iquote . -D_WASI_EMULATED_MMAN -D_WASI_EMULATED_SIGNAL \
  -D_WASI_EMULATED_PROCESS_CLOCKS -mllvm -wasm-enable-sjlj -mllvm -wasm-use-legacy-eh=false all.c \
  -lwasi-emulated-mman -lwasi-emulated-signal -lwasi-emulated-process-clocks -lsetjmp \
  -Wl,--stack-first -Wl,-z,stack-size=8388608 -Wl,--max-memory=1073741824 -o "$OUT")
say "built $OUT ($(stat -c %s "$OUT") bytes)"

#!/usr/bin/env bash
# Lane T build driver: the route2 sister image (DESYNC_ALL) at the
# LANDED widening pin — tree consumed AS-IS (Final9 supplier + gate
# v3 + stub completions are tracked in the tree at ffa5043f/44ce3c7c;
# Lane G's landing supersedes build-p3.sh's tree-g24 copy arm).
# Build-input wiring retained from build-p3.sh's widened arm (Lane
# G's construction): asm-9.8 on plugin-javac CP + Build runtime CP;
# jzlib on runtime CP only. Lib set pre-seeded from Lane G's
# acceptance lib dir (~/sis1-widen/work-g13/lib).
set -uo pipefail
W="$HOME/lane-t"
T="$W/repo"
MB="$T/multi-bodied"
STAGE="$W/build-landed"
mkdir -p "$STAGE"
say() { echo "[build-landed $(date +%H:%M:%S)] $*"; }
fail() { say "BUILD-LANDED-INCOMPLETE: $*"; exit 4; }

HEAD=$(git -C "$T" rev-parse HEAD); say "HEAD $HEAD"
[ "$HEAD" = "44ce3c7cd4702086463991b72c2464443d52773b" ] || say "WARN: HEAD differs from expected tip 44ce3c7cd4...: $HEAD"
for t in java javac git node python3 curl; do command -v "$t" >/dev/null || fail "tool missing: $t"; done
say "java: $(java -version 2>&1 | head -1); node: $(node --version)"
# preflight: landed inputs present in-tree
grep -q "NAMED_PACKAGES" "$MB/teavm/plugin/spike/OpenReflectionSupplier.java" || fail "landed supplier not in tree"
[ -f "$MB/teavm/stubs/org/teavm/classlib/java/io/TObjectStreamField.java" ] || fail "OSF stub not in tree"
[ -f "$MB/teavm/stubs/org/teavm/classlib/java/io/TInvalidObjectException.java" ] || fail "IOE stub not in tree"
[ -f "$MB/teavm/stubs/org/teavm/classlib/java/nio/file/TProviderMismatchException.java" ] || fail "PME stub not in tree"
say "preflight: landed supplier + 3 stubs present in tree"

if [ ! -f "$MB/teavm/fork/gradle/wrapper/gradle-wrapper.jar" ]; then
  say "restoring fork blobs (fetch-fork-upstream.sh)"
  (cd "$MB/teavm" && bash fetch-fork-upstream.sh) > "$STAGE/fetch-fork.log" 2>&1 \
    || { tail -20 "$STAGE/fetch-fork.log"; fail "fork blobs restore"; }
fi
if [ ! -f "$MB/teavm/fork/core/build/libs/core-0.14.1-c1.jar" ]; then
  say "building fork jars (gradle relocateJar set)"
  (cd "$MB/teavm/fork" && ./gradlew \
      :core:relocateJar :classlib:relocateJar :platform:relocateJar :tools:core:relocateJar \
      :jso:apis:relocateJar :jso:impl:relocateJar :jso:core:relocateJar \
      :metaprogramming:api:relocateJar :metaprogramming:impl:relocateJar :interop:core:relocateJar \
      :relocated:libs:hppc:relocateJar :relocated:libs:asm:relocateJar \
      :relocated:libs:asm-commons:relocateJar :relocated:libs:asm-tree:relocateJar \
      :relocated:libs:asm-util:relocateJar :relocated:libs:asm-analysis:relocateJar \
      :relocated:libs:rhino:relocateJar :relocated:libs:commons-io:relocateJar \
      -Pteavm.localNodeJS=true --no-daemon) > "$STAGE/fork-jars.log" 2>&1 \
    || { tail -20 "$STAGE/fork-jars.log"; fail "fork jars build"; }
fi
FORK_CP=$("$MB/teavm/fork-classpath.sh" "$MB/teavm/fork")
say "fork jars ready"

PRE="$STAGE/pre"
if [ ! -d "$PRE" ]; then
  mkdir -p "$PRE"
  javac -nowarn -d "$PRE" -cp "$FORK_CP" \
    "$MB"/route2-teavm/src/*.java "$MB"/route2-teavm/ladder/*.java \
    > "$STAGE/javac.log" 2>&1 || { tail -20 "$STAGE/javac.log"; fail "javac PRE"; }
fi
say "PRE classes: $(find "$PRE" -name '*.class' | wc -l)"

EVE_ROOT_NS="
src:eve/atom.cljc
adapters/slab-io/protocol/src:eve/slab_io.cljc
adapters/http/java/src:eve/http.clj
adapters/http-server/jdk/src:eve/http_server.clj
adapters/crypto/teavm/src:eve/crypto.clj
adapters/core/clojure/src:eve/host.cljc
adapters/completion/clojure/src:eve/host_completion.cljc
adapters/coll/jvm/src:eve/core.clj
adapters/slab/heap/src:eve/process_slab.cljc
adapters/region/teavm/src:eve/region.clj
adapters/encoding/java/src:eve/encoding.clj
adapters/int32/jvm/src:eve/int32.clj
adapters/codec/byte-array/src:eve/codec.cljc
adapters/process/java/src:eve/process.clj
adapters/thread/jvm/src:eve/thread_host.clj
adapters/types/jvm/src:eve/types.clj
adapters/types/js/src:eve/types_js.cljc
adapters/journal-file/teavm/src:eve/journal_file.clj
"
EVE_ROOTS=""
for pair in $EVE_ROOT_NS; do
  r="${pair%%:*}"; f="${pair#*:}"
  [ -f "$T/eve/$r/$f" ] || fail "eve root source missing: eve/$r/$f"
  EVE_ROOTS="$EVE_ROOTS $T/eve/$r"
done
ROOTS_BODY="$PRE $MB/route2-teavm $MB/route2-teavm/src $MB/src$EVE_ROOTS $MB/route2-teavm/vendor"
say "roots ok"

# build-input wiring (Lane G's construction), applied to the scratch
# clone's build.sh only; pattern-match is a preflight, not a hope.
BS="$MB/teavm/build.sh"
# Each wire applied independently and verified by its EXACT wired
# string (loose greps lie: the GenNsTable line already carries asm).
# Plugin javac CP gains asm:
grep -qF -- '-cp "$FORK_CP:$WORK/c/table:$WORK/c/res"' "$BS" && \
  sed -i 's|-cp "\$FORK_CP:\$WORK/c/table:\$WORK/c/res"|-cp "$FORK_CP:$L/asm-9.8.jar:$WORK/c/table:$WORK/c/res"|' "$BS"
# Build runtime CP (the CP= line) gains asm + jzlib:
grep '^CP=' "$BS" | grep -q "jzlib" || \
  sed -i 's|:\$CLJ:\$FORK_CP"|:$CLJ:$FORK_CP:$L/asm-9.8.jar:$L/jzlib-1.1.3.jar"|' "$BS"
PJ=$(grep -cF -- '-cp "$FORK_CP:$L/asm-9.8.jar:$WORK/c/table:$WORK/c/res"' "$BS"); RT=$(grep '^CP=' "$BS" | grep -c "jzlib-1.1.3")
say "build.sh wiring: plugin-javac asm=$PJ runtime-CP jzlib=$RT"
[ "$PJ" -ge 1 ] && [ "$RT" -ge 1 ] || fail "build.sh wiring did not take (plugin=$PJ runtime=$RT)"

# pre-seed the work lib set (build.sh skips its fetch on .done)
mkdir -p "$STAGE/w-sister/lib"
cp "$HOME/sis1-widen/work-g13/lib/"*.jar "$STAGE/w-sister/lib/" 2>/dev/null
touch "$STAGE/w-sister/lib/.done"
say "lib set: $(ls "$STAGE/w-sister/lib" | tr '\n' ' ')"

if [ -f "$STAGE/out-sister/classes.wasm" ]; then
  say "image exists, skipping build"
else
  say "building sister image (DESYNC_ALL=1 HEAP=10g)"
  PREBUILT="$PRE" HEAP=10g DESYNC_ALL=1 XSS=256m timeout 2700 bash "$MB/teavm/build.sh" \
    "$STAGE/w-sister" route2.body "$STAGE/out-sister" $ROOTS_BODY \
    > "$STAGE/build-sister.log" 2>&1
  echo "build rc=$?" | tee "$STAGE/build-sister.rc"
  [ -f "$STAGE/out-sister/classes.wasm" ] || fail "NO IMAGE (see build-sister.log)"
fi
IMG="$STAGE/out-sister/classes.wasm"
say "image: $(stat -c %s "$IMG") bytes sha256=$(sha256sum "$IMG" | cut -d' ' -f1)"
grep '^ASYNC-CLOSURE' "$STAGE/build-sister.log" 2>/dev/null | sed 's/^/  /'
grep -i 'severe' "$STAGE/build-sister.log" 2>/dev/null | tail -2 | sed 's/^/  /'
say "REFLECT-CENSUS lines: $(grep -c 'REFLECT-CENSUS' "$STAGE/build-sister.log" 2>/dev/null || true)"
grep 'REFLECT-CENSUS' "$STAGE/build-sister.log" 2>/dev/null | grep -E 'ArrayList|CRC32|java.util.UUID|TOTAL' | sed 's/^/  /'
say "BUILD-LANDED DONE"

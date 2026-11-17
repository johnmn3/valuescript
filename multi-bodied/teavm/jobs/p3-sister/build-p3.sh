#!/usr/bin/env bash
# Phase 3 build driver (Lane L): the route2 sister image (DESYNC_ALL,
# the production form per the Phase-2 disposition of the selective
# wall) in one of two supplier arms:
#   narrow   — the tree as banked on lane-m/teavm-c1 (stock spike
#              supplier: java.lang.* + the CLJ_DATA set)
#   widened  — Lane G's named-package supplier + GenNsTable gate +
#              stub completions + jzlib, consumed from Lane G's
#              staging tree (~/sis1-widen/tree-g20) by copy, with
#              sha256 provenance printed; the clone's tracked files
#              are restored by git checkout afterwards. Lane G's
#              own landing supersedes this consumption when it banks.
# Composition is build-sister.sh's (fork jars -> PRE javac ->
# build.sh with ROOTS_BODY), minus the selective arm and PinCheck.
#   build-p3.sh <workdir> <narrow|widened>
set -uo pipefail
W="${1:?workdir}"
ARM="${2:?arm}"
T="$W/repo"
MB="$T/multi-bodied"
STAGE="$W/build-$ARM"
G20="$HOME/sis1-widen/tree-g24"
mkdir -p "$STAGE"
say() { echo "[build-p3 $ARM $(date +%H:%M:%S)] $*"; }
fail() { say "BUILD-P3-INCOMPLETE: $*"; exit 4; }

HEAD=$(git -C "$T" rev-parse HEAD); say "HEAD $HEAD"
for t in java javac git node python3 curl; do command -v "$t" >/dev/null || fail "tool missing: $t"; done
say "java: $(java -version 2>&1 | head -1)"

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

restore_tree() {
  git -C "$T" checkout -- multi-bodied/teavm/plugin/spike/OpenReflectionSupplier.java \
    multi-bodied/teavm/gen/spike/GenNsTable.java multi-bodied/teavm/build.sh 2>/dev/null
  rm -f "$MB/teavm/stubs/org/teavm/classlib/java/io/TInvalidObjectException.java" \
        "$MB/teavm/stubs/org/teavm/classlib/java/io/TObjectStreamField.java"
  rm -rf "$MB/teavm/stubs/org/teavm/classlib/java/nio/file"
}

if [ "$ARM" = widened ]; then
  [ -d "$G20" ] || fail "Lane G staging tree missing: $G20"
  PARTS="${WIDEN_PARTS:-supplier,gate,stubs}"
  say "applying widened inputs from $G20 (parts: $PARTS; provenance):"
  case ",$PARTS," in *,supplier,*) cp "$G20/plugin/spike/OpenReflectionSupplier.java" "$MB/teavm/plugin/spike/OpenReflectionSupplier.java"; say "  supplier sha256=$(sha256sum "$MB/teavm/plugin/spike/OpenReflectionSupplier.java" | cut -d' ' -f1)";; esac
  case ",$PARTS," in *,gate,*) cp "$G20/gen/spike/GenNsTable.java" "$MB/teavm/gen/spike/GenNsTable.java"; say "  gate sha256=$(sha256sum "$MB/teavm/gen/spike/GenNsTable.java" | cut -d' ' -f1)";; esac
  case ",$PARTS," in *,stubs,*)
  cp "$G20/stubs/org/teavm/classlib/java/io/TInvalidObjectException.java" "$MB/teavm/stubs/org/teavm/classlib/java/io/"
  cp "$G20/stubs/org/teavm/classlib/java/io/TObjectStreamField.java" "$MB/teavm/stubs/org/teavm/classlib/java/io/"
  cp -r "$G20/stubs/org/teavm/classlib/java/nio/file" "$MB/teavm/stubs/org/teavm/classlib/java/nio/";; esac
  find "$MB/teavm/stubs/org/teavm/classlib/java/nio/file" -name '*.java' | while read -r f; do
    say "  stub ${f#$MB/teavm/} sha256=$(sha256sum "$f" | cut -d' ' -f1)"
  done
  # Lane G's construction, mirrored exactly: the v11 supplier
  # needs ASM at plugin javac time and at Build runtime; jzlib
  # joins ONLY the runtime CP (never the GenNsTable roots).
  sed -i 's|-cp "\$FORK_CP:\$WORK/c/table:\$WORK/c/res"|-cp "$FORK_CP:$L/asm-9.8.jar:$WORK/c/table:$WORK/c/res"|' "$MB/teavm/build.sh"
  sed -i 's|:\$CLJ:\$FORK_CP"|:$CLJ:$FORK_CP:$L/asm-9.8.jar:$L/jzlib-1.1.3.jar"|' "$MB/teavm/build.sh"
  grep -n 'asm-9.8' "$MB/teavm/build.sh" | sed 's/^/  /'
  trap restore_tree EXIT
  # pre-seed the work lib set (build.sh skips its fetch on .done)
  mkdir -p "$STAGE/w-sister/lib"
  cp "$HOME/e2-p1/build/w-body-desync/lib/"*.jar "$STAGE/w-sister/lib/" 2>/dev/null
  cp "$HOME/sis1-widen/work-g13/lib/jzlib-1.1.3.jar" "$STAGE/w-sister/lib/"
  touch "$STAGE/w-sister/lib/.done"
  say "lib set: $(ls "$STAGE/w-sister/lib" | tr '\n' ' ')"
  HEAPV=10g; TOV=2700
else
  HEAPV=4g; TOV=1800
fi

if [ -f "$STAGE/out-sister/classes.wasm" ]; then
  say "image exists, skipping build"
else
  say "building sister image (DESYNC_ALL=1 HEAP=$HEAPV)"
  PREBUILT="$PRE" HEAP=$HEAPV DESYNC_ALL=1 XSS=256m timeout $TOV bash "$MB/teavm/build.sh" \
    "$STAGE/w-sister" route2.body "$STAGE/out-sister" $ROOTS_BODY \
    > "$STAGE/build-sister.log" 2>&1
  echo "build rc=$?" | tee "$STAGE/build-sister.rc"
  [ -f "$STAGE/out-sister/classes.wasm" ] || fail "NO IMAGE (see build-sister.log)"
fi
IMG="$STAGE/out-sister/classes.wasm"
say "image: $(stat -c %s "$IMG") bytes sha256=$(sha256sum "$IMG" | cut -d' ' -f1)"
grep '^ASYNC-CLOSURE' "$STAGE/build-sister.log" 2>/dev/null | sed 's/^/  /'
grep 'severe' "$STAGE/build-sister.log" 2>/dev/null | tail -1 | sed 's/^/  /'
say "REFLECT-CENSUS lines: $(grep -c 'REFLECT-CENSUS' "$STAGE/build-sister.log" 2>/dev/null || true)"
grep 'REFLECT-CENSUS' "$STAGE/build-sister.log" 2>/dev/null | sed 's/^/  /' | head -40
say "BUILD-P3 DONE arm=$ARM"

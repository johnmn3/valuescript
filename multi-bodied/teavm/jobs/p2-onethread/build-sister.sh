#!/usr/bin/env bash
# Step-4 driver (Lane E2): build the route2 sister image from the
# J clone of lane-m/teavm-c1 in BOTH arms (selective default;
# DESYNC_ALL=1 control), run PinCheck over the selective AOT dir,
# and print the P4 build-contract lines. Composition copied from
# the tree's own jobs/base-ladder.sh (build_mod route2.body):
# fork jars -> PRE javac -> build.sh with ROOTS_BODY. Resumable:
# each stage skips when its output exists.
set -uo pipefail
W="${1:-$HOME/e2-p1}"
T="$W/repo"
MB="$T/multi-bodied"
STAGE="$W/build"
mkdir -p "$STAGE"
say() { echo "[build-sister $(date +%H:%M:%S)] $*"; }
fail() { say "BUILD-SISTER-INCOMPLETE: $*"; exit 4; }

HEAD=$(git -C "$T" rev-parse HEAD); say "HEAD $HEAD"
for t in java javac git node python3 curl; do command -v "$t" >/dev/null || fail "tool missing: $t"; done
say "java: $(java -version 2>&1 | head -1)"

# fork blobs (gitignored upstream binaries)
if [ ! -f "$MB/teavm/fork/gradle/wrapper/gradle-wrapper.jar" ]; then
  say "restoring fork blobs (fetch-fork-upstream.sh)"
  (cd "$MB/teavm" && bash fetch-fork-upstream.sh) > "$STAGE/fetch-fork.log" 2>&1 \
    || { tail -20 "$STAGE/fetch-fork.log"; fail "fork blobs restore"; }
fi
[ -f "$MB/teavm/fork/gradle/wrapper/gradle-wrapper.jar" ] || fail "gradle-wrapper.jar still missing"

# fork jars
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

# PRE: route2 + ladder Java helpers
PRE="$STAGE/pre"
if [ ! -d "$PRE" ]; then
  mkdir -p "$PRE"
  javac -nowarn -d "$PRE" -cp "$FORK_CP" \
    "$MB"/route2-teavm/src/*.java "$MB"/route2-teavm/ladder/*.java \
    > "$STAGE/javac.log" 2>&1 || { tail -20 "$STAGE/javac.log"; fail "javac PRE"; }
fi
say "PRE classes: $(find "$PRE" -name '*.class' | wc -l)"

# eve roots (the ladder's EVE_ROOT_NS set, asserted by namespace file)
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
LADDER_ROOT="$MB/route2-teavm"
ROOTS_BODY="$PRE $LADDER_ROOT $MB/route2-teavm/src $MB/src$EVE_ROOTS $MB/route2-teavm/vendor"
say "roots ok"

build_arm() { # $1 = arm name, $2 = DESYNC_ALL value ("" or 1)
  local name=$1 desync=$2
  if [ -n "${ARM_FILTER:-}" ] && [ "$ARM_FILTER" != "$name" ]; then
    say "arm $name: skipped (ARM_FILTER=$ARM_FILTER)"
    return 0
  fi
  if [ -f "$STAGE/out-$name/classes.wasm" ]; then
    say "arm $name: image exists, skipping build"
  else
    say "arm $name: building (DESYNC_ALL=${desync:-0})"
    PREBUILT="$PRE" HEAP=4g DESYNC_ALL="$desync" XSS="${XSS:-256m}" timeout 1800 bash "$MB/teavm/build.sh" \
      "$STAGE/w-$name" route2.body "$STAGE/out-$name" $ROOTS_BODY \
      > "$STAGE/build-$name.log" 2>&1
    echo "arm $name build rc=$?" | tee "$STAGE/build-$name.rc" | sed 's/^/  /'
    [ -f "$STAGE/out-$name/classes.wasm" ] || say "arm $name: NO IMAGE (build failed; see build-$name.log)"
  fi
  [ -f "$STAGE/out-$name/classes.wasm" ] && say "arm $name image: $(stat -c %s "$STAGE/out-$name/classes.wasm") bytes"
  say "arm $name ASYNC-KEEP lines: $(grep -c '^ASYNC-KEEP' "$STAGE/build-$name.log" 2>/dev/null || true)"
  grep '^ASYNC-KEEP' "$STAGE/build-$name.log" 2>/dev/null | sort -u | sed 's/^/  /'
  grep '^ASYNC-CLOSURE' "$STAGE/build-$name.log" 2>/dev/null | sed 's/^/  /'
  grep 'severe' "$STAGE/build-$name.log" 2>/dev/null | tail -1 | sed 's/^/  /'
}

build_arm body ""
build_arm body-desync 1

# PinCheck over the selective arm's AOT dir (build.sh step 2 already
# compiled gen/ into w-body/c/gen; standalone run, job-c10-m23 step 8 shape)
if [ -f "$STAGE/out-body/classes.wasm" ]; then
  say "PinCheck (selective arm AOT dir)"
  java -cp "$STAGE/w-body/c/gen:$STAGE/w-body/lib/asm-9.8.jar" spike.PinCheck "$STAGE/w-body/c/app" \
    > "$STAGE/pincheck.log" 2>&1
  PCRC=$?
  cat "$STAGE/pincheck.log"
  say "PINCHECK-RC=$PCRC"
  [ "$PCRC" = 0 ] || fail "PinCheck hits on the selective route"
  say "BUILD-SISTER DONE"
else
  say "PinCheck SKIPPED: no selective image"
  fail "selective image missing (see build-body.log severe lines)"
fi

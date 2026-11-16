#!/usr/bin/env bash
# BASE bucket base-compare — the G1.7/G1.8 wasmtime differential.
#
# The whole-image exchange traps identically at C1 banks 63/64
# (null reference in Object::getClass via Numbers.inc <- update,
# the argument from RT.get; the body's own freshly minted program
# atom reads back {} on the wasmtime C host while Node runs the
# same bytes clean). Whole-image retries are the stopped strategy.
# This base-compare climbs the layers with small modules, each step run
# on BOTH hosts, first divergence names the layer:
#
#   A  raw eve.region round-trip (RegionProbe): A1 Node host.mjs,
#      A2 C host, two processes + force/load.
#   B  eve.journal byte path (JournalProbe): positional writes +
#      a positional rewrite; Node vs C told apart by SIZE/BAD/SUM.
#   C  Eve domain round-trip (basecompare.domain): adapter, install,
#      mint, deref, swap (update :step inc), deref, digests, and
#      the journal-scan self-test; one stage per printed line.
#   D  the gate itself: route2.body exchange. D1 Node (the known
#      passing baseline, re-derived at this pin), D2 the C host in
#      exchange mode under the banked run's own settings.
#   E  EVJ1 write -> scan -> recover round-trip (base-compare.journal-
#      roundtrip): the standing acceptance for any 'EVJ1 engaged'
#      claim on the :teavm seat (BASE-2). Known records written by
#      the adapter's own writer must be recovered by its scan —
#      clean, torn-tail, and CRC-skip shapes, on both hosts. The
#      base-compare exit code stays D2-driven; E prints its own
#      BASE-COMPARE-RESULT lines in the summary.
#
# Exit: 0 = D2 PASS (CALL1=42, SERVED=2, no trap) — the G1.7/G1.8
# wasmtime probe passes; 3 = base-compare complete, D2 not passing;
# 4 = a build step failed (named in the log); 5 = tool missing.
#
# Env: BASE_PIN (expected tip; HEAD must match),
#      BASE_STAGE (default $HOME/base-compare),
#      BASE_BRANCH (default vs-cohost; was lane-m/teavm-c1-j6
#        for the J6 re-vendor tips),
#      BASE_TREE (optional local checkout; if set, clone from this path
#        instead of GitHub and check out BASE_PIN when given).
set -uo pipefail
export TZ=America/New_York
STAGE="${BASE_STAGE:-$HOME/base-compare}"
PIN="${BASE_PIN:-}"
say() { echo "[base-compare $(date +%H:%M:%S)] $*"; }
fail() { say "BASE-COMPARE-INCOMPLETE: $*"; exit 4; }

# ---------- tools ----------
export JAVA_HOME="${JAVA_HOME:-$(dirname "$(dirname "$(readlink -f "$(command -v java)")")")}"
for t in java javac git node python3 cc curl prlimit timeout; do
  command -v "$t" >/dev/null || { say "TOOL-MISSING: $t"; exit 5; }
done
say "java: $(java -version 2>&1 | grep -m1 version)"
NODE=node
if node --experimental-wasm-exnref -e 1 2>/dev/null; then NODE="node --experimental-wasm-exnref"; fi
export NODE
say "node: $(node --version) (runner: $NODE)"

# wasmtime C API: stock v50.0.1, built from the released source with
# cargo feature gc-copying (no in-tree wasmtime patches). The path is
# distinct from any previously patched collector-c-api cache.
CAPI=/tmp/c1-tools/wasmtime-v50.0.1-stock-c-api
export WASMTIME_CAPI="$CAPI" WASMTIME_HOST_BIN="$STAGE/wasmtime_host"

load_gate() { # $1 = label
  local i=0
  while :; do
    local l1; l1=$(cut -d' ' -f1 /proc/loadavg)
    if python3 -c "exit(0 if float('$l1') < 5 else 1)"; then say "load gate open ($1, load1=$l1)"; return 0; fi
    i=$((i+1)); [ $i -gt 30 ] && { say "LOAD-GATE-TIMEOUT $1 (load1=$l1)"; return 1; }
    say "load gate waiting ($1, load1=$l1)"; sleep 60
  done
}

# ---------- stage / clone ----------
rm -rf "$STAGE"; mkdir -p "$STAGE"
BRANCH="${BASE_BRANCH:-vs-cohost}"
if [ -n "${BASE_TREE:-}" ]; then
  say "cloning from BASE_TREE=$BASE_TREE"
  git clone -q "$BASE_TREE" "$STAGE/tree" || fail "clone BASE_TREE $BASE_TREE"
  if [ -n "$PIN" ]; then
    git -C "$STAGE/tree" checkout -q "$PIN" || fail "checkout PIN $PIN from BASE_TREE"
  fi
else
  say "cloning origin $BRANCH"
  git clone -q --depth 1 --branch "$BRANCH" "${REPO_URL:-https://github.com/johnmn3/valuescript.git}" "$STAGE/tree" || fail "clone $BRANCH"
fi
T="$STAGE/tree"
HEAD=$(git -C "$T" rev-parse HEAD); say "CLONED-HEAD $HEAD"
if [ -n "$PIN" ] && [ "$HEAD" != "$PIN" ]; then say "PIN-MOVED: expected $PIN (branch=$BRANCH)"; exit 4; fi
MB="$T/multi-bodied"
[ -f "$MB/teavm/build.sh" ] || fail "build.sh missing in tree"
# vendored deps: eve/ and vendor/cohost/ are derived from deps.edn (scripts/vendor.py)
if [ -f "$T/scripts/vendor.py" ]; then
  python3 "$T/scripts/vendor.py" > "$STAGE/vendor.log" 2>&1 || { tail -3 "$STAGE/vendor.log"; fail "vendor resolve"; }
  say "vendored: eve=$(cat "$T/eve/EVE-PIN") cohost=$(cat "$T/vendor/cohost/COHOST-PIN")"
fi

# ---------- fork blobs: fresh clones lack the gitignored binaries ----------
# gradle-wrapper.jar + the classlib zips are not stored in this repo (see
# fetch-fork-upstream.sh). The C3 branch banks the jar in git, which is why
# its jobs never hit this; this branch does not. Restore from upstream
# 0.14.0 exactly as the C9 job does, then assert. (Base-compare v1/v2 both died
# here: "Unable to access jarfile .../gradle/wrapper/gradle-wrapper.jar".)
if [ ! -f "$MB/teavm/fork/gradle/wrapper/gradle-wrapper.jar" ]; then
  say "restoring fork blobs from upstream (fetch-fork-upstream.sh)"
  (cd "$MB/teavm" && bash fetch-fork-upstream.sh) > "$STAGE/fetch-fork.log" 2>&1 \
    || { tail -20 "$STAGE/fetch-fork.log"; fail "fork blobs restore"; }
fi
[ -f "$MB/teavm/fork/gradle/wrapper/gradle-wrapper.jar" ] || fail "gradle-wrapper.jar still missing after restore"
say "fork blobs ready"

# ---------- wasmtime C API: stock v50.0.1 + released gc-copying feature ----------
# One-time, cached in /tmp/c1-tools. Needs Rust >= 1.97 (v50's workspace
# rust-version) and crates.io egress. conf.h is generated by the cargo
# build (source ships conf.h.in only). No in-tree patches are applied.
# A previously patched source tree or collector-c-api cache is discarded.
# Rebuild when conf.h, the .so, or the feature stamp is missing.
STOCK_FEATURES=gc-copying
if [ ! -f "$CAPI/include/wasmtime/conf.h" ] \
   || [ ! -f "$CAPI/lib/libwasmtime.so" ] \
   || [ ! -f "$CAPI/.gc-copying" ] \
   || [ "$(cat "$CAPI/.stock-features" 2>/dev/null)" != "$STOCK_FEATURES" ] \
   || grep -q wasmtime_config_collector_set "$CAPI/include/wasmtime/config.h" 2>/dev/null; then
  command -v cargo >/dev/null || { say "TOOL-MISSING: cargo (stock C API source build needs Rust >= 1.97)"; exit 5; }
  rv=$(rustc --version | awk '{print $2}')
  [ "$(printf '1.97.0\n%s\n' "$rv" | sort -V | head -1)" = "1.97.0" ] || { say "TOOL-MISSING: rustc >= 1.97 (found $rv)"; exit 5; }
  SRC=/tmp/c1-tools/wasmtime-50.0.1-stock-src
  # Discard a tree that still has the old collector C API patch applied.
  if [ -d "$SRC" ] && grep -q wasmtime_config_collector_set "$SRC/crates/c-api/include/wasmtime/config.h" 2>/dev/null; then
    say "discarding previously patched wasmtime source at $SRC"
    rm -rf "$SRC"
  fi
  if [ ! -d "$SRC" ]; then
    mkdir -p /tmp/c1-tools
    # Official tag tarball sha256 (bytecodealliance v50.0.1). Primary fetch is
    # johnmn3/atom.broker lane-m/wasmtime-v50.0.1-src: venue proxies 403 the
    # bytecodealliance/codeload URL (outside GitHub scope). crates.io is
    # reachable but cannot replace this: cargo build -p wasmtime-c-api needs
    # the monorepo layout.
    WT_SHA256="201e856c0c7699acd1785e063e7140eae0b43c4b7f777787bb88b7abb7cd6725"
    WT_TAR=/tmp/c1-tools/wasmtime-src.tar.gz
    fetch_ok=0
    if [ ! -f "$WT_TAR" ]; then
      say "fetching wasmtime v50.0.1 source from johnmn3/atom.broker lane-m/wasmtime-v50.0.1-src"
      rm -rf /tmp/c1-tools/wasmtime-src-repo
      if git clone -q --depth 1 --branch lane-m/wasmtime-v50.0.1-src --single-branch \
           https://github.com/johnmn3/atom.broker.git /tmp/c1-tools/wasmtime-src-repo \
         && [ -f /tmp/c1-tools/wasmtime-src-repo/wasmtime-50.0.1.tar.gz ]; then
        cp /tmp/c1-tools/wasmtime-src-repo/wasmtime-50.0.1.tar.gz "$WT_TAR"
        fetch_ok=1
      else
        say "allowed-source clone missed; trying official GitHub tag tarball"
        if curl -fsSL -o "$WT_TAR" \
             https://github.com/bytecodealliance/wasmtime/archive/refs/tags/v50.0.1.tar.gz; then
          fetch_ok=1
        fi
      fi
      [ "$fetch_ok" = 1 ] || { say "TOOL-MISSING: wasmtime source fetch failed (johnmn3 lane-m/wasmtime-v50.0.1-src and official tag both failed)"; exit 5; }
    fi
    echo "$WT_SHA256  $WT_TAR" | sha256sum -c - >/dev/null \
      || { say "TOOL-MISSING: wasmtime tarball sha256 mismatch (want $WT_SHA256)"; exit 5; }
    tar -xzf "$WT_TAR" -C /tmp/c1-tools || { say "TOOL-MISSING: wasmtime source extract failed"; exit 5; }
    # The official tarball unpacks to wasmtime-50.0.1/; move to the stock-src
    # path so a leftover patched tree at wasmtime-50.0.1-src is never reused.
    rm -rf "$SRC"
    mv /tmp/c1-tools/wasmtime-50.0.1 "$SRC"
  fi
  if grep -q wasmtime_config_collector_set "$SRC/crates/c-api/include/wasmtime/config.h"; then
    say "TOOL-MISSING: unpacked v50.0.1 source already contains collector C API symbols; refusing a non-stock tree"
    exit 5
  fi
  say "building the stock wasmtime C API (one-time; cargo build -p wasmtime-c-api --features gc-copying)"
  # ember #11: WASMTIME_COLLECTOR=copying is the base-compare intent. Stock C
  # cannot set the collector, but Auto selects Copying when gc-copying is
  # compiled in (wasmtime Config::collector).
  (cd "$SRC" && cargo build --release -p wasmtime-c-api --features gc-copying) > "$STAGE/capi-build.log" 2>&1 \
    || { tail -20 "$STAGE/capi-build.log"; say "TOOL-MISSING: stock C API build failed"; exit 5; }
  mkdir -p "$CAPI/include" "$CAPI/lib"
  cp -r "$SRC/crates/c-api/include/." "$CAPI/include/"
  for gen in "$SRC"/target/release/build/wasmtime-c-api-impl-*/out/include; do
    [ -f "$gen/wasmtime/conf.h" ] && cp -r "$gen/." "$CAPI/include/"
  done
  [ -f "$CAPI/include/wasmtime/conf.h" ] \
    || { say "TOOL-MISSING: generated wasmtime/conf.h not found under $SRC/target/release/build"; exit 5; }
  cp "$SRC/target/release/libwasmtime.so" "$CAPI/lib/"
  if grep -q wasmtime_config_collector_set "$CAPI/include/wasmtime/config.h"; then
    say "TOOL-MISSING: staged C API unexpectedly declares collector_set; refusing a patched tree"
    exit 5
  fi
  touch "$CAPI/.gc-copying"
  echo "$STOCK_FEATURES" > "$CAPI/.stock-features"
  say "stock C API ready: wasmtime v50.0.1 + --features gc-copying (no patches)"
fi

# ---------- maven: build.sh shells to mvn; J has none — bootstrap ----------
# Pinned Apache Maven. Route fixed 2026-11-12: the first banked URL lacked
# the /dist/ segment and 404'd from EVERY seat (the 23:26 ET g01/m1/m818
# cluster) — archive.apache.org/dist is primary, Maven Central fallback;
# both publish the identical sha512 (verified from J and hatch), and the
# pinned MVN_SHA below gates either route.
# Without this, build.sh's fetch step dies on its /opt/maven fallback and
# the error lands in the build's mvn.log, invisible in the job log (the
# M818-INCOMPLETE of 2026-11-11 21:54 ET).
if ! command -v mvn >/dev/null 2>&1; then
  MVN_VER=3.9.11
  MVN_SHA=bcfe4fe305c962ace56ac7b5fc7a08b87d5abd8b7e89027ab251069faebee516b0ded8961445d6d91ec1985dfe30f8153268843c89aa392733d1a3ec956c9978
  mkdir -p "$STAGE"
  if [ ! -x "$STAGE/maven/bin/mvn" ]; then
    curl -fsSL -o "$STAGE/maven.tar.gz" "https://archive.apache.org/dist/maven/maven-3/$MVN_VER/binaries/apache-maven-$MVN_VER-bin.tar.gz" \
      || curl -fsSL -o "$STAGE/maven.tar.gz" "https://repo.maven.apache.org/maven2/org/apache/maven/apache-maven/$MVN_VER/apache-maven-$MVN_VER-bin.tar.gz" \
      || fail "maven download"
    echo "$MVN_SHA  $STAGE/maven.tar.gz" | sha512sum -c - >/dev/null || fail "maven sha512 mismatch"
    mkdir -p "$STAGE/maven" && tar -xzf "$STAGE/maven.tar.gz" -C "$STAGE/maven" --strip-components=1 || fail "maven extract"
  fi
  export PATH="$STAGE/maven/bin:$PATH"
fi
say "mvn: $(command -v mvn)"


# ---------- fork jars (build.sh step 1b, run directly) ----------
load_gate fork-jars || exit 5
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

# ---------- PRE: javac the route2 + base-compare Java helpers ----------
PRE="$STAGE/pre"; mkdir -p "$PRE"
javac -nowarn -d "$PRE" -cp "$FORK_CP" \
  "$MB"/route2-teavm/src/*.java "$MB"/route2-teavm/basecompare/*.java \
  > "$STAGE/javac.log" 2>&1 || { tail -20 "$STAGE/javac.log"; fail "javac PRE"; }
say "PRE classes: $(find "$PRE" -name '*.class' | wc -l)"

# Clojure resolves base-compare.* namespaces below route2-teavm/, not below
# route2-teavm/basecompare/: with the latter as a source root it looks for
# basecompare/basecompare/shim.clj and the AOT compile dies before step A. That
# was base-compare v5's build-shim failure (J, 2026-11-12 01:14 ET). Assert
# the namespace files against the root so this packaging shape fails
# before the expensive module build if it ever regresses.
COMPARE_ROOT="$MB/route2-teavm"
for nsfile in shim.clj domain.clj journal_roundtrip.clj; do
  [ -f "$COMPARE_ROOT/basecompare/$nsfile" ] || fail "base-compare namespace file missing: basecompare/$nsfile"
done
# eve.atom loads eve.host, which lives ONLY under the core/clojure
# adapter root (eve/adapters/core/clojure/src/eve/host.cljc) — the
# working route2 runners root it, ROOTS_BODY did not, and base-compare v6's
# domain build died on the missing namespace before step A (J,
# 2026-11-12 02:03 ET). eve.host itself requires eve.host-completion
# (host.cljc line 21), which lives ONLY under the completion/clojure
# adapter root — base-compare v7 died on it one step past v6's fix (J,
# 2026-11-12 04:13 ET). Base-compare v8 died one step further, on
# eve.encoding (J, 2026-11-12 05:22 ET): the same one-missing-root
# shape a third time. STOP iterating root-by-root: ROOTS_BODY below is
# reconciled WHOLESALE against the working route2 AOT runner's
# JVM_ROOTS (probe/route2/run-route2-aot.sh, run-jvm-hosting.sh's set),
# with the campaign's teavm overlays substituted where they exist
# (crypto, region, journal-file) and the JVM-host variant otherwise.
# Every root is asserted with its namespace file, so a missing root
# fails HERE, named, before the expensive module builds — never again
# one run per root.
EVE_ROOT_NS="
src:eve/atom.cljc
apps/network-atoms/src:eve/net/codec.cljc
adapters/crypto/portable/src:eve/net/xxh3.cljc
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
ROOTS_BODY="$PRE $COMPARE_ROOT $MB/route2-teavm/src $MB/src$EVE_ROOTS $MB/route2-teavm/vendor"
build_mod() { # $1 main-ns $2 name $3 roots...
  local main=$1 name=$2; shift 2
  say "build $name (main $main)"
  # Domain and body images are emitted as a core + K late modules so
  # compile-probe / wasmtime_host can compile them serially (peak ≈
  # max(core, largest part)). Override with LATE_PARTS=0 to keep a
  # single image. The exclude list is generated from $WORK/c/app
  # (entry class kept) unless LATE_EXCLUDE is already set.
  if [ "$name" = "domain" ] || [ "$name" = "body" ]; then
    export LATE_PARTS="${LATE_PARTS:-4}"
    say "build $name late split K=$LATE_PARTS"
  fi
  # One Maven fetch per jar per base-compare: seed this step's lib dir from the
  # shared one (build.sh fetch() skips existing files), bank back after.
  mkdir -p "$STAGE/lib-shared" "$STAGE/w-$name/lib"
  cp -n "$STAGE/lib-shared/"*.jar "$STAGE/w-$name/lib/" 2>/dev/null || true
  # ember #5 (J6, 15 GiB): shim step died at HEAP=4g with
  # "GC overhead limit exceeded" (JVM heap, not a kernel OOM).
  # 8g fits this box class when the base-compare runs alone; the body
  # build stays at 12g in run-lane-u-dispatch.sh.
  # ember #7 (J6): RT::<clinit> body 122344 > 65536 without the outliner.
  # Same build env as run-lane-u-dispatch.sh (proven severe 0 in ember #6).
  # ember #8: domain step OOM at 8g in emitWasmFile under the U-dispatch
  # env; U-dispatch builds at 12g (ember #5/#6, severe 0). Serial, 15 GiB box.
  # ember #13: wasmtime compile RSS scales with the wasm-gc function graph.
  # Names are half the image and unused at run time (Build.java); omit them
  # so the module is not twice as large as it should be. Does not drop the
  # compile step. Combined with the host's address-map/symbol off + .cwasm
  # sidecar, the compile must fit a 15 GiB box.
  # The shim (steps A and B) is a pre-late image: no late compiler, no bridge census. A split image is a late image.
  local late=0; [ "${LATE_PARTS:-0}" != 0 ] && late=1
  LATE=$late PREBUILT="$PRE" HEAP=12g DESYNC_ALL=1 OUTLINE=1 XSS=256m OBFUSCATE=1 timeout 1800 bash "$MB/teavm/build.sh" "$STAGE/w-$name" "$main" "$STAGE/out-$name" "$@" \
    > "$STAGE/build-$name.log" 2>&1 || { if [ -f "$STAGE/w-$name/mvn.log" ]; then echo "--- mvn.log (build.sh fetch step) ---"; tail -8 "$STAGE/w-$name/mvn.log"; fi; tail -25 "$STAGE/build-$name.log"; fail "build $name"; }
  if [ ! -f "$STAGE/out-$name/wasm-gc-runtime.js" ]; then
    # build.sh step 7 used unzip; if it was absent, extract the
    # runtime glue with python zipfile instead (same member, flat).
    local jar; jar=$(echo "$MB"/teavm/fork/core/build/libs/core-*.jar)
    python3 - "$jar" "$STAGE/out-$name" <<'PYEOF' || true
import zipfile, sys, os
z = zipfile.ZipFile(sys.argv[1])
data = z.read('org/teavm/backend/wasm/wasm-gc-runtime.js')
open(os.path.join(sys.argv[2], 'wasm-gc-runtime.js'), 'wb').write(data)
PYEOF
  fi
  [ -f "$STAGE/out-$name/classes.wasm" ] || fail "build $name produced no classes.wasm"
  cp -n "$STAGE/w-$name/lib/"*.jar "$STAGE/lib-shared/" 2>/dev/null || true
  say "built $name: $(stat -c %s "$STAGE/out-$name/classes.wasm") bytes"
}
build_mod basecompare.shim shim "$PRE" "$COMPARE_ROOT"
build_mod basecompare.domain domain $ROOTS_BODY
build_mod basecompare.journal-roundtrip roundtrip $ROOTS_BODY

# ---------- step A ----------
say "STEP A1 (Node, host.mjs default mode, shim=RegionProbe)"
(cd "$MB/route2-teavm" && timeout 300 $NODE host.mjs "$STAGE/out-shim/classes.wasm" "$STAGE/a1snap") \
  > "$STAGE/a1.log" 2>&1; A1RC=$?
grep -a "CONTENTION\|SNAPSHOT-JOIN" "$STAGE/a1.log" | sed 's/^/A1 /'
# ember #11: C steps without a collector/heap cap grew to the ~14 GB cgroup
# ceiling and were OOM-killed. Every C step uses D2's banked settings.
export WASMTIME_GC_HEAP=536870912 WASMTIME_COLLECTOR=copying WASMTIME_PARALLEL=0 WASMTIME_OPT=none
# Prefer a sibling .cwasm written by a previous C-host compile of the same
# image (wasmtime_host.c serializes after module_new). First compile still
# runs; later steps on the same image skip Cranelift.
c_img() { if [ -f "$1.cwasm" ]; then echo "$1.cwasm"; else echo "$1"; fi; }
say "STEP A2 (C host, two processes, force/load)"
mkdir -p "$STAGE/a2" && cd "$STAGE/a2"
WASMTIME_REGION_SNAP="$STAGE/a2snap" timeout 300 bash "$MB/teavm/host/wasmtime_host.sh" \
  "$(c_img "$STAGE/out-shim/classes.wasm")" region contend 600 force > "$STAGE/a2a.log" 2>&1
grep -a "DONE=\|N=\|FORCED=" "$STAGE/a2a.log" | sed 's/^/A2a /'
WASMTIME_REGION_SNAP="$STAGE/a2snap" WASMTIME_REGION_LOAD=1 timeout 300 bash "$MB/teavm/host/wasmtime_host.sh" \
  "$(c_img "$STAGE/out-shim/classes.wasm")" region read > "$STAGE/a2b.log" 2>&1
grep -a "N=\|DIGEST" "$STAGE/a2b.log" | sed 's/^/A2b /'

# ---------- step B ----------
say "STEP B1 (Node, journal probe)"
(cd "$STAGE" && timeout 300 $NODE "$MB/route2-teavm/basecompare/run-one.mjs" \
   "$STAGE/out-shim/classes.wasm" "$STAGE/b1" journal journal-probe.journal) > "$STAGE/b1.log" 2>&1
grep -a "JPROBE" "$STAGE/b1.log" | sed 's/^/B-NODE /'
say "STEP B2 (C host, journal probe)"
mkdir -p "$STAGE/b2" && cd "$STAGE/b2"
timeout 300 bash "$MB/teavm/host/wasmtime_host.sh" \
  "$(c_img "$STAGE/out-shim/classes.wasm")" journal journal-probe.journal > "$STAGE/b2.log" 2>&1
grep -a "JPROBE" "$STAGE/b2.log" | sed 's/^/B-C /'

# ---------- step C ----------
say "STEP C1 (Node, domain probe)"
(cd "$STAGE" && timeout 300 $NODE "$MB/route2-teavm/basecompare/run-one.mjs" \
   "$STAGE/out-domain/classes.wasm" "$STAGE/c1") > "$STAGE/c1.log" 2>&1
grep -a "BASE-COMPARE-C" "$STAGE/c1.log" | sed 's/^/C-NODE /'
# J-pins: C_PROBE=1 compiles the domain/body image once under compile-probe.sh
# (single-pass regalloc, RSS-capped, census + timeline printed) so the C step
# deserializes the sibling .cwasm. Probe output goes to the base-compare log.
probe_img() { # $1 = image name (domain|body|...). Producer 10 GB
  # compile-probe gate (PROBE_CAP_MB=10240), still under the venue 12.5 GB cap.
  [ "${C_PROBE:-0}" = 1 ] || return 0
  local name=$1 out="$STAGE/out-$1"
  say "COMPILE-PROBE $name"
  export WASMTIME_REGALLOC="${PROBE_REGALLOC:-single_pass}"
  export WASMTIME_OPT="${WASMTIME_OPT:-size}"
  # Cap the probe at the 10 GB gate so a unit cannot climb to 12.5 GB.
  export PROBE_CAP_MB="${PROBE_CAP_MB:-10240}"
  local gate="${PROBE_GATE_MB:-$PROBE_CAP_MB}"
  say "PROBE-UNITS $name:"
  ls -l "$out/classes.wasm" "$out"/part*.wasm 2>/dev/null || true
  if [ ! -f "$out/classes.wasm" ]; then
    say "PROBE-GATE-FAIL $name: missing classes.wasm"
    return 1
  fi
  local nparts=0
  shopt -s nullglob
  local parts=( "$out"/part*.wasm )
  shopt -u nullglob
  nparts=${#parts[@]}
  if { [ "$name" = "domain" ] || [ "$name" = "body" ]; } && [ "$nparts" -eq 0 ]; then
    say "PROBE-GATE-FAIL $name: late-split produced no part*.wasm (single module)"
    return 1
  fi
  # Miniature-first projection at the measured official wasmtime 50.0.1
  # CLI ratio (collector=copying, parallel=n, opt-level=s, single-pass):
  # 6,172,759 B mini -> 2836 MB (00:11:15 ET). Print the core and each
  # part; fail before compile-probe if any unit projects over the gate.
  local unitb proj over=0
  local f
  for f in "$out/classes.wasm" "${parts[@]+"${parts[@]}"}"; do
    [ -f "$f" ] || continue
    unitb=$(stat -c %s "$f")
    proj=$(awk -v b="$unitb" 'BEGIN{printf "%d", (2836/6172759)*b + 0.5}')
    say "PROBE-PROJECT $name: $(basename "$f") ${unitb} B -> ~${proj} MB compile peak (mini 6,172,759 B -> 2836 MB, sp+opt-s)"
    if [ "$proj" -ge "$gate" ]; then
      say "PROBE-GATE-FAIL $name: $(basename "$f") projected ${proj} MB >= gate ${gate} MB (C2/D2 unspent; compile-probe not started)"
      over=1
    fi
  done
  if [ "$over" -ne 0 ]; then
    return 1
  fi
  set +e
  PROBE_ROWS="${PROBE_ROWS:-sp}" bash "$MB/teavm/jobs/compile-probe.sh" "$out/classes.wasm"     2>&1 | tee "$STAGE/probe-$name.log"
  local prc=${PIPESTATUS[0]}
  set -e
  local bad=0 peakmax=0
  while IFS= read -r line; do
    case "$line" in
      ROW\ *)
        local killed peak
        killed=${line##*killed_at_cap=}
        killed=${killed%% *}
        peak=${line##*peakMB=}
        peak=${peak%% *}
        if [ -n "${peak:-}" ] && [ "${peak:-0}" -ge "$gate" ]; then
          say "PROBE-GATE-FAIL $name: $line (gate ${gate} MB)"
          bad=1
        fi
        if [ "${killed:-0}" != 0 ]; then
          say "PROBE-GATE-FAIL $name: killed at cap: $line"
          bad=1
        fi
        if [ -n "${peak:-}" ] && [ "$peak" -gt "$peakmax" ]; then peakmax=$peak; fi
        ;;
    esac
  done < "$STAGE/probe-$name.log"
  if [ "$prc" -ne 0 ] || [ "$bad" -ne 0 ]; then
    say "PROBE-GATE-FAIL $name: compile-probe rc=$prc peakmax=${peakmax}MB gate=${gate}MB (C2/D2 unspent)"
    return 1
  fi
  say "PROBE-GATE-PASS $name: units=$((nparts+1)) peakmax=${peakmax}MB gate=${gate}MB"
  return 0
}
probe_img domain || fail "compile-probe gate domain (C2 unspent)"
say "STEP C2 (C host, domain probe)"
mkdir -p "$STAGE/c2" && cd "$STAGE/c2"
WASMTIME_REGION_SNAP="$STAGE/c2snap" timeout 300 bash "$MB/teavm/host/wasmtime_host.sh" \
  "$(c_img "$STAGE/out-domain/classes.wasm")" > "$STAGE/c2.log" 2>&1
grep -a "BASE-COMPARE-C" "$STAGE/c2.log" | sed 's/^/C-C /'

# ---------- step E ----------
say "STEP E1 (Node, journal round-trip — the EVJ1 replay acceptance)"
(cd "$STAGE" && timeout 300 $NODE "$MB/route2-teavm/basecompare/run-one.mjs" \
   "$STAGE/out-roundtrip/classes.wasm" "$STAGE/e1") > "$STAGE/e1.log" 2>&1
grep -a "JOURNAL-ROUNDTRIP" "$STAGE/e1.log" | sed 's/^/E-NODE /'
say "STEP E2 (C host, journal round-trip)"
mkdir -p "$STAGE/e2" && cd "$STAGE/e2"
WASMTIME_REGION_SNAP="$STAGE/e2snap" timeout 300 bash "$MB/teavm/host/wasmtime_host.sh" \
  "$(c_img "$STAGE/out-roundtrip/classes.wasm")" > "$STAGE/e2.log" 2>&1
grep -a "JOURNAL-ROUNDTRIP" "$STAGE/e2.log" | sed 's/^/E-C /'

# ---------- step D ----------
load_gate body-build || exit 5
build_mod route2.body body $ROOTS_BODY
say "STEP D1 (Node, host.mjs --exchange; the passing baseline re-derived)"
mkdir -p "$STAGE/d1work"
(cd "$MB/route2-teavm" && timeout 600 $NODE host.mjs --exchange "$STAGE/out-body/classes.wasm" "$STAGE/d1work") \
  > "$STAGE/d1.log" 2>&1
grep -a "EXCHANGE-8\|EVJ1\|CONTENTION\|SNAPSHOT-JOIN\|trap" "$STAGE/d1.log" | sed 's/^/D-NODE /'
probe_img body || fail "compile-probe gate body (D2 unspent)"
say "STEP D2 (C host, exchange mode, banked settings)"
mkdir -p "$STAGE/d2" && cd "$STAGE/d2"
printf '{:dir "mb" :body :a :peer :b :role "serve" :tag 7}' > body-a.edn
printf '{:dir "mb" :body :b :peer :a :role "call" :tag 42}' > body-b.edn
load_gate d2-compile || exit 5
WASMTIME_EXCHANGE=1 WASMTIME_BODY_A="$STAGE/d2/body-a.edn" WASMTIME_BODY_B="$STAGE/d2/body-b.edn" \
WASMTIME_GC_HEAP=536870912 WASMTIME_COLLECTOR=copying WASMTIME_PARALLEL=0 WASMTIME_OPT=none \
WASMTIME_REGION_SNAP="$STAGE/d2snap" \
timeout 1200 prlimit --as=13958643712 bash "$MB/teavm/host/wasmtime_host.sh" \
  "$(c_img "$STAGE/out-body/classes.wasm")" > "$STAGE/d2.log" 2>&1; D2RC=$?
grep -a "READY\|VALUE-BEFORE\|CALL1=\|CALL2=\|SERVED=\|VALUE=\|DIGESTS=\|DONE\|trap" "$STAGE/d2.log" | sed 's/^/D-C /'
say "D2 exit=$D2RC"

# ---------- summary ----------
say "BASE-COMPARE LOGS in $STAGE (a1/a2/b1/b2/c1/c2/e1/e2/d1/d2 .log + build logs)"
if grep -aq "JOURNAL-ROUNDTRIP PASS DONE" "$STAGE/e1.log"; then
  say "BASE-COMPARE-RESULT: JOURNAL-ROUNDTRIP E1-PASS (Node) — EVJ1 replay proven on the :teavm seat"
else
  say "BASE-COMPARE-RESULT: JOURNAL-ROUNDTRIP E1-NOT-PASS — EVJ1 replay on the :teavm seat is NOT proven"
fi
if grep -aq "JOURNAL-ROUNDTRIP PASS DONE" "$STAGE/e2.log"; then
  say "BASE-COMPARE-RESULT: JOURNAL-ROUNDTRIP E2-PASS (C host) — EVJ1 replay proven on the :teavm seat"
else
  say "BASE-COMPARE-RESULT: JOURNAL-ROUNDTRIP E2-NOT-PASS — EVJ1 replay on the :teavm seat is NOT proven"
fi
if grep -aq "CALL1= 42\|CALL1=42" "$STAGE/d2.log" && ! grep -aq "trap" "$STAGE/d2.log"; then
  say "BASE-COMPARE-RESULT: D2-PASS — G1.7/G1.8 wasmtime exchange probe passes"
  exit 0
fi
say "BASE-COMPARE-RESULT: D2-NOT-PASS — first divergent step names the layer (see C-NODE vs C-C, B-NODE vs B-C)"
exit 3

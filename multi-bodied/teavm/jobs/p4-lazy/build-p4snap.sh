#!/usr/bin/env bash
# Lane P, Phase 4 L-3a steps 3-4: build the SNAPSHOT sister image —
# Lane F's cohost-role composition (prebuild AOT + cohost-res
# resources + route2.body) with the emitted snapshot module added as
# the resource cohost/core.clj, plus the L-3a manifest written beside
# the image. The module head requires cohost.run/cohost.cli (the
# emitter writes them unconditionally, for its own host's compile
# order): the prebuild therefore also AOT-compiles those two
# namespaces so the in-body require resolves to classes.
#   build-p4snap.sh <repo> <stage> <snap-src-dir> <stock-resources-dir>
set -uo pipefail
T="${1:?repo}"; S="${2:?stage}"; SNAP="${3:?snap-src}"; STOCK="${4:?stock resources dir}"
MB="$T/multi-bodied"
say() { echo "[build-p4snap $(date +%H:%M:%S)] $*"; }
fail() { say "BUILD-P4SNAP-INCOMPLETE: $*"; exit 4; }
mkdir -p "$S"
HEAD=$(git -C "$T" rev-parse HEAD); say "repo HEAD $HEAD"

# --- stage the resource tree: cohost-res (the stock tree under its
# boot names) + cohost/core.clj (the snapshot module) ---------------
rm -rf "$S/res-src"; mkdir -p "$S/res-src/cohost"
cp -r "$STOCK/cohost/clojure-1.12.0" "$S/res-src/cohost-res-tmp" 2>/dev/null || fail "stock tree copy"
mkdir -p "$S/res-src/cohost-res"; mv "$S/res-src/cohost-res-tmp" "$S/res-src/cohost-res/clojure-1.12.0"
cp "$SNAP/cohost/core.jank" "$S/res-src/cohost/core.clj" || fail "snapshot module copy"
# Dialect step (named, measured): the emitter's core-module header
# unconditionally requires cohost.run + cohost.cli (its own host's
# compile order — jank_snapshot_emit.clj L299-304). On THIS seat
# those requires drag cohost.hosts.jvm into the image, whose load
# path calls java.io.File.toPath — java.nio.file does not exist in
# the fork classlib (build severe 1, at cohost.hosts.jvm jvm.clj:148
# via Util.loadWithClass). The replay itself calls only cohost.boot
# snap-* fns, and the record was taken with run/cli never loaded,
# so the header lines carry nothing the replay needs here. Strip
# exactly those two lines from the staged copy; assert both were
# present (a changed emitter header fails this build by name).
for pat in '(clojure.core/require (quote cohost.run))' '(clojure.core/require (quote cohost.cli))'; do
  grep -qF "$pat" "$S/res-src/cohost/core.clj" || fail "emitter header changed: $pat not found"
  sed -i "\|^$pat\$|d" "$S/res-src/cohost/core.clj"
done
say "snapshot module: run/cli header requires stripped (teavm dialect step)"
say "resources staged: $(find "$S/res-src" -type f | wc -l) files"

# --- manifest (stock + adapter + snapshot hashes; image added
# after the build) ---------------------------------------------------
stock_hash=$(cd "$S/res-src/cohost-res" && find . -type f | sort | xargs sha256sum | sha256sum | cut -d' ' -f1)
adapter_hash=$(sha256sum "$T/multi-bodied/route2-teavm/vendor/cohost/hosts/teavm.clj" | cut -d' ' -f1)
snap_hash=$(sha256sum "$S/res-src/cohost/core.clj" | cut -d' ' -f1)
say "stock=$stock_hash adapter=$adapter_hash snapshot=$snap_hash"

# --- JVM AOT prebuild: boot + battery (Lane F's set; the snapshot
# module's run/cli header is stripped above, so nothing more is
# needed) -----------------------------------------------------------
L="$S/lib"; mkdir -p "$L"
for j in "org/clojure/clojure/1.12.0/clojure-1.12.0.jar" "org/clojure/spec.alpha/0.5.238/spec.alpha-0.5.238.jar" "org/clojure/core.specs.alpha/0.4.74/core.specs.alpha-0.4.74.jar"; do
  [ -f "$L/$(basename "$j")" ] || curl -fsSL -o "$L/$(basename "$j")" "https://repo1.maven.org/maven2/$j" || fail "fetch $j"
done
CLJ="$L/clojure-1.12.0.jar:$L/spec.alpha-0.5.238.jar:$L/core.specs.alpha-0.4.74.jar"
ROOTS="$MB/route2-teavm $MB/route2-teavm/src $MB/src $MB/route2-teavm/vendor"
if [ ! -f "$S/prebuild/.done" ]; then
  mkdir -p "$S/prebuild"
  # No direct-linking here (measured): with it, shim's host-fn
  # load-time bindings to the JVM-seat host's fn classes bake into
  # the prebuilt classes as cohost.hosts.jvm$fn__* class references
  # the image cannot satisfy (severe 110). Lane F's recipe carried
  # the flag at their pin; at this pin the unlinked prebuild is
  # the one whose references stay runtime bindings.
  # The adapter in force during the prebuild is the one whose
  # native surface the compiled dispatch tables describe: shim's
  # host-fn bindings and cohost.rewrite's checked-native dispatch
  # (a single invokeStatic, 156,060 B when generated for the JVM
  # host — over the fork's 65,536 B body limit — vs the teavm
  # adapter's smaller shimmed surface). Require order seats it:
  # cohost.hosts.auto installs the JVM host, cohost.hosts.teavm
  # installs LAST and stays in force (install! is last-wins;
  # auto is already loaded when shim later requires it, so it
  # does not re-install). Measured en route: requiring boot first
  # flips the seat back to :clj — hence this exact order, with
  # the seat asserted in the compiled run's log line below.
  env -u JAVA_TOOL_OPTIONS java -Dclojure.spec.skip-macros=true \
    -cp "$(echo $ROOTS | tr ' ' ':'):$CLJ" clojure.main \
    -e "(require 'cohost.hosts.auto) (require 'cohost.hosts.teavm) (assert (= :teavm (cohost.adapter/host-name))) (binding [*compile-path* \"$S/prebuild\"] (compile 'cohost.boot) (compile 'cohost.battery)) (println \"PREBUILD-SEAT=\" (cohost.adapter/host-name))" \
    > "$S/prebuild.log" 2>&1; echo "prebuild rc=$?" | tee -a "$S/prebuild.log"
  grep -q "rc=0" "$S/prebuild.log" || { tail -15 "$S/prebuild.log"; fail "prebuild"; }
  touch "$S/prebuild/.done"
fi
say "prebuilt inits: $(find "$S/prebuild" -name '*__init.class' | wc -l)"
mkdir -p "$S/pre"; cp -r "$S/prebuild/." "$S/pre/"
# route2's own Java sources (BodyCfg, the Evj1 helper classes):
# build-p3.sh's PRE javac step — build.sh's AOT compile of
# route2.body needs them on the classpath (eve/journal_file.clj
# refers to the Evj1 namespace they provide).
if [ ! -f "$S/prejavac/.done" ]; then
  mkdir -p "$S/prejavac"
  FORK_CP=$("$MB/teavm/fork-classpath.sh" "$MB/teavm/fork")
  javac -nowarn -d "$S/prejavac" -cp "$FORK_CP" \
    "$MB"/route2-teavm/src/*.java "$MB"/route2-teavm/ladder/*.java \
    > "$S/prejavac.log" 2>&1 || { tail -10 "$S/prejavac.log"; fail "prejavac"; }
  touch "$S/prejavac/.done"
fi
cp -r "$S/prejavac/." "$S/pre/"
# Foreign-host classes (measured): the JVM-seat prebuild compiles
# cohost.hosts.auto + cohost.hosts.jvm (shim requires auto; auto's
# :clj arm loads the JVM adapter). Carried into c/app they let the
# analysis resolve the JVM adapter's load path, which calls
# java.io.File.toPath — absent from the fork classlib (severe 1).
# Lane L's proven sister image carries ZERO auto/jvm classes: the
# in-body require of auto cannot resolve a class and the arm stays
# a runtime path never taken (body.clj installs teavm directly).
# Purge the two foreign hosts' classes by name; java + teavm stay.
rm -f "$S/pre"/cohost/hosts/auto*.class "$S/pre"/cohost/hosts/jvm*.class
say "pre dir classes: $(find "$S/pre" -name '*.class' | wc -l); foreign-host classes left: $(find "$S/pre/cohost/hosts" \( -name 'auto*' -o -name 'jvm*' \) | wc -l)"

# INITS: the narrow sister build's recorded set + the prebuilt inits
BASE_W="${BASE_W:-$HOME/p3w/build-narrow/w-sister}"
[ -f "$BASE_W/inits.txt" ] || fail "base inits missing: $BASE_W/inits.txt"
cp "$BASE_W/inits.txt" "$S/inits.txt"
(cd "$S/prebuild" && find . -name '*__init.class' | sed 's|^\./||; s|\.class$||; s|/|.|g') >> "$S/inits.txt"
sort -u "$S/inits.txt" -o "$S/inits.txt"
# The JVM-seat prebuild of cohost.boot also emits the foreign hosts'
# inits (cohost.hosts.auto, cohost.hosts.jvm — the JVM seat loads
# them behind boot's back, the same flip the record script asserts
# against). Rooting them puts the JVM host adapter in the image,
# whose load path calls java.io.File.toPath (absent from the fork
# classlib — build severe 1). Lane L's proven sister image roots
# exactly {cohost.hosts.java, cohost.hosts.teavm}; drop the two
# foreign inits by name.
grep -v -e '^cohost\.hosts\.auto__init$' -e '^cohost\.hosts\.jvm__init$' "$S/inits.txt" > "$S/inits.tmp" && mv "$S/inits.tmp" "$S/inits.txt"
say "inits hosts: $(grep hosts "$S/inits.txt" | tr '\n' ' ')"
say "INITS=$(wc -l < "$S/inits.txt")"

# --- the body build ---------------------------------------------------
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
RES="clojure/version.properties cohost/core.clj $(cd "$S/res-src" && find cohost-res -type f | sort | tr '\n' ' ')"
say "RES-COUNT=$(echo $RES | wc -w)"
cd "$MB/teavm"
INITS="$S/inits.txt" MAIN_CLASS="route2.body" PREBUILT="$S/pre" HEAP=4g XSS=256m DESYNC_ALL=1 RESOURCES="$RES" timeout 2400 \
  bash build.sh "$S/w-body" route2.body "$S/out-body" \
    "$S/pre" $ROOTS $EVE_ROOTS "$S/res-src" \
  > "$S/build-body.log" 2>&1; echo "build rc=$?"
[ -f "$S/out-body/classes.wasm" ] || { tail -20 "$S/build-body.log"; fail "NO IMAGE"; }
IMG="$S/out-body/classes.wasm"
image_hash=$(sha256sum "$IMG" | cut -d' ' -f1)
say "image: $(stat -c %s "$IMG") bytes sha256=$image_hash"
cat > "$S/out-body/manifest.json" <<EOF
{"stock": "sha256:$stock_hash", "adapter": ":teavm", "adapter-source": "sha256:$adapter_hash", "snapshot": "sha256:$snap_hash", "image": "sha256:$image_hash"}
EOF
say "manifest written: $S/out-body/manifest.json"
say "BUILD-P4SNAP DONE"

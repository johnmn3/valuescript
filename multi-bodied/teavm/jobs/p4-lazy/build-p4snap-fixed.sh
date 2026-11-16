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
#
# HEAP is 10g (was 4g at Lane P's pin): with auto/jvm rooted, the
# dependency analysis footprint is the one Lane U measured — its
# builds of this class set run HEAP=10g; at 4g the analysis dies
# with OutOfMemoryError: GC overhead limit exceeded inside
# DependencyAnalyzer (Lane P2 run 2, measured — a sizing fact, not
# a code verdict; Lane D's supplier-widening deaths were the same
# family at larger set sizes).
# P2 COMPOSITION FIX (2026-11-14, Lane P successor; derivation in
# lane-p.md "Lane P successor (P2)" section): the snaprun role died
# at "Could not locate cohost/hosts/auto__init.class" NOT because of
# the old purge line (it deleted nothing — the prebuild emitted no
# hosts classes at all) but because the old prebuild REQUIRED
# cohost.hosts.auto/teavm before compiling: an already-loaded
# namespace is never compiled, so it emits no __init class, and the
# in-body boot's shim->auto require had nothing to locate. The fix:
# the prebuild compiles boot+battery with NOTHING pre-required (the
# compile graph emits the host namespaces itself — the keep-set is
# the prebuild's emitted census, no name-based selection), the
# purge and the init-drop are deleted, a preflight assertion names
# the precondition, the :teavm seat check moves to a separate
# post-compile JVM load, and OUTLINE=1 is armed explicitly.
set -uo pipefail
T="${1:?repo}"; S="${2:?stage}"; SNAP="${3:?snap-src}"; STOCK="${4:?stock resources dir}"
MB="$T/multi-bodied"
say() { echo "[build-p4snap $(date +%H:%M:%S)] $*"; }
fail() { say "BUILD-P4SNAP-INCOMPLETE: $*"; exit 4; }
mkdir -p "$S"
HEAD=$(git -C "$T" rev-parse HEAD); say "repo HEAD $HEAD"

# P2 PREFLIGHT: the prejavac step and build.sh need the fork's
# built jars; a fresh clone has none (gitignored build outputs,
# restored/built per fetch-fork-upstream.sh + gradle). The old
# recipe discovered this mid-run as 42 javac errors — the FORK_CP
# command substitution fails soft under set -u without -e, so
# javac ran with an empty classpath. Check up front, BY NAME.
# Remedy (measured, Lane P2): the relocateJar task set build.sh
# step 1b uses — NOT the task list fork-classpath.sh prints (its
# :jar tasks write *-original.jar and leave the classpath jars
# missing; that printed remedy is stale, flagged in the campaign
# record). build.sh self-heals this too, but prejavac runs first.
"$MB/teavm/fork-classpath.sh" "$MB/teavm/fork" > /dev/null || fail "fork jars missing — build the relocateJar set (build.sh step 1b) in $MB/teavm/fork, then re-run"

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
# build.sh's generation classpath names $WORK/lib/jzlib-1.1.3.jar
# (the widened reflection set's java.util.zip arm rides jzlib;
# Lane G banked the dependency, Lane U's driver fetches the jar —
# build.sh's own fetch list omits it). Stage it beside build.sh's
# lib dir before the build; build.sh's .done check skips only its
# own four fetches, extra files in the dir are untouched.
mkdir -p "$S/w-body/lib"
[ -f "$S/w-body/lib/jzlib-1.1.3.jar" ] || curl -fsSL -o "$S/w-body/lib/jzlib-1.1.3.jar" "https://repo1.maven.org/maven2/com/jcraft/jzlib/1.1.3/jzlib-1.1.3.jar" || fail "fetch jzlib"
ROOTS="$MB/route2-teavm $MB/route2-teavm/src $MB/src $MB/route2-teavm/vendor"
if [ ! -f "$S/prebuild/.done" ]; then
  mkdir -p "$S/prebuild"
  # No direct-linking here (measured): with it, shim's host-fn
  # load-time bindings to the JVM-seat host's fn classes bake into
  # the prebuilt classes as cohost.hosts.jvm$fn__* class references
  # the image cannot satisfy (severe 110). Lane F's recipe carried
  # the flag at their pin; at this pin the unlinked prebuild is
  # the one whose references stay runtime bindings.
  # P2: NOTHING is required before the compiles. The old recipe
  # required cohost.hosts.auto + cohost.hosts.teavm first (to seat
  # :teavm for the compile); a namespace that is already loaded is
  # not re-loaded during compile and therefore emits NO classes —
  # the prebuild produced zero cohost/hosts classes, and the
  # in-body boot died when shim's require of cohost.hosts.auto
  # found no cohost/hosts/auto__init.class to locate (Lane P2
  # derivation, cross-proven on Lane U's composition: plain
  # compile emits 228 hosts classes incl. auto/jvm/teavm/java
  # __init classes). The seat assertion survives as a separate
  # load-only JVM run AFTER the compile (below); it touches no
  # compile-path and cannot suppress emission.
  env -u JAVA_TOOL_OPTIONS java -Dclojure.spec.skip-macros=true \
    -cp "$(echo $ROOTS | tr ' ' ':'):$CLJ" clojure.main \
    -e "(binding [*compile-path* \"$S/prebuild\"] (compile 'cohost.boot) (compile 'cohost.battery)) (println \"PREBUILD-DONE\")" \
    > "$S/prebuild.log" 2>&1; echo "prebuild rc=$?" | tee -a "$S/prebuild.log"
  grep -q "rc=0" "$S/prebuild.log" || { tail -15 "$S/prebuild.log"; fail "prebuild"; }
  # Seat check (load-only, post-compile): the teavm adapter file
  # installs as :teavm when loaded last on this seat's classpath.
  env -u JAVA_TOOL_OPTIONS java -Dclojure.spec.skip-macros=true \
    -cp "$(echo $ROOTS | tr ' ' ':'):$CLJ" clojure.main \
    -e "(require 'cohost.hosts.auto) (require 'cohost.hosts.teavm) (assert (= :teavm (cohost.adapter/host-name))) (println \"PREBUILD-SEAT=\" (cohost.adapter/host-name))" \
    > "$S/seatcheck.log" 2>&1; echo "seatcheck rc=$?" | tee -a "$S/seatcheck.log"
  grep -q "rc=0" "$S/seatcheck.log" || { tail -15 "$S/seatcheck.log"; fail "seatcheck"; }
  touch "$S/prebuild/.done"
fi
say "prebuilt inits: $(find "$S/prebuild" -name '*__init.class' | wc -l)"
say "prebuilt hosts classes: $(find "$S/prebuild/cohost/hosts" -name '*.class' 2>/dev/null | wc -l)"
mkdir -p "$S/pre"; cp -r "$S/prebuild/." "$S/pre/"
# route2's own Java sources (BodyCfg, the Evj1 helper classes):
# build-p3.sh's PRE javac step — build.sh's AOT compile of
# route2.body needs them on the classpath (eve/journal_file.clj
# refers to the Evj1 namespace they provide).
if [ ! -f "$S/prejavac/.done" ]; then
  mkdir -p "$S/prejavac"
  FORK_CP=$("$MB/teavm/fork-classpath.sh" "$MB/teavm/fork") || fail "fork classpath (preflight passed but jars vanished)"
  javac -nowarn -d "$S/prejavac" -cp "$FORK_CP" \
    "$MB"/route2-teavm/src/*.java "$MB"/route2-teavm/ladder/*.java \
    > "$S/prejavac.log" 2>&1 || { tail -10 "$S/prejavac.log"; fail "prejavac"; }
  touch "$S/prejavac/.done"
fi
cp -r "$S/prejavac/." "$S/pre/"
# P2: NO foreign-host purge. The old recipe deleted auto*/jvm*
# classes here against a measured severe 1 (java.io.File.toPath at
# vendor hosts/jvm.clj:148); that call was removed from the vendor
# tree by Lane U's marriage fix (vendor jvm.clj blob 7d33528e: the
# File arm reads through FileInputStream; no toPath/nio remains),
# and Lane U's unpurged build at that blob passed severe 0. In
# this composition the purge in fact deleted nothing (the old
# prebuild emitted no hosts classes — see the prebuild note). The
# class keep-set is the prebuild's emitted census, staged whole.
say "pre dir classes: $(find "$S/pre" -name '*.class' | wc -l); hosts classes staged: $(find "$S/pre/cohost/hosts" -name '*.class' 2>/dev/null | wc -l)"

# INITS: the narrow sister build's recorded set + the prebuilt inits
BASE_W="${BASE_W:-$HOME/p3w/build-narrow/w-sister}"
[ -f "$BASE_W/inits.txt" ] || fail "base inits missing: $BASE_W/inits.txt"
cp "$BASE_W/inits.txt" "$S/inits.txt"
(cd "$S/prebuild" && find . -name '*__init.class' | sed 's|^\./||; s|\.class$||; s|/|.|g') >> "$S/inits.txt"
sort -u "$S/inits.txt" -o "$S/inits.txt"
# P2 PREFLIGHT (was the in-body "Could not locate" death): the
# boot's require chain (boot -> shim -> hosts.auto -> hosts.jvm on
# the :clj arm) must have its __init classes rooted AND staged —
# those two namespaces are emitted by the prebuild or by nothing
# (no source-compile route reaches them: they are in no recorded
# inits set). teavm/java are asserted rooted only: build.sh
# compiles them from the vendor source root, the route every
# proven sister image uses. Assert here, by name, before the
# expensive build — never again at the in-body run.
for ns in cohost.hosts.auto cohost.hosts.jvm; do
  grep -qx "${ns}__init" "$S/inits.txt" || fail "preflight: ${ns}__init missing from inits (prebuild emission regressed)"
  [ -f "$S/pre/cohost/hosts/${ns##*.}__init.class" ] || fail "preflight: cohost/hosts/${ns##*.}__init.class not staged in pre/"
done
for ns in cohost.hosts.teavm cohost.hosts.java; do
  grep -qx "${ns}__init" "$S/inits.txt" || fail "preflight: ${ns}__init missing from inits"
done
say "preflight: hosts inits rooted + classes staged (auto, jvm, teavm, java)"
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
INITS="$S/inits.txt" MAIN_CLASS="route2.body" PREBUILT="$S/pre" HEAP=10g XSS=256m DESYNC_ALL=1 OUTLINE=1 RESOURCES="$RES" timeout 2400 \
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

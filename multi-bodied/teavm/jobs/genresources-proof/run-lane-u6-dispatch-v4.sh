#!/usr/bin/env bash
# v4 (Lane U10, 2026-11-14): v3 + leg-rc propagation (DONE line rc, exit 5 on a failed leg) + RUN2-GATE-PASS line. Builds unchanged.
# Lane U3 — RT.load plane fix, full proof. Derived from Lane U's
# proven dispatch script (run-lane-u-dispatch.sh) with exactly two
# deltas, both measured in Lane U3's four-arm miniature on J
# (URL/SYSURL/ENUM/STREAM/RTLOAD/NS per arm; see lane-u.md):
#   (1) the tree now carries the ClassLoader URL port banked on
#       c1 @ 3a58149b (StubPlugin blob asserted below) — the URL
#       plane answers honestly in-body (arm B/D: URL true,
#       ENUM 1), so RT.load's source-route GATE opens;
#   (2) PREBUILD also AOT-compiles clojure.core.specs.alpha —
#       the source-only lib (its jar ships no __init.class)
#       whose RT.load walled the cohost role. The source route
#       itself is dead in-body by construction (Compiler.load's
#       fn* compilation hits the defineClass thrower — miniature
#       arm B, CAUSE 2), so the class route is the only route;
#       arm C proved it closes RT.load with the URL plane still
#       null. Its __init rides the existing prebuild -> PREBUILT
#       + INITS-U pattern beside cohost.boot/cohost.battery.
# Everything else is Lane U's script verbatim: fresh clones, blob
# assertions, dual resource registration, two build.sh passes
# (DESYNC_ALL=1 OUTLINE=1 HEAP=12g XSS=256m), exchange regression,
# then the route2 "cohost" role. WORK defaults to a FRESH dir —
# U2's ~/lane-u-dispatch holds old-composition stage state whose
# .done guards would skip the new prebuild.
# NOTE (tip moved since U2): c1's tip at dispatch time is
# 3a58149b — Lane J2's re-vendor (d2eb1000: Eve e8c794be, cohost
# b54a01d6) landed under this bank, and its vendor copy of
# hosts/jvm.clj is blob 9e4152216656, not U2-era 7d33528e7172;
# the fork/gen blobs are unchanged. JVMBLOB expects the new one.
# Lane U6 delta (2026-11-14, the ONLY delta vs U3's script,
# sha256 a6649340...): the Maven route. Heron RESULT #2 and
# kind-hypatia RESULT #7 both died on Maven Central egress
# flapping (200/404/429) — the lib seed on heron, the gradle
# :build-logic resolution on hypatia — before any build stage.
# Every Maven fetch in this variant therefore goes through
# Google's Maven Central mirror
# (maven-central.storage-download.googleapis.com/maven2):
#   (i)  the five lib-seed fetches use $MVN_BASE (the mirror);
#   (ii) the fork-jars gradle leg runs under a GRADLE_USER_HOME
#        whose init.d/mirror-init.gradle rewrites every Maven
#        Central repository URL (project, buildscript, settings
#        pluginManagement / dependencyResolutionManagement) to
#        the mirror, live as repos are added.
# Miniature-proven before filing: spec.alpha-0.5.238.jar via
# the mirror, sha1 == its published .sha1 (4eb5dea521c4...).
# Everything else — clones, blob assertions, composition,
# stages, gates — is U3's script verbatim. c1 tip at this
# filing: c8d6b0e3 (the MessageDigest stub bank 71e3406b is IN
# the tree; the six blob assertions below are unchanged).
# Delta #2 (after heron RESULT #10, 17:13 ET): the lib seed
# went through the mirror COMPLETE (the #2 death cured), but
# fork-jars died one repo over: :build-logic's settings
# classpath resolves maven-plugin-tools-api via the GRADLE
# PLUGIN PORTAL, whose POM delegates its parent to
# repo.maven.apache.org — fetched raw, 429. The v1 init
# script only rewrote Central-declared repos. v2's hook
# additionally PREPENDS the mirror (googleMirror) to every
# repository container it touches — hook timing (before-
# Settings / allprojects) puts it FIRST in each list, so
# any Central artifact is mirror-served before the portal
# is consulted; the portal remains for portal-only
# artifacts; the URL rewrite stays. The venue's own
# RESULT #10 named this fix locus.
set -ux
WORK=${WORK:-$HOME/lane-u3-dispatch}
REPO=$WORK/repo; MB=$REPO/multi-bodied; TVM=$MB/teavm
mkdir -p $WORK
say() { echo "[lane-u3 $(date +%H:%M:%S)] $*"; }

# ---------- clone + pin content checks ----------
if [ ! -d $REPO/.git ]; then
  git clone --depth 1 --branch lane-m/teavm-c1 https://github.com/johnmn3/atom.broker.git $REPO
fi
cd $REPO
echo "HEAD=$(git rev-parse HEAD)"
GENBLOB=$(git rev-parse HEAD:multi-bodied/teavm/gen/spike/GenResources.java | cut -c1-12)
OUTLINERBLOB=$(git rev-parse HEAD:multi-bodied/teavm/fork/core/src/main/java/org/teavm/backend/wasm/generate/WasmFunctionOutliner.java | cut -c1-12)
TARGETBLOB=$(git rev-parse HEAD:multi-bodied/teavm/fork/core/src/main/java/org/teavm/backend/wasm/WasmGCTarget.java | cut -c1-12)
JVMBLOB=$(git rev-parse HEAD:multi-bodied/route2-teavm/vendor/cohost/hosts/jvm.clj | cut -c1-12)
PLUGINBLOB=$(git rev-parse HEAD:multi-bodied/teavm/plugin/spike/StubPlugin.java | cut -c1-12)
URLSBLOB=$(git rev-parse HEAD:multi-bodied/teavm/plugin/spike/ResourceUrls.java | cut -c1-12)
echo "GENBLOB=$GENBLOB EXPECT=fc53b6267a61"
echo "OUTLINERBLOB=$OUTLINERBLOB EXPECT=9a81050b65f4"
echo "TARGETBLOB=$TARGETBLOB EXPECT=3f0da329b676"
echo "JVMBLOB=$JVMBLOB EXPECT=9e4152216656"
echo "PLUGINBLOB=$PLUGINBLOB EXPECT=0d97bcacad95"
echo "URLSBLOB=$URLSBLOB EXPECT=b02b80d47588"
for pair in "GENBLOB fc53b6267a61" "OUTLINERBLOB 9a81050b65f4" "TARGETBLOB 3f0da329b676" "JVMBLOB 9e4152216656" "PLUGINBLOB 0d97bcacad95" "URLSBLOB b02b80d47588"; do
  set -- $pair
  eval "actual=\$$1"
  [ "$actual" = "$2" ] || { echo "PREFLIGHT-FAIL $1=$actual expected $2 (tree moved under the dispatch — stop and report)"; exit 3; }
done
grep -q "NAMED_PACKAGES" $TVM/plugin/spike/OpenReflectionSupplier.java || { echo "PREFLIGHT-FAIL landed supplier not in tree"; exit 3; }
for s in TObjectStreamField TInvalidObjectException; do
  [ -f $TVM/stubs/org/teavm/classlib/java/io/$s.java ] || { echo "PREFLIGHT-FAIL stub $s"; exit 3; }
done
[ -f $TVM/stubs/org/teavm/classlib/java/nio/file/TProviderMismatchException.java ] || { echo "PREFLIGHT-FAIL stub PME"; exit 3; }
echo PREFLIGHT-TREE-OK

# ---------- toolchain: JDK 21 + Node 24 (install what's missing) ----------
JMAJOR=$(javac -version 2>&1 | sed -E 's/^javac ([0-9]+).*/\1/')
echo "javac: $(javac -version 2>&1) (major $JMAJOR)"
if [ "$JMAJOR" != "21" ]; then
  if [ -x $HOME/opt/jdk-21/bin/javac ]; then
    export PATH=$HOME/opt/jdk-21/bin:$PATH
  else
    mkdir -p $HOME/opt
    curl -fsSL -o /tmp/jdk21.tar.gz "https://api.adoptium.net/v3/binary/latest/21/ga/linux/x64/jdk/hotspot/normal/eclipse" \
      || { echo "PREFLIGHT-FAIL JDK21 download"; exit 3; }
    tar -xzf /tmp/jdk21.tar.gz -C $HOME/opt
    JDKDIR=$(ls -d $HOME/opt/jdk-21* | head -1)
    mv $JDKDIR $HOME/opt/jdk-21
    export PATH=$HOME/opt/jdk-21/bin:$PATH
  fi
  echo "javac after install: $(javac -version 2>&1)"
fi
NODEBIN=node
if [ "$(node --version 2>/dev/null | cut -d. -f1)" != "v24" ]; then
  if [ -x $HOME/.local/node24/bin/node ]; then
    NODEBIN=$HOME/.local/node24/bin/node
  else
    mkdir -p $HOME/.local
    curl -fsSL -o /tmp/node24.tar.xz "https://nodejs.org/dist/v24.4.1/node-v24.4.1-linux-x64.tar.xz" \
      || { echo "PREFLIGHT-FAIL Node24 download"; exit 3; }
    tar -xJf /tmp/node24.tar.xz -C $HOME/.local
    mv $HOME/.local/node-v24.4.1-linux-x64 $HOME/.local/node24
    NODEBIN=$HOME/.local/node24/bin/node
  fi
fi
echo "node: $($NODEBIN --version) ($NODEBIN)"
echo "java: $(java -version 2>&1 | head -1)"
echo PREFLIGHT-TOOLS-OK

# ---------- lib set via Google's Maven Central mirror (429: wait + retry once) ----------
MVN_BASE=https://maven-central.storage-download.googleapis.com/maven2
fetch() { # url dest
  [ -f "$2" ] && return 0
  curl -fsSL -o "$2" "$1" && return 0
  echo "fetch failed once ($1) — waiting 120s and retrying (Maven 429 discipline)"
  sleep 120
  curl -fsSL -o "$2" "$1"
}
LIBSRC=$WORK/libsrc; mkdir -p $LIBSRC
fetch $MVN_BASE/org/clojure/clojure/1.12.0/clojure-1.12.0.jar $LIBSRC/clojure-1.12.0.jar || { echo "PREFLIGHT-FAIL lib clojure"; exit 3; }
fetch $MVN_BASE/org/clojure/spec.alpha/0.5.238/spec.alpha-0.5.238.jar $LIBSRC/spec.alpha-0.5.238.jar || { echo "PREFLIGHT-FAIL lib spec"; exit 3; }
fetch $MVN_BASE/org/clojure/core.specs.alpha/0.4.74/core.specs.alpha-0.4.74.jar $LIBSRC/core.specs.alpha-0.4.74.jar || { echo "PREFLIGHT-FAIL lib core.specs"; exit 3; }
fetch $MVN_BASE/org/ow2/asm/asm/9.8/asm-9.8.jar $LIBSRC/asm-9.8.jar || { echo "PREFLIGHT-FAIL lib asm"; exit 3; }
fetch $MVN_BASE/com/jcraft/jzlib/1.1.3/jzlib-1.1.3.jar $LIBSRC/jzlib-1.1.3.jar || { echo "PREFLIGHT-FAIL lib jzlib"; exit 3; }
echo "lib set: $(ls $LIBSRC | tr '\n' ' ')"

# ---------- gradle mirror route (fork-jars leg) ----------
# Every Maven Central repository the fork's gradle build declares
# (project, buildscript, settings pluginManagement /
# dependencyResolutionManagement — the :build-logic resolution
# that died on Central at the sibling venue) is rewritten to the
# mirror by an init script under a driver-owned GRADLE_USER_HOME.
# The live `all` hook also catches repositories the build scripts
# add after the init script runs. Non-Central repos (the Gradle
# plugin portal) are untouched.
export GRADLE_USER_HOME=$WORK/gradle-home
mkdir -p $GRADLE_USER_HOME/init.d
cat > $GRADLE_USER_HOME/init.d/mirror-init.gradle <<'GRADLE'
import org.gradle.api.artifacts.repositories.MavenArtifactRepository
def MIRROR = 'https://maven-central.storage-download.googleapis.com/maven2'
def CENTRAL = ['repo.maven.apache.org', 'repo1.maven.org', 'repo.maven.org', 'repo-central.maven.org', 'central.maven.org']
def hook = { repos ->
  repos.maven { name = 'googleMirror'; url = MIRROR }
  repos.all { repo ->
    if (repo instanceof MavenArtifactRepository && CENTRAL.any { repo.url.toString().contains(it) }) {
      repo.url = MIRROR
    }
  }
}
beforeSettings { settings ->
  hook(settings.pluginManagement.repositories)
  try { hook(settings.dependencyResolutionManagement.repositories) } catch (ignored) {}
}
allprojects { project ->
  hook(project.buildscript.repositories)
  hook(project.repositories)
}
GRADLE
echo "gradle mirror route: GRADLE_USER_HOME=$GRADLE_USER_HOME init.d/mirror-init.gradle written"

# ---------- cohost-res: the stock tree from cohost.cljc's resources ----------
if [ ! -f $WORK/cohost-res/clojure-1.12.0/clojure/core.clj ]; then
  if [ ! -d $WORK/cohost-repo/.git ]; then
    git clone --depth 1 --branch main https://github.com/johnmn3/cohost.cljc.git $WORK/cohost-repo || { echo "PREFLIGHT-FAIL cohost clone"; exit 3; }
  fi
  if [ -d $WORK/cohost-repo/resources/cohost/clojure-1.12.0 ]; then
    mkdir -p $WORK/cohost-res
    cp -a $WORK/cohost-repo/resources/cohost/clojure-1.12.0 $WORK/cohost-res/
  else
    echo "resources path missing in cohost.cljc — extracting the stock set from the jars"
    mkdir -p $WORK/cohost-res/clojure-1.12.0
    (cd $WORK/cohost-res/clojure-1.12.0 && unzip -o -q $LIBSRC/clojure-1.12.0.jar 'clojure/*' && unzip -o -q $LIBSRC/spec.alpha-0.5.238.jar 'clojure/*' && unzip -o -q $LIBSRC/core.specs.alpha-0.4.74.jar 'clojure/*')
  fi
fi
echo "RES-FILES=$(find $WORK/cohost-res -type f | wc -l)"
COREHASH=$(sha256sum $WORK/cohost-res/clojure-1.12.0/clojure/core.clj | cut -d' ' -f1)
echo "core.clj sha256=$COREHASH EXPECT=bce3e81261ac1dbfdcdeb75a42e847dcc14a6ea3bd817c17aeb6d031d10bdaf2"
[ "$COREHASH" = "bce3e81261ac1dbfdcdeb75a42e847dcc14a6ea3bd817c17aeb6d031d10bdaf2" ] || { echo "PREFLIGHT-FAIL core.clj is not the stock 1.12.0 file"; exit 3; }

# ---------- fork upstream blobs (gitignored) ----------
if [ ! -f $TVM/fork/gradle/wrapper/gradle-wrapper.jar ]; then
  bash $TVM/fetch-fork-upstream.sh > $WORK/fetchfork.log 2>&1; echo "fetchfork rc=$? (log: $WORK/fetchfork.log)"
fi

# ---------- Lane T's build wiring on the scratch clone's build.sh ----------
BS=$TVM/build.sh
grep -qF -- '-cp "$FORK_CP:$WORK/c/table:$WORK/c/res"' "$BS" && \
  sed -i 's|-cp "\$FORK_CP:\$WORK/c/table:\$WORK/c/res"|-cp "$FORK_CP:$L/asm-9.8.jar:$WORK/c/table:$WORK/c/res"|' "$BS"
grep '^CP=' "$BS" | grep -q "jzlib" || \
  sed -i 's|:\$CLJ:\$FORK_CP"|:$CLJ:$FORK_CP:$L/asm-9.8.jar:$L/jzlib-1.1.3.jar"|' "$BS"
PJ=$(grep -cF -- '-cp "$FORK_CP:$L/asm-9.8.jar:$WORK/c/table:$WORK/c/res"' "$BS"); RT=$(grep '^CP=' "$BS" | grep -c "jzlib-1.1.3")
echo "build.sh wiring: plugin-javac asm=$PJ runtime-CP jzlib=$RT"
[ "$PJ" -ge 1 ] && [ "$RT" -ge 1 ] || { echo "PREFLIGHT-FAIL build.sh wiring did not take"; exit 3; }
grep -q 'OUTLINE_PROP' "$BS" || { echo "PREFLIGHT-FAIL OUTLINE arm missing in build.sh"; exit 3; }

# ---------- fork jars BEFORE PRE (PRE's javac needs them) ----------
# In a fresh clone the fork jars do not exist yet, fork-classpath.sh
# points at missing files, and PRE's javac fails on org.teavm.interop
# — the failure only surfaces two stages later as the AOT compile's
# "No such namespace: Evj1". Build them first, with build.sh's own
# gradlew invocation verbatim.
if [ ! -f $TVM/fork/core/build/libs/core-0.14.1-c1.jar ]; then
  (cd $TVM/fork && ./gradlew \
      :core:relocateJar :classlib:relocateJar :platform:relocateJar :tools:core:relocateJar \
      :jso:apis:relocateJar :jso:impl:relocateJar :jso:core:relocateJar \
      :metaprogramming:api:relocateJar :metaprogramming:impl:relocateJar :interop:core:relocateJar \
      :relocated:libs:hppc:relocateJar :relocated:libs:asm:relocateJar \
      :relocated:libs:asm-commons:relocateJar :relocated:libs:asm-tree:relocateJar \
      :relocated:libs:asm-util:relocateJar :relocated:libs:asm-analysis:relocateJar \
      :relocated:libs:rhino:relocateJar :relocated:libs:commons-io:relocateJar \
      -Pteavm.localNodeJS=true --no-daemon) > $WORK/forkjars.log 2>&1; echo "forkjars rc=$? (log: $WORK/forkjars.log)"
fi
[ -f $TVM/fork/core/build/libs/core-0.14.1-c1.jar ] || { echo "PREFLIGHT-FAIL fork jars missing after build (see $WORK/forkjars.log)"; exit 3; }
echo FORKJARS-OK

# ---------- PRE: hand-written spike classes (gated) ----------
FORK_CP=$($TVM/fork-classpath.sh $TVM/fork)
mkdir -p $WORK/pre
env -u JAVA_TOOL_OPTIONS javac -nowarn -encoding UTF-8 -d $WORK/pre -cp "$FORK_CP" \
  $MB/route2-teavm/src/*.java $MB/route2-teavm/ladder/*.java > $WORK/pre.log 2>&1; PRERC=$?
echo "pre rc=$PRERC"
[ "$PRERC" = 0 ] && [ -f $WORK/pre/Evj1.class ] || { echo "PREFLIGHT-FAIL pre compile (see $WORK/pre.log)"; exit 3; }
echo "PRE classes: $(find $WORK/pre -name '*.class' | wc -l)"

# ---------- Eve roots (base-ladder EVE_ROOT_NS verbatim, asserted) ----------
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
  [ -f "$REPO/eve/$r/$f" ] || { echo "PREFLIGHT-FAIL eve root source missing: eve/$r/$f"; exit 3; }
  EVE_ROOTS="$EVE_ROOTS $REPO/eve/$r"
done
echo EVE_ROOTS-OK
ROOTS="$WORK/pre $MB/route2-teavm $MB/route2-teavm/src $MB/src $EVE_ROOTS $MB/route2-teavm/vendor $WORK"

# ---------- work lib sets (build.sh skips its fetch on .done) ----------
for W in w-body1 w-body; do
  mkdir -p $WORK/$W/lib
  cp $LIBSRC/*.jar $WORK/$W/lib/ 2>/dev/null
  touch $WORK/$W/lib/.done
done
CLJ="$WORK/w-body/lib/clojure-1.12.0.jar:$WORK/w-body/lib/spec.alpha-0.5.238.jar:$WORK/w-body/lib/core.specs.alpha-0.4.74.jar"

# ---------- PREBUILD the cohost role's namespaces ----------
# body.clj requires cohost.boot/cohost.battery only inside the
# "cohost" role, so build.sh's main compile never loads them.
if [ ! -f $WORK/prebuild/.done ]; then
  mkdir -p $WORK/prebuild
  SRC_CP=$(echo $ROOTS | tr ' ' ':')
  env -u JAVA_TOOL_OPTIONS java -Dclojure.compiler.direct-linking=true -Dclojure.spec.skip-macros=true \
    -cp "$SRC_CP:$CLJ" clojure.main \
    -e "(binding [*compile-path* \"$WORK/prebuild\"] (compile 'clojure.core.specs.alpha) (compile 'cohost.boot) (compile 'cohost.battery))" \
    > $WORK/prebuild.log 2>&1; PBRC=$?
  echo "prebuild rc=$PBRC"
  [ "$PBRC" = 0 ] || { echo "PREFLIGHT-FAIL prebuild (see $WORK/prebuild.log)"; exit 3; }
  grep -q "Exception\|Error" $WORK/prebuild.log && tail -5 $WORK/prebuild.log
  echo "prebuild __init classes: $(find $WORK/prebuild -name '*__init.class' | wc -l)"
  touch $WORK/prebuild/.done
fi

# Dual registration: boot! slurps each file by its :root-prefixed
# path (cohost-res/clojure-1.12.0/clojure/core.clj), but the
# in-body Clojure Compiler's classpath loader asks for the
# UNPREFIXED name (clojure/core/specs/alpha.clj — the ns macro's
# syntax check requires clojure.core.specs.alpha during boot;
# with only the prefixed keys registered it dies in-body with
# FileNotFoundException while the JVM seat finds the jar).
# Register every .clj file under BOTH names. The unprefixed names
# resolve at generation time from the Clojure/spec JARS (they ship
# their .clj sources) — do NOT add the resources dir to ROOTS:
# build.sh treats every root as a namespace root, the stock
# sources then shadow the jars' compiled classes, and the
# analysis blows up (measured: severe 1028). Non-.clj payload
# (the LICENSE) has no classpath name and stays prefixed-only.
RES="clojure/version.properties"
while IFS= read -r f; do
  RES="$RES $f"
  case "$f" in *.clj) RES="$RES ${f#cohost-res/clojure-1.12.0/}";; esac
done < <(cd $WORK && find cohost-res -type f | sort)
echo "RES-COUNT=$(echo $RES | wc -w)"
cd $TVM

# ---------- RUN 1 — staging: no INITS (build.sh records) ----------
if [ ! -f $WORK/out-body1/classes.wasm ]; then
  FORK_REBUILD=1 INITS= PREBUILT=$WORK/pre RESOURCES="$RES" HEAP=12g DESYNC_ALL=1 OUTLINE=1 XSS=256m timeout 2700 \
    bash build.sh $WORK/w-body1 route2.body $WORK/out-body1 $ROOTS \
    > $WORK/build-body1.log 2>&1; echo "build1 rc=$?"
fi
ls -la $WORK/out-body1/ 2>/dev/null
grep -E "severe|OUTLINER|namespaces:" $WORK/build-body1.log | tail -6
[ -f $WORK/out-body1/classes.wasm ] || { echo "RUN1-GATE-FAIL no image (see $WORK/build-body1.log)"; exit 4; }
cp $WORK/w-body1/inits.txt $WORK/inits-u.txt
(cd $WORK/prebuild && find . -name '*__init.class' | sed 's|^\./||; s|\.class$||; s|/|.|g') >> $WORK/inits-u.txt
sort -u $WORK/inits-u.txt -o $WORK/inits-u.txt
echo "INITS-U=$(wc -l < $WORK/inits-u.txt)"
grep -q '^clojure.core.specs.alpha__init$' $WORK/inits-u.txt || { echo "PREFLIGHT-FAIL specs __init missing from INITS-U (the prebuild delta did not land)"; exit 3; }
echo SPECS-INIT-IN-INITS-OK
echo RUN1-GATE-PASS

# ---------- RUN 2 — the proof build ----------
rm -rf $WORK/pre2 && cp -a $WORK/pre $WORK/pre2 && cp -r $WORK/prebuild/. $WORK/pre2/
if [ ! -f $WORK/out-body/classes.wasm ]; then
  INITS=$WORK/inits-u.txt PREBUILT=$WORK/pre2 RESOURCES="$RES" HEAP=12g DESYNC_ALL=1 OUTLINE=1 XSS=256m timeout 2700 \
    bash build.sh $WORK/w-body route2.body $WORK/out-body $ROOTS \
    > $WORK/build-body.log 2>&1; echo "build2 rc=$?"
fi
ls -la $WORK/out-body/ 2>/dev/null
grep -E "severe|OUTLINER|namespaces:|Resources:" $WORK/build-body.log | tail -8
[ -f $WORK/out-body/classes.wasm ] || { echo "RUN2-FAIL no image (see $WORK/build-body.log)"; exit 4; }
echo "IMAGE sha256=$(sha256sum $WORK/out-body/classes.wasm | cut -d' ' -f1) bytes=$(stat -c %s $WORK/out-body/classes.wasm)"
echo RUN2-GATE-PASS

# ---------- exchange regression ----------
mkdir -p $WORK/run-exchange
(cd $MB/route2-teavm && timeout 1200 $NODEBIN --experimental-wasm-exnref host.mjs --exchange $WORK/out-body/classes.wasm $WORK/run-exchange) \
  > $WORK/run-exchange.log 2>&1; XRC=$?; echo "exchange rc=$XRC"

# ---------- the cohost role ----------
cat > $WORK/cohost-run.mjs <<'MJS'
// Run ONE route2 body worker in the "cohost" role (source boot,
// no :cohost-snapshot) and stream its lines. Modelled on route2's
// host.mjs: same shared region memory (EEV2 magic), same
// worker.mjs, same snap-dir convention.
//   node --experimental-wasm-exnref cohost-run.mjs <wasm> <work-dir>
import { Worker } from 'node:worker_threads';
import path from 'node:path';
import fs from 'node:fs';

const wasm = path.resolve(process.argv[2]);
const snap = path.resolve(process.argv[3] || '/tmp/route2-cohost');
const runtime = path.join(path.dirname(wasm), 'wasm-gc-runtime.js');
const here = process.env.ROUTE2_DIR;
const PAGES = Number(process.env.BODY_PAGES || 20480);

fs.mkdirSync(snap, { recursive: true });
process.chdir(snap);
fs.rmSync('mb', { recursive: true, force: true });
const memory = new WebAssembly.Memory({ initial: PAGES, maximum: PAGES, shared: true });
new DataView(memory.buffer).setInt32(0, 0x32564545, true);

const bodyText = '{:dir "mb" :body :a :peer :b :role "cohost" :tag 7}';
const timeoutMs = Number(process.env.COHOST_TIMEOUT_MS || 1200000);

const done = new Promise((resolve, reject) => {
  const w = new Worker(path.join(here, 'worker.mjs'), {
    workerData: { wasm, runtime, memory, snap, args: [], here, bodyText },
  });
  const timer = setTimeout(() => {
    console.log('COHOST-RUNNER-TIMEOUT ms=' + timeoutMs);
    w.terminate();
    resolve('timeout');
  }, timeoutMs);
  w.on('message', (m) => { if (m.kind === 'out') console.log(m.text); });
  w.on('error', (e) => { clearTimeout(timer); reject(e); });
  w.on('exit', (code) => { clearTimeout(timer); code === 0 ? resolve('exit-0') : reject(new Error('worker exit ' + code)); });
});
console.log('COHOST-RUNNER-RESULT', await done);
MJS
mkdir -p $WORK/run-cohost
ROUTE2_DIR=$MB/route2-teavm timeout 1500 $NODEBIN --experimental-wasm-exnref $WORK/cohost-run.mjs $WORK/out-body/classes.wasm $WORK/run-cohost \
  > $WORK/run-cohost.log 2>&1; CRC=$?; echo "cohost rc=$CRC"
# v4 (Lane U10): the DONE line carries the legs' rc and the driver exits
# non-zero when any leg failed (v3 printed DONE and exited 0 after
# exchange rc=1 / cohost rc=1 -- heron RESULT #20).
DRC=0; [ "$XRC" = 0 ] && [ "$CRC" = 0 ] || DRC=5
echo "LANE-U3-DISPATCH-DONE exchange=$XRC cohost=$CRC rc=$DRC"
exit $DRC

#!/usr/bin/env bash
# Lane P3 (successor to Lane P2): the Phase-4 snapshot build + snaprun
# + cold-start pair, venue-portable. Written for lane heron (4 cores,
# 15 GB RAM, JDK 21, node v22 on the box; node v24.4.1 installed by
# this script for the snaprun/pair legs). J-identical layout: the two
# Lane P2 drivers (build-p4snap.sh, run-pair.sh) run UNMODIFIED from
# $HOME/lane-p2 — they hardcode that layout, so this script stages it.
#
# Provenance of every piece (all measured, lane-p.md Lane P/P2/P3):
# - Build pin: lane-m/teavm-c1 @ 7bb99fbe (the pin P2's fix +
#   miniature were proven at; artifacts stay at this pin by design).
# - Fixed driver build-p4snap.sh sha256 0f264332... (banked beside
#   this script as build-p4snap-fixed.sh): prebuild = plain compile,
#   keep-set = the compile graph's emitted census, purge deleted,
#   preflight names the hosts precondition, OUTLINE=1 armed,
#   HEAP=10g. Miniature PROVEN on J (arm A 0 hosts classes vs
#   arm B 228, hosts inits {auto, java, jvm}).
# - build.sh at the pin (blob 9da165b8) is DEFECTIVE for fresh
#   builds: its plugin classpath lacks asm-9.8 and its generation
#   CP lacks asm+jzlib. The fix is the two-line sed pair Lane U's
#   driver applies (its builds are the proof), asserted here by the
#   resulting file's sha256 292c95c7... — byte-identical to P2's
#   J-clone copy, cross-verified firsthand by Lane P3.
# - Run 3 on J (this exact composition) was killed by a venue wedge
#   mid-generation (rc=4, NO IMAGE, no severe line) — a venue kill,
#   not a code verdict. This run is the composition's first
#   completed-build attempt on a healthy box.
# - Snapshot record basis: banked raw module cohost-core-raw.jank
#   (266,706 B, sha256 6ff347c7...), 871 events, sha b77384f3... —
#   NOT stale at the pin (adapter + stock tree hashes re-verified
#   by Lane P2). Stock tree: cohost.cljc resources/cohost/
#   clojure-1.12.0, core.clj sha256 bce3e812... (stock 1.12.0).
#
# Stages are marker-resumable: $H/.stage-N.done; a stage whose
# outputs verify is never re-run. The build stage re-runs unless
# out-body/classes.wasm + manifest.json both exist.
#
# --- Lane P8 v2 (2026-11-14): the MIRROR ROUTE (re-file of #3) ---
# RESULT #3 died at S3: Maven Central through this venue's egress
# flaps 200/404/429 (the venue's own verdict; composition + kit
# exonerated -- Lane P4's judgment in lane-p.md). v2 routes EVERY
# Maven fetch through Google's Maven Central mirror:
# (a) S3's gradle runs under a kit-owned GRADLE_USER_HOME whose
#     init.d/mirror-init.gradle is Lane U6's delta-#2 file,
#     EMBEDDED VERBATIM in S3 below and sha256-asserted after the
#     write: it PREPENDS the mirror (beforeSettings:
#     pluginManagement + dependencyResolutionManagement;
#     allprojects: buildscript + project repositories) and
#     rewrites declared Central URLs to the mirror. The
#     portal-delegated resolution that killed Lane U6's #10 is
#     what the prepend closes. VENUE-PROVEN: heron RESULT #17 --
#     forkjars rc=0 under this exact file (Lane U7's re-file).
# (b) New stage S45 pre-seeds every jar build-p4snap.sh and
#     build.sh fetch from repo1.maven.org, fetched from the
#     mirror with sha256 assertions, so both scripts' [ -f ]
#     fetch guards hit and no repo1 fetch ever fires.
#     Miniature (Lane P8, hatch): all 5 artifacts fetched from
#     the mirror and hashed -- the shas asserted in S45.
# (c) S0: the JDK grep no longer trips on the JAVA_TOOL_OPTIONS
#     banner line (RESULT #3's UPDATE #3b nit), and the
#     reachability probe targets the mirror instead of repo1.
# The hatch toy miniature of the gradle route itself (portal-
# only toy resolving maven-plugin-tools-api:3.7.1) died five
# times on hatch's gradle daemon-start under load spikes --
# zero fetches, no mechanism signal; the venue's #17 forkjars
# run is the discriminating test (Lane U7's disposition,
# adopted by this lane).
set -uo pipefail
H="$HOME/lane-p2"
REPO="$H/repo"
STAGE="$H/stage-snap2"
SNAP_SRC="$H/snap-src"
UP="$H/cohost-upstream"
NODE24="$HOME/node24"
PIN="7bb99fbe2bc3"
export GRADLE_USER_HOME="$H/ghome"
SAY() { echo "[p3-heron $(date +%H:%M:%S)] $*"; }
FAIL() { SAY "P3-FAIL: $*"; echo "P3-RESULT: FAIL $*"; exit 4; }
mkdir -p "$H"
exec > >(tee -a "$H/p3-heron.log") 2>&1

# ---------- S0: preflight ----------
[ -f "$H/.stage-0.done" ] || {
  SAY "S0 preflight"
  java -version 2>&1 | grep -v '^Picked up' | head -1 | grep -q '"21\.' || FAIL "JDK 21 required on PATH"
  FREE_GB=$(df -BG "$HOME" | awk 'NR==2{gsub("G","",$4); print $4}')
  [ "${FREE_GB:-0}" -ge 12 ] || FAIL "need >=12 GB free on home fs, have ${FREE_GB:-?}G"
  ok=0; for i in 1 2 3 4 5; do curl -fsSI https://maven-central.storage-download.googleapis.com/maven2/org/clojure/clojure/1.12.0/clojure-1.12.0.pom >/dev/null 2>&1 && { ok=1; break; }; sleep 20; done
  [ "$ok" = 1 ] || FAIL "maven mirror unreachable after 5 tries"
  if [ ! -x "$NODE24/bin/node" ]; then
    SAY "installing node v24.4.1"
    curl -fsSL -o "$H/node24.tar.gz" https://nodejs.org/dist/v24.4.1/node-v24.4.1-linux-x64.tar.gz || FAIL "node24 download"
    rm -rf "$NODE24"; mkdir -p "$NODE24"
    tar -xzf "$H/node24.tar.gz" -C "$NODE24" --strip-components=1 || FAIL "node24 unpack"
  fi
  [ "$("$NODE24/bin/node" --version)" = "v24.4.1" ] || FAIL "node24 version mismatch"
  SAY "S0 ok: JDK21, ${FREE_GB}G free, maven reachable, node v24.4.1"
  touch "$H/.stage-0.done"
}

# ---------- S1: clones + drivers from the c1 tip ----------
[ -f "$H/.stage-1.done" ] || {
  SAY "S1 clone lane-m/teavm-c1 (depth 100, tip carries the drivers)"
  [ -d "$REPO/.git" ] || git clone --depth 100 --branch lane-m/teavm-c1 https://github.com/johnmn3/atom.broker.git "$REPO" || FAIL "clone atom.broker"
  D="$REPO/multi-bodied/teavm/jobs/p4-lazy"
  cp "$D/build-p4snap-fixed.sh" "$H/build-p4snap.sh" || FAIL "fixed driver missing at tip"
  cp "$D/run-pair.sh" "$H/run-pair.sh" || FAIL "run-pair missing at tip"
  [ "$(sha256sum "$H/build-p4snap.sh" | cut -d' ' -f1)" = "0f2643325a72fa7cbff9c7ab36e11cb9b81428096154748312668929270630a1" ] || FAIL "fixed driver sha mismatch"
  [ "$(sha256sum "$H/run-pair.sh" | cut -d' ' -f1)" = "545dae494dc16ee028f7cfe5d88bf0b8998f4326e3ca09ca40a51c9050581ca2" ] || FAIL "run-pair sha mismatch"
  chmod +x "$H/build-p4snap.sh" "$H/run-pair.sh"
  git -C "$REPO" checkout -q "$PIN" || FAIL "checkout pin $PIN"
  HEAD=$(git -C "$REPO" rev-parse HEAD)
  case "$HEAD" in 7bb99fbe*) ;; *) FAIL "pin checkout landed on $HEAD";; esac
  SAY "S1 ok: build tree at $HEAD; drivers hash-verified"
  touch "$H/.stage-1.done"
}

# ---------- S2: build.sh two-line classpath fix (Lane U's sed pair) ----------
[ -f "$H/.stage-2.done" ] || {
  SAY "S2 build.sh fix"
  BS="$REPO/multi-bodied/teavm/build.sh"
  [ "$(git -C "$REPO" hash-object "$BS")" = "9da165b8fac268fb764a03efeb29ca7c17e0eb8f" ] || FAIL "build.sh blob is not the expected defective 9da165b8"
  grep -qF -- '-cp "$FORK_CP:$WORK/c/table:$WORK/c/res"' "$BS" && \
    sed -i 's|-cp "\$FORK_CP:\$WORK/c/table:\$WORK/c/res"|-cp "$FORK_CP:$L/asm-9.8.jar:$WORK/c/table:$WORK/c/res"|' "$BS"
  grep '^CP=' "$BS" | grep -q "jzlib" || \
    sed -i 's|:\$CLJ:\$FORK_CP"|:$CLJ:$FORK_CP:$L/asm-9.8.jar:$L/jzlib-1.1.3.jar"|' "$BS"
  PJ=$(grep -cF -- '-cp "$FORK_CP:$L/asm-9.8.jar:$WORK/c/table:$WORK/c/res"' "$BS"); RT=$(grep '^CP=' "$BS" | grep -c "jzlib-1.1.3")
  [ "$PJ" -ge 1 ] && [ "$RT" -ge 1 ] || FAIL "build.sh wiring did not take (PJ=$PJ RT=$RT)"
  [ "$(sha256sum "$BS" | cut -d' ' -f1)" = "292c95c79929888e4cad356ae55fe1329926c57ce7d466543ca3793a9d55ea7c" ] || FAIL "fixed build.sh sha mismatch"
  SAY "S2 ok: build.sh wiring asm=$PJ jzlib=$RT, fixed sha verified"
  touch "$H/.stage-2.done"
}

# ---------- S3: fork jars (build-p4snap's preflight demands them) ----------
[ -f "$H/.stage-3.done" ] || {
  SAY "S3 fork jars"
  mkdir -p "$H/ghome/init.d"
  cat > "$H/ghome/init.d/mirror-init.gradle" <<'GRADLE'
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
  [ "$(sha256sum "$H/ghome/init.d/mirror-init.gradle" | cut -d' ' -f1)" = "a98c8a451463572b2f286d940a4c52cb2df72b76a60404fef956e618a04c2ba1" ] || FAIL "mirror init sha mismatch"
  SAY "S3 gradle mirror route: GRADLE_USER_HOME=$GRADLE_USER_HOME init.d/mirror-init.gradle sha-verified (Lane U6 delta #2; venue-proven, RESULT #17)"
  TVM="$REPO/multi-bodied/teavm"
  if [ ! -f "$TVM/fork/gradle/wrapper/gradle-wrapper.jar" ]; then
    bash "$TVM/fetch-fork-upstream.sh" > "$H/fetchfork.log" 2>&1 || FAIL "fetch-fork-upstream (see fetchfork.log)"
  fi
  if [ ! -f "$TVM/fork/core/build/libs/core-0.14.1-c1.jar" ]; then
    (cd "$TVM/fork" && ./gradlew \
      :core:relocateJar :classlib:relocateJar :platform:relocateJar :tools:core:relocateJar \
      :jso:apis:relocateJar :jso:impl:relocateJar :jso:core:relocateJar \
      :metaprogramming:api:relocateJar :metaprogramming:impl:relocateJar :interop:core:relocateJar \
      :relocated:libs:hppc:relocateJar :relocated:libs:asm:relocateJar \
      :relocated:libs:asm-commons:relocateJar :relocated:libs:asm-tree:relocateJar \
      :relocated:libs:asm-util:relocateJar :relocated:libs:asm-analysis:relocateJar \
      :relocated:libs:rhino:relocateJar :relocated:libs:commons-io:relocateJar \
      -Pteavm.localNodeJS=true --no-daemon) > "$H/gradle-relocate.log" 2>&1 || FAIL "gradle relocateJar (see gradle-relocate.log)"
  fi
  "$TVM/fork-classpath.sh" "$TVM/fork" >/dev/null || FAIL "fork-classpath still failing after relocateJar"
  SAY "S3 ok: fork jars built, fork-classpath exits 0"
  touch "$H/.stage-3.done"
}

# ---------- S4: build inputs (snapshot module + stock tree) ----------
[ -f "$H/.stage-4.done" ] || {
  SAY "S4 inputs"
  mkdir -p "$SNAP_SRC/cohost"
  cp "$REPO/multi-bodied/teavm/jobs/p4-lazy/cohost-core-raw.jank" "$SNAP_SRC/cohost/core.jank" || FAIL "raw snapshot module missing at pin"
  [ "$(stat -c %s "$SNAP_SRC/cohost/core.jank")" = "266706" ] || FAIL "snapshot module size mismatch"
  sha256sum "$SNAP_SRC/cohost/core.jank" | grep -q '^6ff347c7' || FAIL "snapshot module sha mismatch"
  [ -d "$UP/.git" ] || git clone --depth 1 https://github.com/johnmn3/cohost.cljc.git "$UP" || FAIL "clone cohost.cljc"
  CORECLJ="$UP/resources/cohost/clojure-1.12.0/clojure/core.clj"
  [ -f "$CORECLJ" ] || FAIL "stock tree missing in cohost.cljc resources"
  sha256sum "$CORECLJ" | grep -q '^bce3e812' || FAIL "stock core.clj sha mismatch (not stock 1.12.0)"
  SAY "S4 ok: snapshot module 6ff347c7/266706B; stock core.clj bce3e812"
  touch "$H/.stage-4.done"
}

# ---------- S45: lib seed via the mirror (every S5 repo1 fetch guard hits) ----------
[ -f "$H/.stage-45.done" ] || {
  SAY "S45 lib seed (Google Maven Central mirror)"
  MIRROR="https://maven-central.storage-download.googleapis.com/maven2"
  seed() {
    [ -f "$1" ] && [ "$(sha256sum "$1" | cut -d' ' -f1)" = "$3" ] && return 0
    curl -fsSL -o "$1" "$MIRROR/$2" || FAIL "seed fetch $2"
    [ "$(sha256sum "$1" | cut -d' ' -f1)" = "$3" ] || FAIL "seed sha mismatch $2"
  }
  mkdir -p "$STAGE/lib" "$STAGE/w-body/lib"
  seed "$STAGE/lib/clojure-1.12.0.jar" "org/clojure/clojure/1.12.0/clojure-1.12.0.jar" "c45333006441a059ea9fdb1341fc6c1f40b921a10dccd82665311e48a0384763"
  seed "$STAGE/lib/spec.alpha-0.5.238.jar" "org/clojure/spec.alpha/0.5.238/spec.alpha-0.5.238.jar" "94cd99b6ea639641f37af4860a643b6ed399ee5a8be5d717cff0b663c8d75077"
  seed "$STAGE/lib/core.specs.alpha-0.4.74.jar" "org/clojure/core.specs.alpha/0.4.74/core.specs.alpha-0.4.74.jar" "eb73ac08cf49ba840c88ba67beef11336ca554333d9408808d78946e0feb9ddb"
  seed "$STAGE/w-body/lib/clojure-1.12.0.jar" "org/clojure/clojure/1.12.0/clojure-1.12.0.jar" "c45333006441a059ea9fdb1341fc6c1f40b921a10dccd82665311e48a0384763"
  seed "$STAGE/w-body/lib/spec.alpha-0.5.238.jar" "org/clojure/spec.alpha/0.5.238/spec.alpha-0.5.238.jar" "94cd99b6ea639641f37af4860a643b6ed399ee5a8be5d717cff0b663c8d75077"
  seed "$STAGE/w-body/lib/core.specs.alpha-0.4.74.jar" "org/clojure/core.specs.alpha/0.4.74/core.specs.alpha-0.4.74.jar" "eb73ac08cf49ba840c88ba67beef11336ca554333d9408808d78946e0feb9ddb"
  seed "$STAGE/w-body/lib/asm-9.8.jar" "org/ow2/asm/asm/9.8/asm-9.8.jar" "876eab6a83daecad5ca67eb9fcabb063c97b5aeb8cf1fca7a989ecde17522051"
  seed "$STAGE/w-body/lib/jzlib-1.1.3.jar" "com/jcraft/jzlib/1.1.3/jzlib-1.1.3.jar" "89b1360f407381bf61fde411019d8cbd009ebb10cff715f3669017a031027560"
  SAY "S45 ok: 8 seed jars mirror-fetched + sha-verified (build-p4snap + build.sh fetch guards all hit)"
  touch "$H/.stage-45.done"
}

# ---------- S5: the full fixed build ----------
if [ ! -f "$STAGE/out-body/classes.wasm" ] || [ ! -f "$STAGE/out-body/manifest.json" ]; then
  SAY "S5 build (build-p4snap, HEAP=10g via the driver)"
  bash "$H/build-p4snap.sh" "$REPO" "$STAGE" "$SNAP_SRC" "$UP/resources" > "$H/build-p3.log" 2>&1
  BRC=$?
  grep -a 'manifest inputs\|BUILD-P4SNAP\|preflight' "$H/build-p3.log" | tail -5
  [ "$BRC" = 0 ] || FAIL "build-p4snap rc=$BRC (see build-p3.log + stage-snap2/build-body.log)"
  grep -aq "BUILD-P4SNAP DONE" "$H/build-p3.log" || FAIL "build log lacks BUILD-P4SNAP DONE"
fi
IMG="$STAGE/out-body/classes.wasm"
[ -f "$IMG" ] && [ -f "$STAGE/out-body/manifest.json" ] || FAIL "image or manifest missing after build"
SEV=$(grep -a -o 'severe[^0-9]*[0-9]*' "$STAGE/build-body.log" | tail -1)
BUILDMS=$(grep -a -o 'BUILD-MS [0-9]*' "$STAGE/build-body.log" | tail -1)
OUTLINED=$(grep -a -o 'outlined=[0-9]*' "$STAGE/build-body.log" | tail -1)
IMGSHA=$(sha256sum "$IMG" | cut -d' ' -f1); IMGSIZE=$(stat -c %s "$IMG")
SAY "S5 ok: image sha256=$IMGSHA size=$IMGSIZE $BUILDMS $OUTLINED $SEV"

# ---------- S6: snaprun SNAP=1 (the role miniature) ----------
SAY "S6 snaprun SNAP=1"
W6="$H/snaprun1"; mkdir -p "$W6"
cp "$STAGE/out-body/manifest.json" "$W6/pin-manifest.json"
PIN_MANIFEST="$W6/pin-manifest.json" ROUTE2_DIR="$REPO/multi-bodied/route2-teavm" SNAP=1 \
  "$NODE24/bin/node" --experimental-wasm-exnref \
  "$REPO/multi-bodied/teavm/jobs/p4-lazy/snaprun.mjs" "$IMG" "$W6/snapdir" \
  > "$W6/snaprun.log" 2>&1
SRC=$?
grep -a 'SNAP-MANIFEST\|COHOST-BOOT-MS\|500500\|DONE\|FAIL' "$W6/snaprun.log" | head -12
SAY "S6 snaprun rc=$SRC (full log: snaprun1/snaprun.log)"

# ---------- S7: the cold-start pair (interleaved, ROUNDS=4) ----------
SAY "S7 pair"
PATH="$NODE24/bin:$PATH" bash "$H/run-pair.sh" 4 > "$H/pair.log" 2>&1
PRC=$?
grep -a '^RUN\|^PAIR' "$H/pair.log"
UGATE=no
grep -al 'core/specs/alpha' "$H"/pair/run-*-scratch.log >/dev/null 2>&1 && UGATE=yes
MED=$(grep -a '^RUN' "$H/pair.log" | awk '{arm=""; boot=""; for(i=1;i<=NF;i++){if($i=="ARM")arm=$(i+1); if($i=="COHOST-BOOT-MS")boot=$(i+1)} if(boot!=""&&boot!="NONE") print arm, boot}' | sort | awk '{a[$1]=a[$1]" "$2; c[$1]++} END{for(k in a) print "BOOT-MS-VALUES "k" count="c[k]" values="a[k]}')
echo "$MED"

# ---------- RESULT ----------
echo "P3-RESULT-BEGIN"
echo "PIN $(git -C "$REPO" rev-parse HEAD)"
echo "IMAGE sha256=$IMGSHA size=$IMGSIZE $BUILDMS $OUTLINED $SEV"
grep -a 'manifest inputs' "$H/build-p3.log" | tail -1
echo "SNAPRUN rc=$SRC"
grep -a 'SNAP-MANIFEST OK\|COHOST-BOOT-MS\|DONE' "$W6/snaprun.log" | head -6
echo "PAIR rc=$PRC scratch-u-gated=$UGATE"
grep -a '^RUN' "$H/pair.log"
echo "$MED"
echo "P3-RESULT-END"
SAY "done"

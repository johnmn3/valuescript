# Lane U 3a venue prep (sourced by the late/jobs/*.sh runners). Derived from
# jobs/genresources-proof/run-lane-u6-dispatch-v4.sh (clone, toolchain, Maven
# mirror lib seed, gradle mirror init, fork jars), pointed at lane-m/teavm-u-repl-j6 (the 3a stage rebased on the J6 re-vendor).
# needs env: WORK (fresh dir), PIN (the commit the filing names). Sets REPO MB TVM LIBSRC NODEBIN FORK_CP.
set -u
BRANCH=${BRANCH:-lane-m/teavm-u-repl-j6}
REPO=$WORK/repo; MB=$REPO/multi-bodied; TVM=$MB/teavm
mkdir -p $WORK
say() { echo "[lane-u-repl $(date +%H:%M:%S)] $*"; }

# ---------- clone + pin ----------
if [ ! -d $REPO/.git ]; then
  git clone --depth 1 --branch $BRANCH https://github.com/johnmn3/atom.broker.git $REPO || { echo "PREFLIGHT-FAIL clone $BRANCH"; exit 3; }
fi
HEAD=$(git -C $REPO rev-parse HEAD)
echo "HEAD=$HEAD PIN=$PIN"
case "$HEAD" in "$PIN"*) echo PREFLIGHT-PIN-OK;; *) echo "PREFLIGHT-FAIL branch moved under the dispatch (HEAD $HEAD, filing pins $PIN) - stop and report"; exit 3;; esac

# ---------- vendored deps: eve/ and vendor/cohost/ are derived from deps.edn (scripts/vendor.py) ----------
if [ -f $REPO/scripts/vendor.py ]; then
  python3 $REPO/scripts/vendor.py > $WORK/vendor.log 2>&1; vrc=$?; tail -1 $WORK/vendor.log
  [ $vrc = 0 ] || { echo "PREFLIGHT-FAIL vendor rc=$vrc (log: $WORK/vendor.log)"; exit 3; }
  echo "PREFLIGHT-VENDOR-OK eve=$(cat $REPO/eve/EVE-PIN) cohost=$(cat $REPO/vendor/cohost/COHOST-PIN)"
fi

# ---------- toolchain: JDK 21 + Node 24 (install what's missing) ----------
JMAJOR=$(env -u JAVA_TOOL_OPTIONS javac -version 2>&1 | sed -E 's/^javac ([0-9]+).*/\1/')
if [ "$JMAJOR" != "21" ]; then
  if [ -x $HOME/opt/jdk-21/bin/javac ]; then export PATH=$HOME/opt/jdk-21/bin:$PATH
  else
    mkdir -p $HOME/opt
    curl -fsSL -o /tmp/jdk21.tar.gz "https://api.adoptium.net/v3/binary/latest/21/ga/linux/x64/jdk/hotspot/normal/eclipse" || { echo "PREFLIGHT-FAIL JDK21 download"; exit 3; }
    tar -xzf /tmp/jdk21.tar.gz -C $HOME/opt
    JDKDIR=$(ls -d $HOME/opt/jdk-21* | head -1); mv $JDKDIR $HOME/opt/jdk-21
    export PATH=$HOME/opt/jdk-21/bin:$PATH
  fi
fi
NODEBIN=node
if [ "$(node --version 2>/dev/null | cut -d. -f1)" != "v24" ]; then
  if [ ! -x $HOME/.local/node24/bin/node ]; then
    mkdir -p $HOME/.local
    curl -fsSL -o /tmp/node24.tar.xz "https://nodejs.org/dist/v24.4.1/node-v24.4.1-linux-x64.tar.xz" || { echo "PREFLIGHT-FAIL Node24 download"; exit 3; }
    tar -xJf /tmp/node24.tar.xz -C $HOME/.local && mv $HOME/.local/node-v24.4.1-linux-x64 $HOME/.local/node24
  fi
  NODEBIN=$HOME/.local/node24/bin/node
fi
echo "javac: $(env -u JAVA_TOOL_OPTIONS javac -version 2>&1)  node: $($NODEBIN --version)"
echo PREFLIGHT-TOOLS-OK

# ---------- lib set via Google's Maven Central mirror (429: wait + retry once) ----------
MVN_BASE=https://maven-central.storage-download.googleapis.com/maven2
fetch() { [ -f "$2" ] && return 0; mkdir -p "$(dirname "$2")"; curl -fsSL -o "$2" "$1" && return 0; echo "fetch failed once ($1) - waiting 120s, retrying"; sleep 120; curl -fsSL -o "$2" "$1"; }
LIBSRC=$WORK/libsrc; mkdir -p $LIBSRC
fetch $MVN_BASE/org/clojure/clojure/1.12.0/clojure-1.12.0.jar $LIBSRC/clojure-1.12.0.jar || { echo "PREFLIGHT-FAIL lib clojure"; exit 3; }
fetch $MVN_BASE/org/clojure/spec.alpha/0.5.238/spec.alpha-0.5.238.jar $LIBSRC/spec.alpha-0.5.238.jar || { echo "PREFLIGHT-FAIL lib spec"; exit 3; }
fetch $MVN_BASE/org/clojure/core.specs.alpha/0.4.74/core.specs.alpha-0.4.74.jar $LIBSRC/core.specs.alpha-0.4.74.jar || { echo "PREFLIGHT-FAIL lib core.specs"; exit 3; }
fetch $MVN_BASE/org/ow2/asm/asm/9.8/asm-9.8.jar $LIBSRC/asm-9.8.jar || { echo "PREFLIGHT-FAIL lib asm"; exit 3; }
fetch $MVN_BASE/com/jcraft/jzlib/1.1.3/jzlib-1.1.3.jar $LIBSRC/jzlib-1.1.3.jar || { echo "PREFLIGHT-FAIL lib jzlib"; exit 3; }
echo "lib set: $(ls $LIBSRC | tr '\n' ' ')"

prep_fork() {
  # ---------- gradle mirror route (v4 delta #2 verbatim) ----------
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
  if [ ! -f $TVM/fork/gradle/wrapper/gradle-wrapper.jar ]; then
    bash $TVM/fetch-fork-upstream.sh > $WORK/fetchfork.log 2>&1; echo "fetchfork rc=$? (log: $WORK/fetchfork.log)"
  fi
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
  [ -f $TVM/fork/core/build/libs/core-0.14.1-c1.jar ] || { echo "PREFLIGHT-FAIL fork jars missing after build (see $WORK/forkjars.log tail below)"; tail -20 $WORK/forkjars.log; exit 3; }
  FORK_CP=$($TVM/fork-classpath.sh $TVM/fork)
  echo FORKJARS-OK
}
seed_work() { # $1 = build.sh work dir: build.sh skips its own fetch on lib/.done
  mkdir -p $1/lib && cp $LIBSRC/*.jar $1/lib/ && touch $1/lib/.done
}

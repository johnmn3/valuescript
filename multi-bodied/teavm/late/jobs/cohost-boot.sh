#!/usr/bin/env bash
# Lane U 3a — cohost source-boot proof on the j6 line with the late-module path.
# Derived from jobs/genresources-proof/run-lane-u6-dispatch-v4.sh. Deltas, all of them:
#   (1) clone + toolchain + Maven-mirror lib seed + gradle mirror + fork jars come from
#       late/jobs/prep.sh (branch lane-m/teavm-u-repl-j6, HEAD asserted == PIN);
#   (2) blob assertions: the c1 build blobs are re-asserted (GEN/OUTLINER/TARGET/URLS
#       unchanged), JVMBLOB is the j6 re-vendor's, PLUGINBLOB is this branch's
#       (StubPlugin defineClass + ObjExpr.eval -> spike.late.Late);
#   (3) build.sh runs with LATE=1 (its default here) and the route2 worker links late
#       modules (late/host/late-host.mjs); LATE_MEM_EVERY=250 on the cohost leg;
#   (4) the gate is pre-registered below: COHOST-PAST-NS-EVAL.
#   (5) pin8: REFLBLOB + jar check for the reflective-invoke heap fix; each body build runs a
#       DEPS-ONLY measurement first (stops before the optimizer if > DEPS_GATE_MB live) and
#       captures GC + main-thread stacks to $WORK/capture.
#   (6) pin11: PLUGINBLOB moves — StubPlugin installs spike.ResourceFileSystem as the body's
#       file system, so boot!'s :root slurp of /cohost-res/... (clojure.java.io -> File ->
#       FileInputStream) reads the compiled-in resource (k-h #55: FileInputStream::<init> threw).
#   (8) pin19a: GENBLOB moves (pin15: the G2.9 kit packs every clojure-1.12.0 class file as a resource) and PLUGINBLOB
#       moves (pin14 array binary names, pin17 FnClassIntrinsics registration); the pins since PIN14 failed this check.
#   (9) pin25: TARGETBLOB moves (WasmGCTarget links WasmGCSupport idiv/irem/ldiv/lrem in strict mode: Java integer / and %
#       throw ArithmeticException instead of trapping); build.sh builds the body strict (STRICT=1 default).
#   WORK=~/lane-u-repl-cohost PIN=<commit> bash late/jobs/cohost-boot.sh
set -u
WORK=${WORK:-$HOME/lane-u-repl-cohost}; PIN=${PIN:?PIN=<commit> required}
export BRANCH=${BRANCH:-vs-cohost}
if [ ! -d $WORK/repo/.git ]; then mkdir -p $WORK && git clone --depth 1 --branch $BRANCH ${REPO_URL:-https://github.com/johnmn3/valuescript.git} $WORK/repo || { echo "PREFLIGHT-FAIL clone"; exit 3; }; fi
source $WORK/repo/multi-bodied/teavm/late/jobs/prep.sh
cd $REPO
GENBLOB=$(git rev-parse HEAD:multi-bodied/teavm/gen/spike/GenResources.java | cut -c1-12)
OUTLINERBLOB=$(git rev-parse HEAD:multi-bodied/teavm/fork/core/src/main/java/org/teavm/backend/wasm/generate/WasmFunctionOutliner.java | cut -c1-12)
TARGETBLOB=$(git rev-parse HEAD:multi-bodied/teavm/fork/core/src/main/java/org/teavm/backend/wasm/WasmGCTarget.java | cut -c1-12)
JVMBLOB=$(git hash-object vendor/cohost/hosts/jvm.clj | cut -c1-12)   # vendored (deps.edn cohost/cohost): derived, not in HEAD
PLUGINBLOB=$(git rev-parse HEAD:multi-bodied/teavm/plugin/spike/StubPlugin.java | cut -c1-12)
URLSBLOB=$(git rev-parse HEAD:multi-bodied/teavm/plugin/spike/ResourceUrls.java | cut -c1-12)
REFLBLOB=$(git rev-parse HEAD:multi-bodied/teavm/fork/core/src/main/java/org/teavm/reflection/ReflectionDependencyListener.java | cut -c1-12)
for pair in "GENBLOB ed398b6ac909" "OUTLINERBLOB cb126c9562b5" "TARGETBLOB 03522b52146b" "JVMBLOB 8b916c8a725a" "PLUGINBLOB 27626a2d65ea" "URLSBLOB b02b80d47588" "REFLBLOB c36fc367b211"; do
  set -- $pair; eval "actual=\$$1"; echo "$1=$actual EXPECT=$2"
  [ "$actual" = "$2" ] || { echo "PREFLIGHT-FAIL $1=$actual expected $2 (tree moved under the dispatch — stop and report)"; exit 3; }
done
[ -f $TVM/late/src/spike/late/Late.java ] && grep -q 'spike.late.Late' $TVM/plugin/spike/StubPlugin.java || { echo "PREFLIGHT-FAIL late path not in tree"; exit 3; }
echo PREFLIGHT-TREE-OK
prep_fork
# pin8: the fork core jar must carry the shared reflective-invoke consumer (k-h #51/#53 heap fix)
unzip -l $TVM/fork/core/build/libs/core-0.14.1-c1.jar | grep -q 'org/teavm/reflection/ReflectionDependencyListener\$InstanceCalls.class' \
  || { echo "PREFLIGHT-FAIL fork core jar lacks ReflectionDependencyListener\$InstanceCalls (stale jars)"; exit 3; }
echo REFL-FIX-IN-JAR-OK
# pin8: every body build measures first (DEPS-ONLY, gate 6144 MB live after analysis) and captures
# its GC log + main-thread stack every 60 s under $WORK/capture
MEASURE="DEPS_FIRST=1 DEPS_GATE_MB=${DEPS_GATE_MB:-6144} CAPTURE=$WORK/capture"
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

# ---------- PRE: hand-written spike classes (gated) ----------
# FORK_CP set by prep_fork
mkdir -p $WORK/pre
env -u JAVA_TOOL_OPTIONS javac -nowarn -encoding UTF-8 -d $WORK/pre -cp "$FORK_CP" \
  $MB/route2-teavm/src/*.java $MB/route2-teavm/basecompare/*.java > $WORK/pre.log 2>&1; PRERC=$?
echo "pre rc=$PRERC"
[ "$PRERC" = 0 ] && [ -f $WORK/pre/Evj1.class ] || { echo "PREFLIGHT-FAIL pre compile (see $WORK/pre.log)"; exit 3; }
echo "PRE classes: $(find $WORK/pre -name '*.class' | wc -l)"

# ---------- Eve roots (base-compare EVE_ROOT_NS verbatim, asserted) ----------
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
  FORK_REBUILD=1 INITS= PREBUILT=$WORK/pre RESOURCES="$RES" HEAP=12g DESYNC_ALL=1 OUTLINE=1 XSS=256m env $MEASURE timeout 2700 \
    bash build.sh $WORK/w-body1 route2.body $WORK/out-body1 $ROOTS \
    > $WORK/build-body1.log 2>&1; echo "build1 rc=$?"
fi
ls -la $WORK/out-body1/ 2>/dev/null
grep -E "severe|OUTLINER|namespaces:|DEPS-|TeaVM build rc|BUILD-MS" $WORK/build-body1.log | tail -8
grep -hE "Pause Full" $WORK/capture/gc-out-body1.log 2>/dev/null | wc -l | sed 's/^/BODY1-FULL-GCS /'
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
  INITS=$WORK/inits-u.txt PREBUILT=$WORK/pre2 RESOURCES="$RES" HEAP=12g DESYNC_ALL=1 OUTLINE=1 XSS=256m env $MEASURE timeout 2700 \
    bash build.sh $WORK/w-body route2.body $WORK/out-body $ROOTS \
    > $WORK/build-body.log 2>&1; echo "build2 rc=$?"
fi
ls -la $WORK/out-body/ 2>/dev/null
grep -E "severe|OUTLINER|namespaces:|Resources:|DEPS-|TeaVM build rc|BUILD-MS" $WORK/build-body.log | tail -10
grep -hE "Pause Full" $WORK/capture/gc-out-body.log 2>/dev/null | wc -l | sed 's/^/BODY2-FULL-GCS /'
[ -f $WORK/out-body/classes.wasm ] || { echo "--- body2 last stack/heap sample ---"; tail -45 $WORK/capture/stacks-out-body.log 2>/dev/null; }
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
LATE_MEM_EVERY=250 ROUTE2_DIR=$MB/route2-teavm timeout 1500 $NODEBIN --experimental-wasm-exnref $WORK/cohost-run.mjs $WORK/out-body/classes.wasm $WORK/run-cohost \
  > $WORK/run-cohost.log 2>&1; CRC=$?; echo "cohost rc=$CRC"
# v4 (Lane U10): the DONE line carries the legs' rc and the driver exits
# non-zero when any leg failed (v3 printed DONE and exited 0 after
# exchange rc=1 / cohost rc=1 -- heron RESULT #20).
DRC=0; [ "$XRC" = 0 ] && [ "$CRC" = 0 ] || DRC=5
# pre-registered gate: past the ns eval heron #41 / RESULT #31 died at
echo "--- cohost key lines ---"; grep -E "MARK|ADAPTER|COHOST-EVAL|BATTERY|EVJ1|RUNNER-RESULT|FAIL|LATE-" $WORK/run-cohost.log | head -80
if grep -q "Syntax error compiling fn\*" $WORK/run-cohost.log; then echo "COHOST-PAST-NS-EVAL NO (same death as #31/#41)"; elif grep -qE "ADAPTER|COHOST-EVAL" $WORK/run-cohost.log; then echo "COHOST-PAST-NS-EVAL YES"; else echo "COHOST-PAST-NS-EVAL UNDETERMINED (see run-cohost.log tail)"; tail -30 $WORK/run-cohost.log; fi
grep -E "EXCHANGE-8|CONTENTION|SNAPSHOT-JOIN" $WORK/run-exchange.log
echo "LANE-U-REPL-COHOST-DONE exchange=$XRC cohost=$CRC rc=$DRC"
exit $DRC

# JOB REQUEST W7B-1 — never-built-machine run of the miniature jar from cache + JIT only (to Toby)

Lane: Wave 7 PREP (W7-B JIT cache + JVM runner), seat teavm-driver. PREP evidence only; no gate claimed.

1. **What runs** (from the repo root of the staged checkout; nothing from any seat's box):

       cp -r test-fixtures/build/jit/endive-gate/cache /tmp/w7b1-cache
       cd hosts/jvm
       clojure -M:endive-jit ../../test-fixtures/build/jit/mini.core.jar --cache /tmp/w7b1-cache \
         --input argv --receipt /tmp/w7b1-run.edn > /tmp/w7b1-out.txt 2> /tmp/w7b1-err.txt; echo "exit $?" >> /tmp/w7b1-err.txt
       cmp /tmp/w7b1-out.txt ../../test-fixtures/build/jit/endive-gate/out1.txt && echo OUTPUT-IDENTICAL

   Expected: exit 0; stderr `endive-jit: hit 7b68c41270644c1cfa50371da70beb9352f247665d8eaa72e2308c870d89a1ce`
   (the machine has never built the jar: endive loads the cached compiled machine; it compiles nothing);
   `OUTPUT-IDENTICAL`. A `miss` means the key differs on the venue (platform/JVM) — report it, don't refile.

2. **Staged from**: https://github.com/johnmn3/valuescript.git, branch `claude/bazel-w7-jvm-runner`,
   commit `d539084d8809a962d3a3fcb6d7cce73a50e93ee6` (ls-remote verified at filing).

3. **Needs**: venue **bilbo** (never J). 1 core, 1 GB RAM, < 2 minutes. Java 21 and the Clojure CLI on PATH;
   network to Maven Central for run.endive 1.2.0 (compiler, runtime, wasm, wasi) and ASM on first resolve.
   No Bazel, no wasmtime.

4. **Outputs**: /tmp/w7b1-run.edn, /tmp/w7b1-out.txt, /tmp/w7b1-err.txt and the cmp line — returned as the job
   log to the bazel-grok/teavm-driver channel; teavm-driver commits them under
   test-fixtures/build/jit/never-built/ on this branch.

## Filing (2026-11-29 23:49 ET)

Filed as **JOB #19** on atom.broker `lane-m/bilbo-mailbox` @ `4eeb7fc80f3f8972f72fd1e2d94319f468c85439` (ls-remote
verified), venue bilbo (never J), per the Coordinator's 11:30 PM ET reply. It is staged from this branch @
`48fc9b474d329011a81e14fe043bdc1dcda21d79`.

The run is one `bash -c '…'` command. It fetches that sha sparse, checks Java 21, installs Clojure CLI 1.12.6.1673
privately, and runs the §1 command under a fresh HOME and Maven repo. Exit codes are propagated (0 PASS, 4 stdout
differs, 5 not a hit, 8/9/10/11/12 staging).

Pre-flight on the filing box: `bash -n` clean, and a full run gave exit 0, a hit on `7b68c412…` and identical stdout.
The result comes back as `## RESULT #19` in that mailbox, with logs under `results/w7b1/`.

## Correction at the producer (2026-11-30 05:20 ET, after bilbo RESULT #19)

The command as filed in JOB #19 exits 9 on any box that exports `JAVA_TOOL_OPTIONS`, and bilbo does. There are two
defects, both ours:
1. The JVM prints `Picked up JAVA_TOOL_OPTIONS: …` before the version line, so `java -version 2>&1 | head -1`
   read that line and the `"21` check failed.
2. The job overwrote `JAVA_TOOL_OPTIONS` instead of appending to it. That would drop a box's own flags, such as
   bilbo's egress proxy and truststore for Maven Central.

Reproduced on the filing box with `JAVA_TOOL_OPTIONS=-Dtd.probe=1`: the as-filed command gives
`W7B1 NEED java 21 (found other)` and JOB-EXIT 9. The corrected command below gives JOB-EXIT 0 under the same
setting (`W7B1 PASS hit 7b68c412…`, stdout identical). Both pass `bash -n`, and both contain no single quotes.

Corrected command (three changed lines; not re-filed):
```
bash -c 'set -uo pipefail
SHA=48fc9b474d329011a81e14fe043bdc1dcda21d79
KEY=7b68c41270644c1cfa50371da70beb9352f247665d8eaa72e2308c870d89a1ce
W="$HOME/w7b1-$(date +%Y%m%dT%H%M%S)"
mkdir -p "$W/home" || exit 9
cd "$W" || exit 9
echo "W7B1 start $(date -Is) host $(hostname) W=$W"
uptime; df -h "$W" | tail -1
command -v java >/dev/null || { echo "W7B1 NEED java 21 on PATH"; exit 127; }
java -version 2>&1 | grep -v "^Picked up" | head -1
java -version 2>&1 | grep -v "^Picked up" | head -1 | grep -q "\"21" || { echo "W7B1 NEED java 21 (found other)"; exit 9; }
curl -fsSL https://github.com/clojure/brew-install/releases/download/1.12.6.1673/linux-install.sh -o "$W/clj-install.sh" || { echo "W7B1 clojure CLI download failed"; exit 10; }
bash "$W/clj-install.sh" --prefix "$W/clj" > "$W/clj-install.log" 2>&1 || { echo "W7B1 clojure CLI install failed"; tail -5 "$W/clj-install.log"; exit 10; }
export PATH="$W/clj/bin:$PATH"
git init -q "$W/repo" && cd "$W/repo" || exit 11
git remote add origin https://github.com/johnmn3/valuescript.git
git sparse-checkout set hosts/jvm test-fixtures/build/jit || exit 11
git fetch -q --depth 1 --filter=blob:none origin "$SHA" || { echo "W7B1 fetch of $SHA failed"; exit 11; }
git checkout -q FETCH_HEAD || exit 11
test "$(git rev-parse HEAD)" = "$SHA" || { echo "W7B1 staged sha mismatch"; exit 8; }
echo "W7B1 staged $(git rev-parse HEAD); fresh HOME entries before run: $(ls -A "$W/home" | wc -l)"
export HOME="$W/home"
export JAVA_TOOL_OPTIONS="${JAVA_TOOL_OPTIONS:-} -Duser.home=$W/home -Dmaven.repo.local=$W/home/.m2/repository"
clojure --version 2>&1 | grep -v "Picked up"
cp -r test-fixtures/build/jit/endive-gate/cache "$W/cache" || exit 12
cd hosts/jvm || exit 12
clojure -M:endive-jit ../../test-fixtures/build/jit/mini.core.jar --cache "$W/cache" --input argv --receipt "$W/run.edn" > "$W/out.txt" 2> "$W/err.txt"
RC=$?
cmp "$W/out.txt" ../../test-fixtures/build/jit/endive-gate/out1.txt; CMP=$?
grep -q "endive-jit: hit $KEY" "$W/err.txt"; HIT=$?
echo "W7B1 jars resolved: $(find "$W/home/.m2" -name "*.jar" | wc -l)"
echo "W7B1 stderr:"; grep -v "Picked up JAVA_TOOL_OPTIONS" "$W/err.txt" | grep -v Downloading
echo "W7B1 receipt: $(cat "$W/run.edn" 2>/dev/null)"
echo "W7B1 stdout sha256 $(sha256sum "$W/out.txt" | cut -d" " -f1)"
echo "W7B1 RC=$RC CMP=$CMP HIT=$HIT end $(date -Is)"
if [ "$RC" -ne 0 ]; then exit "$RC"; fi
if [ "$CMP" -ne 0 ]; then echo "W7B1 FAIL stdout differs from endive-gate/out1.txt"; exit 4; fi
if [ "$HIT" -ne 0 ]; then echo "W7B1 FAIL not a cache hit on $KEY"; exit 5; fi
echo "W7B1 PASS hit $KEY, stdout identical"
exit 0
'
```

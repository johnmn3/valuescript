# JOB REQUEST W7B-1 — never-built-machine run of the miniature jar from cache + JIT only (to Toby)

Lane: Wave 7 PREP (W7-B JIT cache + JVM runner), seat teavm-driver. PREP evidence only; no gate claimed.

1. **What runs** (from the repo root of the staged checkout; nothing from any seat's box):

       cp -r test/fixtures/build/jit/endive-gate/cache /tmp/w7b1-cache
       cd src/hosts/jvm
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
   test/fixtures/build/jit/never-built/ on this branch.

## Filing (2026-11-29 23:49 ET)

Filed as **JOB #19** on atom.broker `lane-m/bilbo-mailbox` @ `4eeb7fc80f3f8972f72fd1e2d94319f468c85439` (ls-remote
verified), venue bilbo (never J), per the Coordinator's 11:30 PM ET reply. It is staged from this branch @
`48fc9b474d329011a81e14fe043bdc1dcda21d79`.

The run is one `bash -c '…'` command. It fetches that sha sparse, checks Java 21, installs Clojure CLI 1.12.6.1673
privately, and runs the §1 command under a fresh HOME and Maven repo. Exit codes are propagated (0 PASS, 4 stdout
differs, 5 not a hit, 8/9/10/11/12 staging).

Pre-flight on the filing box: `bash -n` clean, and a full run gave exit 0, a hit on `7b68c412…` and identical stdout.
The result comes back as `## RESULT #19` in that mailbox, with logs under `results/w7b1/`.

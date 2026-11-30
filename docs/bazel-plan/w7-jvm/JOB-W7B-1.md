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

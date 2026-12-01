# JOB REQUEST FS-1 — the front-store objects for darwin_arm64 (compiled-hosts)

To: Toby (JOB-QUEUE.md format, toby/bazel-plan docs/bazel-plan/JOB-QUEUE.md). Receipt request; the lane does not wait.

1. **What runs** (macOS arm64, from an empty directory; `$SHA` is the branch tip named in the filing entry):

   ```
   git clone https://github.com/johnmn3/valuescript.git fs && cd fs && git checkout "$SHA"
   (cd spike/chicory-selfhost/aot && mkdir -p out && cc -o out/build build.c && out/build)
   A=spike/chicory-selfhost/aot/out
   $A/vs-aot --law > ../fs-law.txt                                     # tid, cache, darwin-aarch64.<recipe8>
   # PRODUCE (java on PATH): a fresh cache; the first `vs -e` builds every object a fresh clone's first run needs
   VS_AOT_CACHE=$PWD/../fs-produce bin/vs -e "(+ 1 2 3)" > ../fs-produce.out 2> ../fs-produce.err
   # THE STORE: every module.so of that cache at <key>/<HOST>.<recipe8>/module.so (vs-aot.c:921–955's layout)
   (cd ../fs-produce && for o in */darwin-aarch64.*/module.so; do mkdir -p ../fs-store/$(dirname $o) && cp $o ../fs-store/$o; done)
   (cd ../fs-store && shasum -a 256 */*/module.so && stat -f '%z %N' */*/module.so) > ../fs-manifest.txt
   # GATE (no java): JAVA/JAVAC name a program that fails, and PATH has no JDK (macOS /usr/bin/java is a stub)
   time env JAVA=/usr/bin/false JAVAC=/usr/bin/false VS_AOT_CACHE=$PWD/../fs-gate VS_AOT_STORE=$PWD/../fs-store \
     bin/vs -e "(+ 1 2 3)" > ../fs-gate.out 2> ../fs-gate.err
   cat ../fs-gate.out                                                  # expect: 6
   grep -c 'from store' ../fs-gate.err; ls ../fs-gate/*.failed 2>/dev/null   # expect: hits, and no .failed
   ```

2. **Staged from**: johnmn3/valuescript `bazel-grok/compiled-hosts-front-store` at the sha in the filing entry
   (ls-remote verified at filing).
3. **Needs**: a darwin_arm64 machine (John's Mac or a mac venue; not hatch, not the compiled-hosts box), Xcode CLT `cc`,
   JDK 21 for the produce step only, `curl`, `git`. ~4 cores; ~20–30 min (the produce step builds the builder and two
   front objects: ~2 min each on 8 cores for the front, more for the builder). ~1 GB scratch.
4. **Outputs**: `fs-law.txt`, `fs-manifest.txt`, `fs-gate.out`, `fs-gate.err`, the `time` line; posted back in the
   compiled-hosts mailbox. Optionally the `fs-store/` tree as an artifact (not committed; see FRONT-STORE.md §5).
   PASS: `fs-gate.out` is `6`, `fs-gate.err` shows `fetched module … from store` and no object build.

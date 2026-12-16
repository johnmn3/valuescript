# Unit 6 receipt, 2026-12-12 (evening): re-derivation at main's pin, and the emit-c classes' publish

The box: 8-core Xeon, 16 GB; main at 3298335813a (pair 3d8cfced, packs of key cfadd924e871e41d). Times ET.

## 1. Finding: the first `vs -e` on a fresh worktree took 43 s

A fresh worktree of main, the shared ~/.cache/vs present: `time bin/vs -e '(+ 1 2)'` printed
`vs: 1/2 \`vs -e\` evaluator ... done (2 s)` and `vs: 2/2 \`vs\` REPL start ... done (34 s)`, real 43.1 s (8:1x PM).
The next three took 0.03 s each. John's rule is <= 50 ms for the first `vs -e` on a fresh install. The coordinator takes
it into the release prep (out/u6.md, 11:20 PM). NOT VERIFIED: whether the 34 s is the same on an empty ~/.cache.

## 2. Defect: an empty emit-c classes directory failed every build (rc 72)

- Seen 8:16-8:31 PM: every `bin/vs test`, `bin/vs prove` and `bin/vs recheck` at main's pin failed rc 72. A module's
  build.log: `vs-aot: the emitter's classes compiled (~/.cache/vs/aot/.toolchain/emit-c-031264b9c7208870)` then
  `Error: Could not find or load main class spike.modc.ModC`. That directory was empty (made 7:23 PM).
- Cause, vs-aot.c emit_c: the classes are needed when `spike/modc/ModC.class` is missing, but published only
  `if (!exists(cls))`. With the directory present and empty, each build compiled ModC, skipped the rename, removed
  its copy, and ran java on an empty class path. The translator's ModI classes had the same test.
- Re-derived 11:2x PM at the same pin, in a private cache: `VS_AOT_CACHE=<fresh>` with only
  `.toolchain/emit-c-031264b9c7208870` made empty and the jar copied in; `bin/vs run` of a two-line program: both its
  modules `build failed`, build.log as above, the directory still empty after.
- Fix at the producer: `publish_dir` (vs-aot.c) publishes when the marker class is missing: rename over an empty
  directory, or move a partial one aside first; a publisher that won meanwhile is kept. emit_c and the translator use it.
- Test: `src/engine/aot/test/emit-cls.c` (`cc -Wno-format-truncation -o <aot>/out/emit-cls-test <aot>/test/emit-cls.c
  && <aot>/out/emit-cls-test`). With the fix: 9 passed, 0 failed. Against the old vs-aot.c (publish_dir stubbed to 1,
  so only check 2 is meaningful): emit_c over the empty directory fails, a `<key>.failed` is kept, no class is
  published. Main gets the fix only with a pack (the coordinator's landing).
- Left over, NOT fixed here: modules that failed this way between 7:23 and 11:18 PM keep a `<key>.failed` in the
  shared cache, so they are not rebuilt without `VS_AOT_RETRY=1`.

## 3. Unit 6's tests at main's pin (single tests, VS_AOT_JOBS=1, a private VS_AOT_CACHE)

| test | result | wall | load |
| --- | --- | --- | --- |
| vsm_kernel_test | 40 passed, 0 failed | 176 s | high |
| vsm_model_test | 120 passed, 0 failed | 125 s | high |
| vsm_translate_test | 41 passed, 0 failed | 71 s | 3-4 (a first try at load 150+ hit the 120 s cap) |
| vsm_theorems_test | 14 passed, 0 failed | 432 s | 2-4 |
| vsm_differential_test | not yet read: under `vs test` the 600 s cap at load 4-8; under `bin/vs run` the C emitter ran out of its 2,944 MB heap | | |

prove, recheck and vsm_recheck_test are queued on /workspace/bigjob.lock.

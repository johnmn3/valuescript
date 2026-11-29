# W3-A fixture workspace skeleton

Overlay these files onto `test-fixtures/build/mini` from
`claude/bazel-w3-fixture` @ `773b899840df003b7b93ebabad780344fab10043`.
Do not edit anything under `bazel/gen/`.

1. Copy `MODULE.bazel`, `BUILD.bazel`, `.bazelrc`, `.bazelversion` into that
   directory.
2. Replace `RULES_VS_DIR` and `VS_TREE_DIR` in `MODULE.bazel` with the
   checkout of `bazel-grok/compiled-hosts-rules-vs` @
   `18af9626e387b4b222ee45bc14eb3bd9ead9fba4` (`.../bazel/rules_vs` and the
   checkout root).
3. Replace `WASMTIME_DIR` in `.bazelrc` with `dirname "$(which wasmtime)"`.
   On J set `--action_env=HOME=/home/john`.
4. Copy `docs/w3a-venue-prep/policy/bazelrc.venue.fragment` to
   `.bazelrc.venue` (J paths, including
   `--output_base=/home/john/j/bazel-out/ob-vs-mini` and `--disk_cache`).
5. Warm up `term/hosts/c/vs-embed` in the rules_vs checkout *before* the
   first Bazel run (it is a tool input of `@vs`). See J-FIXTURE-JOB.md.

A second `bazel build` of `//bazel/gen/src/mini:mini.core` and
`//bazel/gen/src/mini:mini.app` after `bazel clean`, and a rebuild on a
fresh output base with the same `--disk_cache`, should report all disk
cache hits — once the VS worker can actually see `src/mini/core.cljc`.
On the grok-box rehearsal the worker failed twice with
`ERROR src/mini/core.cljc (No such file or directory)` because the
wasmtime preopen maps the execroot to `/vs1-cwd`, not `/`. See
`docs/w3a-venue-prep/FIXTURE-REHEARSAL.md`.

# J "src/mini/core.cljc (No such file or directory)": repro and fix (box, 2026-11-29 ~13:03 ET)

The execroot is box scratch, laid out the way Bazel stages it, with the cwd at the execroot:
- `src/mini` is a symlink to an absolute path (test-fixtures/build/mini/src/mini).
- `external/rules_vs+/tools/worker.vs` is a symlink; `tools/rvs/` is copied; `external/+vs+vs/tree_sha.txt` is a symlink.
- Under `bazel-out/k8-fastbuild/bin/bazel/gen/src/mini/<name>.vs_inputs/...` are real-file copies, standing in
  for defs.bzl `_guest_copy` (expand_template). Those were made with cp on the box, since there's no Bazel here.

Each target has two flag files under `params/`:
- `<name>.before.params` is 18af9626's arg shape: the symlinked inputs passed directly.
- `<name>.params` is the fixed shape: `--src <copy> --src-path <short_path>`.

Runs:
- `worker-run.log` and `worker-responses.jsonl` come from one persistent `bin/vs run external/rules_vs+/tools/worker.vs --persistent_worker`
  fed `requests.jsonl`. Request 1 is the before shape and gives ERROR; requests 2–7 are the after shape, run twice. One pid.
- `oneshot.log` is the non-worker path, before and after.
- `harness.log` is key_harness with engine-a = `engine-a-bin/` (the outputs of that run) and ds-lanes' table at 7848c9431a. Result: three-way PROVEN.

Earlier discriminator (same session): the unfixed worker with REAL files reads fine. That held under raw
`wasmtime run --dir <x>/external/rules_vs+/tools::/ --dir <x>::/vs1-cwd` and under `bin/vs run`. With `src/mini`
symlinked to an absolute path, both give exactly J's error.

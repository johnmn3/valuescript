# JOB REQUEST W4-B-2 — :lpy spawn grant receipt

Status: receipt request, not a blocker.
Lane: `claude/bazel-w4-basilisp-grant` (cut from `claude/bazel-w4-basilisp` @ `733f486577`).
Ruling: John's 2026-11-29 6:24 PM ET shared-runtime capability ruling (Toby, `toby/coordinator-updates` @ `6279f59c64`).

## What to confirm on J

1. The rehearsal ceiling map is on file and equals prove-module over `python.wasm` (or the checked-in `test-fixtures/lpy-grant/python-imports.wasm` import trace): 42 preview1 imports, 0 unknown, 14 interfaces. File: `docs/bazel-lanes/w4-basilisp/evidence/python.wasm-ceiling.edn` for digest `739110bcce69…`.
2. The official `:lpy` spawn grant for `//:mini_paths` is the 5-name budget, not widened to 14. File: `docs/bazel-lanes/w4-basilisp/spawn-grant.edn`.
3. `lpy_action.sh` instantiates with that grant (default on). A `python.wasm -c pass` or the `mini_paths` compile **traps** at `environ_sizes_get` (`wasi:cli/environment`) from `__wasilibc_initialize_environ_eagerly` ← `__wasm_call_ctors` ← `_start`. This is the expected hard error, not a ticket to widen the grant.
4. The canonical venue blob `9a78637e…` still is not proven on the box. If J has the blob, a prove-module dump of its import section would fill `docs/bazel-lanes/w4-basilisp/evidence/python.wasm-ceiling-9a78637e.edn`.

`LPY_GRANT=off` is diagnostic only and must not be used to package.

## Not requested

Rebuilding CPython, widening the budget, or merging this branch.

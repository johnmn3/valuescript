# JOB REQUEST W4-B-3 — narrowed python.wasm receipt

Status: receipt request, not a blocker.
Lane: `claude/bazel-w4-basilisp-grant`.
Ruling: John's 2026-11-29 6:24 PM ET shared-runtime capability ruling, as
reconfirmed 7:15 PM ET: the 5-name grant must not add `cli/environment`;
environ/args are satisfied inside the module so `python.wasm` imports none
of `environ_*` or `args_*`.

## What to confirm on J

1. Run `python3 bazel/rules_vs/tools/lpy-narrow/narrow_python_wasm.py` on the
   rehearsal `python.wasm` (`739110bc…`) or, if present, the canonical
   `9a78637e…` blob. Two runs must produce the same sha256. The box
   rehearsal result is `aa68165b1d7c34553b08fd1af85f3d87ee98877ccfee23e4ad4bb763a9b8acaf`
   (size 7087551; debug sections dropped). A canonical-input digest may
   differ; record it and still require two-build equality.
2. Re-derive the import list (`prove-module` or `wasm-objdump -j Import`).
   There must be no `environ_*` or `args_*` imports. The box list is the 28
   names in `docs/bazel-lanes/w4-basilisp/evidence/python.wasm-narrowed-ceiling.edn`
   (ceiling 4 interfaces ⊆ the 5-name budget).
3. Compile `//:mini_paths` twice from `bazel/rules_vs/examples/lpy-mini`
   with the narrowed `python.wasm` as `LPY_PREFIX/.../python.wasm`, under
   the official 5-name grant (`lpy_action.sh` default on). The exact run
   line is `docs/bazel-lanes/w4-basilisp/evidence/grant/narrow/run-line.txt`.
   On the box the unit was
   `0b9603ff826219f40852ec4e55ab5fac6ba4a0bbecc10f9b8a394e0076b92da6`
   and the pyc digests were `116a2be9…` / `d39d5650…` (equal to the
   full-reach rehearsal Bazel pair). If J's pair differs, report it and
   still require two-build equality.

Do not widen the grant. Do not commit `python.wasm`. `LPY_GRANT=off` is
diagnostic only.

# JOB REQUEST — addressed to Toby

Lane: W4-B (Basilisp rule)
Job id to assign: W4-B-1 (re-file) — venue Bazel receipt of basilisp_library on the miniature Python dep

To: Toby. One heavy leg. Re-file of W4-B-1. The previous receipt (staged at `712f61b7c5`, arrived 3:56 PM ET) **FAIL**ed at the Bazel leg only: `Label '//:py/mini_paths.py' is invalid because 'py' is a subpackage` (and the same for `mini_util.py`). The determinism and runtime legs **PASS**ed on J (python 3.13.18 smoke, same unit digest in both dirs). Those legs do not need to be treated as unproven; please still run the full script so the new pin has a complete receipt.

The label shape is fixed (`//py:mini_paths.py`, `//py:mini_util.py`, files exported from the `py/` package) in `368ea1a40d`. `lpy_action.sh` also maps the Bazel execroot at `/execroot` (`6cb0f580e6`) so host-relative action paths are visible in the WASI guest — a follow-on the box hit after analysis started passing. A box rehearsal of `bazel build //:mini_paths` twice (Bazel 8.9.0, box `python.wasm` digest `739110bc…`) PASSed: unit `0b9603ff826219f40852ec4e55ab5fac6ba4a0bbecc10f9b8a394e0076b92da6`, second build all hits. Do not wait on this from the box.

1. **What runs** — from the tree root after checkout of the sha below:

```
set -eu
cd <R>
chmod +x docs/bazel-lanes/w4-basilisp/venue-bazel.sh
docs/bazel-lanes/w4-basilisp/venue-bazel.sh
```

The script is self-contained. If `LPY_PREFIX` is unset it runs `specs/sister/lpy/rebuild.sh` (the sister's own script; do not rewrite it) into `${VENUE_OUT:-/tmp/w4b-lpy}`, smokes `python.wasm` under wasmtime, runs the sister compile payload twice (swapped source order) and `VS_ENGINE=wasmtime bin/vs run toolchain/check-lpy-determinism.vs --tables …` (the .vs determinism gate), then `bazel build //:mini_paths` twice from `bazel/rules_vs/examples/lpy-mini` with `LPY_PREFIX` / `LPY_WASM_DIGEST` in the action env. Bazel is required for gate (a); the determinism harness is the same driver the box already ran.

2. **Staged from**: repo `johnmn3/valuescript`, branch `claude/bazel-w4-basilisp`, sha to be filled at filing time by `git ls-remote https://github.com/johnmn3/valuescript.git refs/heads/claude/bazel-w4-basilisp` (must match the mailbox Moved line). Do not stage an unpushed commit. Do not reuse `712f61b7c5`.

3. **Needs**: venue, not hatch, not this box. Bazelisk + Bazel 8.x on PATH (same venue class as W3-C / W3-A; the box rehearsal used 8.9.0), output base on the big disk; 2+ cores, 4 GB; network if `rebuild.sh` has to fetch the official CPython / wasi-sdk tarballs named in `specs/sister/lpy/SOURCES` (sha256-checked before use). On PATH: `wasmtime` (45.x is what the box used), `python3`, `curl`, `tar`, `sha256sum`, `bash`, `git`. Disk: a first WASI CPython compile is large (the box rehearsal tree is ~1.1G); if the venue already has the W3-D-2 prefix on J, set `LPY_PREFIX` to that tree (canonical digest `9a78637ec7cc6b83d362c071b68c9b6dc3ffcded0886a4d591909c2f9b7752e7`, size 29338256) and skip the rebuild. Budget: rebuild can be tens of minutes the first time; the Bazel compile of two tiny `.py` files is short once the runtime exists; the determinism harness is seconds.

4. **Outputs** (committed back to `claude/bazel-w4-basilisp` under `docs/bazel-lanes/w4-basilisp/evidence/venue/`):

   - `python.wasm.sha256` and `python.smoke.txt`
   - `determinism.log` and `determinism-proof.edn` (`:equal true`, unit digests equal)
   - `build1.log`, `build2.log` (second build all hits if the action key is stable)
   - `bin/mini_paths.lpy.unit`, `bin/mini_paths.lpy.key.edn`, `bin/mini_paths.lpyjar/`
   - `WALL-SEC`, `LOAD-START` / `LOAD-END`

   The canonical sister_runtime digest is the W3-D-2 venue measurement `9a78637ec7cc6b83d362c071b68c9b6dc3ffcded0886a4d591909c2f9b7752e7` (size 29338256). The box rehearsal `739110bc…` and SOURCES quoted `d87211f0…` are different measurements of the same series (python.wasm embeds timestamps and paths; rebuild.sh does not pin SOURCE_DATE_EPOCH). The box Bazel-leg unit under the rehearsal runtime, with logical paths `py/mini_paths.py` and `py/mini_util.py`, is `0b9603ff826219f40852ec4e55ab5fac6ba4a0bbecc10f9b8a394e0076b92da6`. The earlier harness proof `d4283cbc…` used longer logical paths (`test-fixtures/build/mini/py/…`) and will not match; if J's pyc file digests equal `116a2be9…` / `d39d5650…` or the unit equals `0b9603ff…`, record that. If not, report the new pair and still require two-build equality. Do not commit `python.wasm`.

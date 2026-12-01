# W4-B Basilisp rule — REPORT

Lane: W4-B (Basilisp rule)
Branch: `claude/bazel-w4-basilisp`
Date: 2026-11-29 (America/New_York)

## Merges (2:21 PM ET onward)

- Integration tip `claude/zealous-lamport-t99phl` @ `3f0f0278fd` merged (merge, not rebase) as `1ec6a68ff3` (clean ort).
- Coordinator 2:14 pin `bazel-grok/compiled-hosts-rules-vs` @ `93460877b5` merged as `5a9ba9ca51` (clean ort; descendant of `d8df138fed`).
- Coordinator 2:14 pin `claude/bazel-w3-sisters` @ `6d298591c7` folded as `bb5a2fe8d1` by path-checkout of `lanes/sister-runtimes` (merge-base with this lane is still empty: `73d90e16ec^` is not walkable; an `--allow-unrelated-histories` merge would collide two complete trees). Includes the W3-D-2 venue receipt.

## python.wasm digests — measured discrepancy

Canonical sister_runtime artifact: the W3-D-2 venue measurement on J.

| Kind | sha256 | size | provenance |
|---|---|---|---|
| venue (canonical) | `9a78637ec7cc6b83d362c071b68c9b6dc3ffcded0886a4d591909c2f9b7752e7` | 29338256 | J, 2:00–2:04 PM ET, WALL-SEC 221, folded from `6d298591c7`. Blob is on J, not this box. |
| box rehearsal | `739110bcce69adef1cfb2f8776ca98284848ba58b3a208d21140daaa87dcfa00` | 29336504 | W3-D box rehearsal 12:31 PM ET; used for box compiles, traces, the determinism proof, and the 4:42 PM ET Bazel-leg rehearsal. |
| SOURCES quoted | `d87211f0d557c02247eb6c1ebefa45d1e8c0d1e13c35914a754446d9eadd0868` | (unmeasured here) | `specs/sister/lpy/SOURCES`. |

None of the three match. `rebuild.sh` does not pin `SOURCE_DATE_EPOCH` or the build path, and `python.wasm` embeds `__DATE__`/`__TIME__` and absolute paths, so a box rebuild is not expected to reproduce `9a78637e…`. A from-scratch rebuild was not started. Pin: `docs/bazel-lanes/w4-basilisp/wasm-cpython-pin.edn`. The W4-B-1 re-file on J used the canonical `9a78637e…` blob; the pyc and unit digests still matched the box rehearsal that used `739110bc…` — the runtime-digest discrepancy did not change those products.

## W4-B-1 receipt (J) and label defect

Coordinator reply 4:15 PM ET: W4-B-1 receipt arrived at 3:56 PM in Toby's mailbox. **FAIL at the Bazel leg** — a label defect in the example BUILD at `712f61b7c5`. **Determinism and runtime legs PASS on J** (python 3.13.18 smoke, same unit digest in both dirs).

Re-derived on the box from that pin, Bazel 8.9.0, `//:mini_paths` in `bazel/rules_vs/examples/lpy-mini`:

```
ERROR: .../examples/lpy-mini/BUILD.bazel:7:17: Label '//:py/mini_paths.py' is invalid because 'py' is a subpackage; perhaps you meant to put the colon here: '//py:mini_paths.py'?
ERROR: .../examples/lpy-mini/BUILD.bazel:7:17: Label '//:py/mini_util.py' is invalid because 'py' is a subpackage; perhaps you meant to put the colon here: '//py:mini_util.py'?
```

Cause: `srcs = ["py/mini_paths.py", "py/mini_util.py"]` is `//:py/…`. The example workspace symlinks `py/` to `test-fixtures/build/mini/py`, which has a `BUILD.bazel`, so `py` is a subpackage. Fix (not a generator): `368ea1a40d` — `srcs = ["//py:mini_paths.py", "//py:mini_util.py"]` and `exports_files` in `py/BUILD.bazel`.

After the label fix, analysis passed; the compile action then failed once with `missing source: bazel-out/.../mini_paths.lpy_inputs/py/mini_paths.py` (the files existed on the host; the WASI guest had not preopened the execroot). Fix: `6cb0f580e6` — `lpy_action.sh` maps the execroot at `/execroot` and rewrites host-relative path flags. Absolute guest paths (`/work`, `/out`) used by the determinism harness are unchanged.

## Box rehearsal of the Bazel leg (4:42 PM ET)

On this box, never John's Mac. Bazelisk + Bazel 8.9.0, `LPY_PREFIX` = the box rehearsal tree (digest `739110bc…`), `VS` / wasmtime 45.0.1. `bazel build //:mini_paths` twice from `bazel/rules_vs/examples/lpy-mini` with the venue-script action env and `--strategy=BasilispLibrary=standalone`.

- Build 1: PASS, 2.677s. Unit digest `0b9603ff826219f40852ec4e55ab5fac6ba4a0bbecc10f9b8a394e0076b92da6` (logical paths `py/mini_paths.py` + `py/mini_util.py`; file digests `116a2be9…` and `d39d5650…`). This unit digest differs from the harness proof `d4283cbc…` because the logical paths differ (`test-fixtures/build/mini/py/…` vs `py/…`); two-build equality is what the Bazel leg requires.
- Build 2: PASS, 0.134s, all hits (`3 action cache hit, 1 internal`).

## W4-B-1 re-file receipt (J, 5:27 PM ET) — RAN / PASS

Toby, `toby/coordinator-updates` @ `ba3746996f`. Staged fresh on J at `claude/bazel-w4-basilisp` @ `d2407be5172b903b1649d58bd57120c73762501d` (ls-remote verified; `712f61b7c5` not reused). `venue-bazel.sh` run as written against J's W3-D-2 prefix (`LPY_PREFIX`/`LPY_SITE`; rebuild skipped). WALL-SEC 14. Record on J: `~/workspace/bazel-vs-impl/lanes/venue-bazel/W4B1-RERUN.md`. Evidence was left in the venue checkout under `docs/bazel-lanes/w4-basilisp/evidence/venue/` and was not committed back.

- **Runtime leg PASS:** `python.wasm` sha256 `9a78637ec7cc6b83d362c071b68c9b6dc3ffcded0886a4d591909c2f9b7752e7` (canonical W3-D-2, 29,338,256 bytes), smoke 3.13.18.
- **Determinism leg PASS:** unit `d4283cbc66a7ef3c462bbb29d39c6ca9275939a1225c77caed4e85b04a2d0c18` in both insertion orders (`check-lpy-determinism: DETERMINISM OK d4283cbc…`). Matches the box harness proof.
- **Bazel leg PASS** (the leg that failed at `712f61b7c5`): loading passes with the fixed `//py:` labels; build1 ran the lpy leg locally, unit `0b9603ff826219f40852ec4e55ab5fac6ba4a0bbecc10f9b8a394e0076b92da6` — exactly the box prediction — with pyc digests `116a2be9…` / `d39d5650…` matching the box pair; build2 all cache hits. Two-build equality holds.

The box/venue `python.wasm` digest discrepancy (box rehearsal `739110bc…`, size 29,336,504, vs canonical `9a78637e…`, size 29,338,256) **did not change the pyc or unit digests**. J's compile products under the canonical runtime equal the box rehearsal's.

## Pure VS

- Determinism gate is `src/vs/toolchain/check_lpy_determinism.vs` + `toolchain/check-lpy-determinism.vs`. `bazel/rules_vs/tools/check_lpy_determinism.sh` is deleted.
- Layer-2 comparison is `src/vs/toolchain/lpy_prove.vs` + `toolchain/lpy-prove.vs`.
- `lpy_compile.py` stays: it is the compile *payload* and must run inside wasm CPython because Basilisp is a Python compiler. Hashing of the compile product (hash-based `.pyc`, `.lpyc` payload digest, unit digest) happens there so the bytes are the sister's, not a host CPython's.
- `lpy_action.sh` stays only as the Bazel/host shim that execs that payload under wasmtime (`--dir` the prefix, `--digest` check, and `/execroot` for Bazel action paths). It is not a gate. Staging, two-dir comparison, and WASI-trace comparison are VS.
- Tests were not weakened: tagger 34/0 and the original determinism proof test 13/0 still pass; gate (c) and the .vs digest comparator add new tests.

## Gate (c) — inferred ⊇ proven on mini_paths.py

Reading of IMPL-PLAN §3.6 (proposal for W4-D, measured here): Layer-2 extracts imports from the built module and requires `proven ⊆ inferred`. An lpy compile product is a hash-based `.pyc` running on the shared `python.wasm`, not a per-target wasm, so the built unit's Layer-2 proof is *what it can actually reach on that runtime*:

- **Ceiling** — `prove-module` over `python.wasm` (42 `wasi_snapshot_preview1` imports, 0 unknown, 14 caps): `#{"wasi:io/poll" "wasi:clocks/monotonic-clock" "wasi:cli/stderr" "wasi:sockets/tcp" "wasi:io/streams" "wasi:cli/environment" "wasi:filesystem/types" "wasi:cli/stdout" "wasi:filesystem/preopens" "wasi:sockets/udp" "wasi:cli/exit" "wasi:clocks/wall-clock" "wasi:cli/stdin" "wasi:random/random"}`.
- **Unit proven** — WASI calls logged by wasmtime (`WASMTIME_LOG=wasi=trace`) while executing `test-fixtures/build/mini/py/run_stamp.py` (imports `mini_paths` and calls `stamp` on a file), minus the interpreter-startup baseline (`python.wasm -c pass`), with clock-id and fd-class refinement (a `Realtime` `clock_time_get` proves only wall-clock; a file fd ≥ 3 does not prove cli stdio).

Measured sets:

- inferred (Layer-1 tagger, 5): `#{"wasi:filesystem/types" "wasi:filesystem/preopens" "wasi:io/streams" "wasi:clocks/wall-clock" "wasi:clocks/monotonic-clock"}`
- proven (Layer-2 trace, 3): `#{"wasi:filesystem/types" "wasi:io/streams" "wasi:clocks/wall-clock"}`
- headroom (2): `#{"wasi:filesystem/preopens" "wasi:clocks/monotonic-clock"}`
- extra: `#{}` — `proven ⊆ inferred` holds.

Traces: `docs/bazel-lanes/w4-basilisp/evidence/wasi-trace/{baseline,unit}.log`. Summary: `docs/bazel-lanes/w4-basilisp/gate-c.edn`. The ceiling was proven from the rehearsal `python.wasm` (739110bc…); the venue blob is not on this box. Same 3.13.18 / wasi-sdk 24 series; import set expected to match.

This is recorded as a W4-D proposal because §3.6's wording is "imports extracted from the built module" and an lpy unit has no per-target wasm. The comparison is measured, not deferred.

## Tests (VS_ENGINE=wasmtime)

Re-run after the label and wrapper fixes, still green:

- `test/vs/build_tags_py_test.vs` — 34 passed, 0 failed
- `test/vs/lpy_determinism_test.vs` — 13 passed, 0 failed (two-dir unit digest `d4283cbc…`)
- `test/vs/lpy_prove_test.vs` — 36 passed, 0 failed (parser, refined caps, inferred ⊇ proven, ceiling, .vs digest gate)
- `test/vs/lpy_grant_test.vs` — 122 passed, 0 failed (ceiling = import trace, grant ⊆ budget, check-world!, no-map fails, widened grant refused, stubs unreachable, out-of-grant call / startup trap logs, grant not widened)

CLI: `toolchain/check-lpy-determinism.vs --proof …` exits 0 (`DETERMINISM OK d4283cbc…`).

## JOB REQUEST

W4-B-1 (re-file) is closed: Toby's venue receipt at 5:27 PM ET is RAN / PASS on J at `d2407be517`. The first filing at `712f61b7c5` failed at the Bazel leg only and was superseded. Script `docs/bazel-lanes/w4-basilisp/venue-bazel.sh`.

## Gate status

- (a) **done** — venue-proven on J (W4-B-1 re-file, 5:27 PM ET, WALL-SEC 14): `bazel build //:mini_paths` twice at `d2407be517`, unit `0b9603ff…` matches the box prediction, pyc digests `116a2be9…` / `d39d5650…` match the box, build2 all cache hits. Box rehearsal at 4:42 PM ET had already PASSed the same numbers under the non-canonical `739110bc…` runtime. The `python.wasm` digest discrepancy did not change the pyc or unit digests.
- (b) done (34/0; subprocess is a finding, not a tag).
- (c) done on the box under the §3.6 reading above: inferred 5 ⊇ proven 3, headroom 2, extra 0.
- (d) done on the box (harness digests equal `d4283cbc…`) and PASS on J (same unit digest in both orders).

The W4-B gate is claimed: all four legs are done.

## Spawn grant (W4-B defect, 2026-11-29 6:24 PM ET ruling)

W4-D at `bazel-grok/jolt-clj-body-w4d` @ `da466a6b369a` filed that `//:mini_paths` `:lpy` fails packaging because `python.wasm` (rehearsal sha256 `739110bc…`) has a 14-interface reach against a 5-name budget. John's ruling (Toby, 6:24 PM ET): map the full reach as the ceiling, do not narrow it, and require `runtime reach ∩ spawn grant ⊆` the library's declared needs. Do not widen the budget to 14.

Done on this follow-on branch:

- Ceiling map on file: `docs/bazel-lanes/w4-basilisp/evidence/python.wasm-ceiling.edn` — 42 `wasi_snapshot_preview1` imports, 0 unknown, 14 interfaces, with the import-name trace. Rehearsal digest `739110bcce69…`.
- Canonical venue digest `9a78637e…` was **not** re-proven: the blob is not on this box. `evidence/python.wasm-ceiling-9a78637e.edn` records the digest and the absence of a proof (gates fail a runtime with no map).
- Official spawn grant is the 5-name budget (`docs/bazel-lanes/w4-basilisp/spawn-grant.edn`). Not widened.
- Enforcement at instantiation: `lpy_action.sh` (default on; `LPY_GRANT=off` is diagnostic only) rewrites ungranted-only preview1 imports to `lpy_denied_preview1___` and preloads unreachable stubs (`bazel/rules_vs/tools/lpy-grant/`). Mixed imports `fd_read` / `fd_write` / `poll_oneoff` stay on host WASI because they also implement granted interfaces.
- `.vs` tools: `src/vs/toolchain/lpy_grant.vs`, `toolchain/lpy-grant.vs` (`check-world!`, Roots, capability map, grant ⊆ budget, stub emission, patches).

### Startup finding — grant not widened

Under the official 5-name grant, `python.wasm` traps at instantiation/startup:

`environ_sizes_get` (`wasi:cli/environment`) is called from `__wasilibc_initialize_environ_eagerly` ← `__wasm_call_ctors` ← `_start`, before any guest Python runs. Evidence: `docs/bazel-lanes/w4-basilisp/evidence/grant/strict-5-grant-startup.log` (box, 2026-11-29 6:46 PM ET, wasmtime 45.0.1, rehearsal `739110bc…`, `PYTHONHASHSEED=0`).

With `PYTHONHASHSEED=0`, `random_get` is **not** called at startup (it was in the earlier baseline trace, which did not pin the hash seed). `proc_exit`, `sched_yield`, and `sock_*` were not required to compile `mini_paths`.

A **diagnostic** run that also allowed `cli/environment` (still trapping random/exit/sockets/poll; **not** the official grant) compiled `mini_paths` and produced the same unit/pyc digests as the unpatched control of the same invocation (`d6841b47…`; `evidence/grant/{control,allow-env}-digests.txt`). The official grant is unchanged. The Bazel-path unit `0b9603ff…` / pyc `116a2be9…`/`d39d5650…` cannot be reproduced under the official 5-name grant, because CPython cannot start.

### W4-D `build-proof --package`

W4-D's tip at this run was `bazel-grok/jolt-clj-body-w4d` @ `dba46001c2` (reworked after `da466a6b369a` to the 6:24 PM ET shape: shipped proven = ceiling ∩ spawn grant ⊆ budget; UNPROVEN / OVER-GRANT / UNMAPPED are red). This lane does not patch W4-D's branch.

Re-ran `toolchain/build-proof.vs --package` on the box against a one-target `//:mini_paths` root whose `:lpy` entry used this branch's grant (`:caps` = the 5-name budget, `:enforced true`, `:enforcer lpy_action.sh`) and the checked-in import-trace fixture `test-fixtures/lpy-grant/python-imports.wasm` (the same 42 preview1 imports / 14-interface reach as rehearsal `python.wasm` 739110bc…; fixture digest `8b99c75d…`).

Result: **PASS** — `PACKAGED 1 legs of 1 targets`; `//:mini_paths :lpy` proven = the 5-name grant, `ceiling 14 caps`, `:enforced true`, observed (3) information only, status **PROVEN**. Evidence: `docs/bazel-lanes/w4-basilisp/evidence/grant/w4d-package-proof.txt` and `w4d-caps.proof.edn`.

## JOB REQUEST

W4-B-2 is a receipt request, not a blocker: confirm the ceiling map, the 5-name grant, the instantiation trap on `environ_sizes_get`, and that the grant was not widened. Script / pin: `docs/bazel-lanes/w4-basilisp/JOB-REQUEST-W4-B-2.md`.



## Narrowed python.wasm (in-module environ/args, 2026-11-29 7:32 PM ET)

Coordinator 7:15 PM ET (mailbox `2a4301f501`): the 5-name grant must not add
`cli/environment`. Deliver a `python.wasm` whose environ/args are satisfied
inside the module, so it imports none of `environ_*` or `args_*`.

The follow-on tool `bazel/rules_vs/tools/lpy-narrow/narrow_python_wasm.py`
internalizes those imports (and the other ungranted extras: `proc_exit`,
`random_get`, `sched_yield`, `sock_*`, and the mixed `fd_read` / `fd_write` /
`poll_oneoff`, which otherwise prove cli stdio / `io/poll` from the import
section). The full-reach rehearsal ceiling (14 interfaces, `739110bc…`) stays
on file. The narrowed blob is not in git.

- Narrowed sha256 `aa68165b1d7c34553b08fd1af85f3d87ee98877ccfee23e4ad4bb763a9b8acaf`
  (size 7087551). Two tool runs, equal sha. Input: rehearsal `739110bc…`.
- Import list: 28 `wasi_snapshot_preview1` names, **no** `environ_*` or
  `args_*` (and none of the other extras). Ceiling, re-derived from that
  import section: the 4 names `filesystem/types`, `filesystem/preopens`,
  `clocks/wall-clock`, `clocks/monotonic-clock` — a subset of the 5-name
  budget (`io/streams` is only proven by `fd_read`/`fd_write` in
  preview1-caps). File: `evidence/python.wasm-narrowed-ceiling.edn`.
- In-module defaults (no host `cli/environment`): `PYTHONHASHSEED=0`,
  `SOURCE_DATE_EPOCH=0`, `PYTHONDONTWRITEBYTECODE=1`, argv0
  `cross-build/wasm32-wasip1/python.wasm`. Truly empty environ calls
  `random_get` from `_Py_HashRandomization_Init`; truly empty argv leaves
  the stdlib unresolved (`encodings`). `lpy_action.sh` feeds the compile
  argv/environ through a preopen (`__lpy_argv` / `__lpy_environ`), which
  is granted filesystem, not a grant widening.
- `bazel build //:mini_paths` twice from `bazel/rules_vs/examples/lpy-mini`
  under the official 5-name grant (`LPY_GRANT=on`) on this narrowed
  runtime: **PASS**. Unit
  `0b9603ff826219f40852ec4e55ab5fac6ba4a0bbecc10f9b8a394e0076b92da6`,
  pyc `116a2be9…` / `d39d5650…` — equal to the full-reach rehearsal Bazel
  pair (env-from-file vs the old host `--env` did not change the pycs).
  Build 2 was an action-cache hit. Exact run line:
  `evidence/grant/narrow/run-line.txt`. The first prefix attempt used
  a `Lib` symlink pointing outside the WASI preopen and failed to find
  encodings; the working prefix hardlinks `Lib/` inside the tree.
- Tests (`VS_ENGINE=wasmtime`, `bin/vs test` of the five files):
  `files=5 pass=5 fail=0 walled=0`. Expected greens unchanged:
  `build_tags_py_test` 34/0, `lpy_determinism_test` 13/0,
  `lpy_prove_test` 36/0, `lpy_grant_test` 122/0; new
  `lpy_narrow_test` 1/0 (import section ⊆ grant and no environ_*/args_*,
  two-build sha evidence, unit `0b9603ff…` / pyc `116a2be9…` /
  `d39d5650…`). Additive; `:startup-blocked` and the official-grant
  trap tests on the unrehearsed blob stay.
- W4-D `build-proof --package` against the narrowed runtime (W4-D tip
  `dba46001c2`, packaging sources overlaid only; that branch was not
  patched). No spawn-grant record (default grant = the 5-name budget,
  `:enforced false`). Result: **PASS** — `PACKAGED 1 legs of 1 targets`;
  ceiling 4 ⊆ budget 5; proven the 4 names; headroom `io/streams`;
  `:enforced false`; status **PROVEN** without relying on the grant.
  Runtime digest `aa68165b…`, 28 imports. The same result on the
  checked-in import-section fixture `2ad616d3…`. Evidence:
  `docs/bazel-lanes/w4-basilisp/evidence/grant/narrow/w4d-package-proof.txt`
  and `w4d-caps.proof.edn`.

JOB REQUEST W4-B-3 is a receipt request, not a blocker:
`docs/bazel-lanes/w4-basilisp/JOB-REQUEST-W4-B-3.md`.


## Box receipt of the narrowed runtime (W4-B-3 equivalent, 2026-11-29 9:15–9:18 PM ET)

This is a **box** receipt, not a venue receipt. Coordinator 9:15 PM ET
(mailbox `43d7d10c26`): the W4-B-3 venue receipt is Toby's to run; do not
wait on it. John 8:58 / 9:14 PM ET: run the receipt-equivalent on the box
now (bilbo/frodo only for the longest jobs; this run is not one).

Clean checkout: `claude/bazel-w4-basilisp-grant` @ `3ce74e7d8d` (the lane
worktree, clean). Cold Bazel output base (new `--output_user_root`, no
prior cache). Official 5-name grant (`LPY_GRANT` default on). Narrowed
runtime (not in git) kept at
`/workspace/jobs/bazel-vs-impl/lanes/basilisp-runtime/narrowed-aa68165b/cross-build/wasm32-wasip1/python.wasm`
(sha256 `aa68165b1d7c34553b08fd1af85f3d87ee98877ccfee23e4ad4bb763a9b8acaf`).
`bigjob.lock` was held by another agent's `teavm-driver-g01-sessions`
(`timeout 8100s`); this short receipt did not wait on it and did not
touch that process. Load at start: ~8.55 (America/New_York).

- `bazel build //:mini_paths` twice from `bazel/rules_vs/examples/lpy-mini`
  (Bazel 8.9.0, wasmtime 45.0.1, `LPY_GRANT` on). Build 1 compiled the
  lpy leg in 10.3s (`grant-patched 0 imports`). Build 2 action-cache hit
  (2.5s). Unit
  `0b9603ff826219f40852ec4e55ab5fac6ba4a0bbecc10f9b8a394e0076b92da6`,
  pyc `116a2be9f8e08bf55af032918eacd3b7831ba1be730118eadee9ad8c14292589`
  / `d39d56502c41f365bb1a958b0664817288f403c8c3fd9b2092c603da9a117993`
  — equal across both builds and equal to the 7:32 PM ET pair.
- Tests (`VS_ENGINE=wasmtime`, five files): `files=5 pass=5 fail=0 walled=0`.
- W4-D `toolchain/build-proof.vs --package` against current W4-D tip
  `bazel-grok/jolt-clj-body-w4d` @ `9d4e9858cb` (packaging sources overlaid
  only; that branch was not patched). Root: the 8-leg miniature with
  `out/lpy/python.narrowed.wasm` = the kept `aa68165b…` blob.
  Result: **PASS** — `PACKAGED 8 legs of 8 targets`; `//:mini_paths :lpy`
  ceiling 4 ⊆ budget 5, `:enforced true`, status **PROVEN**. Evidence:
  `docs/bazel-lanes/w4-basilisp/evidence/grant/narrow/box-receipt/`.

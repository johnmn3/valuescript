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
| box rehearsal | `739110bcce69adef1cfb2f8776ca98284848ba58b3a208d21140daaa87dcfa00` | 29336504 | W3-D box rehearsal 12:31 PM ET; used for box compiles, traces, and the determinism proof. |
| SOURCES quoted | `d87211f0d557c02247eb6c1ebefa45d1e8c0d1e13c35914a754446d9eadd0868` | (unmeasured here) | `specs/sister/lpy/SOURCES`. |

None of the three match. `rebuild.sh` does not pin `SOURCE_DATE_EPOCH` or the build path, and `python.wasm` embeds `__DATE__`/`__TIME__` and absolute paths, so a box rebuild is not expected to reproduce `9a78637e…`. A from-scratch rebuild was not started. Pin: `docs/bazel-lanes/w4-basilisp/wasm-cpython-pin.edn`.

## Pure VS

- Determinism gate is `src/vs/toolchain/check_lpy_determinism.vs` + `toolchain/check-lpy-determinism.vs`. `bazel/rules_vs/tools/check_lpy_determinism.sh` is deleted.
- Layer-2 comparison is `src/vs/toolchain/lpy_prove.vs` + `toolchain/lpy-prove.vs`.
- `lpy_compile.py` stays: it is the compile *payload* and must run inside wasm CPython because Basilisp is a Python compiler. Hashing of the compile product (hash-based `.pyc`, `.lpyc` payload digest, unit digest) happens there so the bytes are the sister's, not a host CPython's.
- `lpy_action.sh` stays only as the Bazel/host shim that execs that payload under wasmtime (`--dir` the prefix, `--digest` check). It is not a gate. Staging, two-dir comparison, and WASI-trace comparison are VS.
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

- `test/vs/build_tags_py_test.vs` — 34 passed, 0 failed
- `test/vs/lpy_determinism_test.vs` — 13 passed, 0 failed (two-dir unit digest `d4283cbc…`)
- `test/vs/lpy_prove_test.vs` — 36 passed, 0 failed (parser, refined caps, inferred ⊇ proven, ceiling, .vs digest gate)

CLI: `toolchain/check-lpy-determinism.vs --proof …` and `toolchain/lpy-prove.vs --mini …` both exit 0.

## JOB REQUEST

W4-B-1 remains filed, addressed to Toby, script `docs/bazel-lanes/w4-basilisp/venue-bazel.sh` now uses the .vs determinism gate and names `9a78637e…` as the canonical digest (use J's W3-D-2 prefix when present). Staged sha is the mailbox Moved line at filing of the follow-up.

## Gate status

- (a) filed, not closed (Bazel is not run on this box).
- (b) done (34/0; subprocess is a finding, not a tag).
- (c) done on the box under the §3.6 reading above: inferred 5 ⊇ proven 3, headroom 2, extra 0.
- (d) done on the box (digests equal `d4283cbc…`); venue confirmation is part of W4-B-1.

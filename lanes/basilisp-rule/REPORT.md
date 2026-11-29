# W4-B Basilisp rule — REPORT

Lane: W4-B (Basilisp rule)
Branch: `claude/bazel-w4-basilisp`
Date: 2026-11-29 (America/New_York)

## Step zero — base sha

Current integration tip, verified:

    git ls-remote https://github.com/johnmn3/valuescript.git refs/heads/claude/zealous-lamport-t99phl
    9f2bdd2a267590bb09e562c0b310baa91ca47ce8	refs/heads/claude/zealous-lamport-t99phl

Lane branch cut from that tip, pushed, and read back:

    git ls-remote origin refs/heads/claude/bazel-w4-basilisp
    9f2bdd2a267590bb09e562c0b310baa91ca47ce8	refs/heads/claude/bazel-w4-basilisp

The tip subject is `Merge W2-C session (claude/bazel-w2-session @ 71c9ae6146d) into integration — Wave 2 collation part 2`. The brief said Wave 3 landing is in flight; this tip is the base.

## Base check — STOP

Both required consumers are **missing from this pin**. They were not recreated. Work items 1–4 have not started.

### 1. `bazel/rules_vs` — missing

`git ls-tree` of `9f2bdd2a267590bb09e562c0b310baa91ca47ce8` has no `bazel/` directory (only `bazel.lock.edn` and `bazel.vs.edn` at the repo root). No `rules_vs` path of any spelling appears in the tree. Checkout of the lane branch has no `bazel/` or `bazel/rules_vs` on disk.

John's ruling (brief): rules_vs home is a directory inside valuescript, superseding IMPL-PLAN §2.2 `~/src/rules_vs`. That directory is not on integration.

Off-base (not merged, not copied here): `bazel-grok/compiled-hosts-rules-vs` @ `d8df138feded9d675f62010587b1a8a5033c7966` contains a `bazel/rules_vs` tree (`vs/defs.bzl`, `vs/deps.bzl`, `vs/extensions.bzl`, `vs/providers.bzl`, worker tools). It has no `basilisp_library` and no `sister_runtime` rule. `git merge-base --is-ancestor` of that branch into the integration tip is false.

### 2. W3-D wasm CPython `sister_runtime` target — missing

At the pin, tree grep for `sister_runtime`, `python.wasm`, and `cpython` as a build target is empty. There is no `sister_runtime` Starlark rule and no `python.wasm` artifact in git (W3-D also says the binary is not in git).

What **is** on the pin: the sister's own build script `specs/sister/lpy/rebuild.sh` and `specs/sister/lpy/SOURCES`, which name CPython 3.13.18 (tarball sha256 `99dbc847fb6a3fb26358370fb4c591215864116ebb584f2b89ab0b74c51dfa2a`) and quote a previously built `python.wasm` digest `d87211f0d557c02247eb6c1ebefa45d1e8c0d1e13c35914a754446d9eadd0868`. That is a source-pin / quoted digest, not a `sister_runtime` target and not a CAS-fetched artifact.

Off-base (not merged, not copied here): `claude/bazel-w3-sisters` @ `1e0439b6a8d6ba181f7d411f0e1ebb3888a74700` (not an ancestor of integration, and integration is not an ancestor of it). It has:

- `lanes/sister-runtimes/cas-standin/stubs/sister_runtime.bzl` — a **naming stub** whose implementation `fail()`s ("do not run Bazel on this box"); `artifact_digest` for `wasm_cpython` is `None` ("UNVERIFIED on the venue").
- `lanes/sister-runtimes/cas-standin/manifests/wasm-cpython.edn` — **box rehearsal** (2026-11-29 12:31 PM ET), explicitly "NOT venue proof and not a gate claim". Rehearsal artifact path `src/Python-3.13.18/cross-build/wasm32-wasip1/python.wasm`, size 29336504, sha256 `739110bcce69adef1cfb2f8776ca98284848ba58b3a208d21140daaa87dcfa00`, smoke `3.13.18` under wasmtime 45.0.1. The manifest says this sha256 does **not** match SOURCES' `d87211f0…` and must not be treated as a venue CAS digest. The binary is not in git.
- `lanes/sister-runtimes/job-requests/W3-D-2-wasm-cpython.md` — draft venue job (staged from an earlier integration sha `e26387fb2e`).

### Defect re-derivation (DEFECTS clause)

Claim in the W4-B brief: "Your compile target is the wasm CPython sister runtime landed as a `sister_runtime` artifact in Wave 3 (W3-D: built once on the venue, fetched by digest from the CAS layout — the lane's rehearsal artifact is python.wasm, CPython 3.13.18)."

Re-derived at pin `9f2bdd2a267590bb09e562c0b310baa91ca47ce8` (tree `git ls-tree` / path grep; no Bazel run; tools on PATH not required for this tree check):

- **Not landed on the integration pin.** No `sister_runtime` target, no CAS layout, no `python.wasm` in the tree.
- A box rehearsal of CPython 3.13.18 exists on `claude/bazel-w3-sisters` @ `1e0439b6a8`, and it did print `sys.version` 3.13.18, but W3-D themselves labeled it rehearsal-only, digest-mismatched against SOURCES, and not a venue CAS digest. Venue fetch-by-digest is not proven at this pin.
- Provenance: integration tree at `9f2bdd2a267590bb09e562c0b310baa91ca47ce8`; W3-D lane files as cited above; `specs/sister/lpy/SOURCES` at the same pin.

This claim is therefore **UNVERIFIED as a landed Wave-3 artifact on the base**. It is banked as a correction: the discriminator is "present on `claude/bazel-w3-sisters` as a box rehearsal / naming stub, absent from `claude/zealous-lamport-t99phl` @ `9f2bdd2a`."

## Also present / absent at the pin (not step-zero blockers)

- Present: `test-fixtures/build/mini/py/mini_paths.py` (the miniature Python dep using `pathlib` + `time`); `src/vs/cap.vs` (frozen capability registry); `toolchain/session-start.vs`.
- Absent: `src/vs/toolchain/build_tags_py.edn` (the Layer-1 tagger's stdlib table — work item 2, not a Wave 3 consume).
- Fast loop: `bin/vs` is in the tree. `vs-aot` is not installed on this box (`/home/box/.local/bin/vs-aot` and `/home/hatch/.local/bin/vs-aot` missing). If work resumes after the base is complete, VS-side dev will use `bin/vs` and `vs test` with `VS_ENGINE=wasmtime`.

## Gate

GATE (measured, all legs): (a) the miniature's Python dep (`test-fixtures/build/` — the tiny module using `pathlib` + `time`) compiles under host Bazel on the venue, on the wasm CPython runtime; (b) the `subprocess` finding fixture reports `subprocess` as a finding, not a tag — both directions asserted (finding present AND no tag minted from it); (c) the tagger's inferred set ⊇ the Layer-2 proven set for that leg (`build_proof` over the built module; proven ⊄ inferred is W4-D's drift failure — your lane proves the superset direction holds on the real fixture); (d) determinism proof green (build-twice digests equal). · not done

No test counts, finding shape, inferred vs proven sets, or build-twice digests yet — blocked before work items 1–4.

## Waits on

- Whoever lands **W3-C `bazel/rules_vs`** onto `claude/zealous-lamport-t99phl` (a `bazel/rules_vs` tree exists off-base on `bazel-grok/compiled-hosts-rules-vs` @ `d8df138fed`; not consumed here).
- **W3-D** landing a real `sister_runtime` target and a venue-proven wasm CPython artifact (digest-addressed, fetchable). The rehearsal on `claude/bazel-w3-sisters` @ `1e0439b6a8` is not that landing.
- **W4-D** will consume this lane's inferred sets once they exist.

No JOB-QUEUE request filed (no venue work started; Bazel was not run).

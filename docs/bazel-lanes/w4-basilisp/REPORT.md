# W4-B Basilisp rule — REPORT

Lane: W4-B (Basilisp rule)
Branch: `claude/bazel-w4-basilisp`
Date: 2026-11-29 (America/New_York)

## Step zero — amended (John, 1:59 PM ET)

Original step zero (13:53 ET) stopped because the integration pin lacked
`bazel/rules_vs` and a `sister_runtime` / `python.wasm` target. John amended
that: pull the producer branches, resolve conflicts, and build the rest.
The only acceptable blockers are a thing that exists nowhere, a genuine merge
conflict, or a decision that is John's alone.

Current integration tip, still:

    git ls-remote https://github.com/johnmn3/valuescript.git refs/heads/claude/zealous-lamport-t99phl
    9f2bdd2a267590bb09e562c0b310baa91ca47ce8	refs/heads/claude/zealous-lamport-t99phl

Lane branch cut from that tip (unchanged base). Producer pins (John's
exact shas, even though the remote tips have since moved):

- `bazel/rules_vs` from `bazel-grok/compiled-hosts-rules-vs` @ `d8df138feded9d675f62010587b1a8a5033c7966`
  (clean `ort` merge; integration is an ancestor of that pin). Commit `175bbf8c1f`.
  Remote tip of that producer had moved to `93460877b572…`; the pin was used.
- sister_runtime / wasm CPython pieces from `claude/bazel-w3-sisters` @ `1e0439b6a8d6ba181f7d411f0e1ebb3888a74700`.
  A full `--allow-unrelated-histories` merge would collide two complete trees
  (and would delete the tagger files). `73d90e16ec`'s recorded parent is
  `9f2bdd2a` but git cannot walk `73d90e16ec^`. Path checkout of
  `lanes/sister-runtimes` from the pin, committed as `49ada88d29`. Remote tip
  of that producer had moved to `b85771b34e`; the pin was used.

`sister_runtime.bzl` on the W3-D pin is still a naming stub that `fail()`s
(`artifact_digest` for `wasm_cpython` is `None`). A real `sister_runtime`
rule now lives in `bazel/rules_vs/vs/sister_runtime.bzl` and checks the digest.

## CPython wasm (not in git)

The binary is not in git. The W3-D box rehearsal at `/tmp/w3d2-lpy-rehearsal/`
was verified and staged off `/tmp`:

- sha256 `739110bcce69adef1cfb2f8776ca98284848ba58b3a208d21140daaa87dcfa00` (size 29336504)
- smoke under wasmtime 45.0.1: `3.13.18 (main, Nov 29 2026, 12:31:25) [Clang 18.1.2-wasi-sdk …]`
- basilisp 0.5.1 is in `site/` and imports under the same guest
- hardlinked tree: `/var/tmp/basilisp-runtime/lpy` (same root filesystem as `/tmp`; `/home/box` is a different disk and rejected hardlinks)
- slim prefix (~90M: `Lib/` + `python.wasm` + `site/`): `/workspace/jobs/bazel-vs-impl/lanes/basilisp-runtime/lpy-prefix`
- pin: `docs/bazel-lanes/w4-basilisp/wasm-cpython-pin.edn`

This sha256 does **not** match `specs/sister/lpy/SOURCES`' quoted `d87211f0…`.
It is a box rehearsal, not a venue CAS digest. `rebuild.sh` was not re-run from
scratch: the rehearsal already was that script's product (incremental 94s, same
digest). A venue rebuild is part of the JOB REQUEST if the venue has no prefix.

## Work item 2 — Layer-1 Python tagger (landed earlier, 4a390eb194)

- `src/vs/toolchain/build_tags_py.edn` + `src/vs/toolchain/build_tags_py.vs`
- Mapping derived from `src/vs/cap.vs` + `build_proof`/`frame-caps` (W1-D).
  `wasi-capability-mapping` is not reachable (`github.com/johnmn3/wasi-capability-mapping` 404; no local tree). The table header says so.
- `test/vs/build_tags_py_test.vs`: **34 passed, 0 failed** (`VS_ENGINE=wasmtime`, `bin/vs test`).

Inferred set for `test-fixtures/build/mini/py/mini_paths.py`:

```
#{"wasi:filesystem/types" "wasi:filesystem/preopens" "wasi:io/streams"
  "wasi:clocks/wall-clock" "wasi:clocks/monotonic-clock"}
```

as `{:caps {:lpy #{…}}}`. No findings. `import time` keeps both clocks
(module default); `time.time` also tags wall-clock.

## Work item 3 — subprocess finding fixture

- `test-fixtures/build/findings/subprocess_finding.py`
- Both directions asserted: finding present AND no inferred-set entry derives from it.
- Shape (two `:process-spawn` findings):
  `{:type :build-tags-py/finding, :kind :process-spawn, :module "subprocess",
    :call "subprocess" | "subprocess.run",
    :site {:path "test-fixtures/build/findings/subprocess_finding.py", :line …, :col …}}`
- `:caps {:lpy #{}}` — no tag minted. Unknown surfaces are `:table-gap` findings, never a silent empty set.

## Work item 1 — `basilisp_library`

In `bazel/rules_vs` (engine A Starlark):

- `vs/basilisp.bzl` — `basilisp_library` (srcs `.py` / `.lpy` / `.cljc`, unit `:ns` default, `caps`, `runtime` is a `sister_runtime`)
- `vs/sister_runtime.bzl` — digest-checking provider (`SisterRuntimeInfo`)
- `vs/lpy_repo.bzl` — module extension binding `LPY_PREFIX` + `LPY_WASM_DIGEST` as `@lpy_runtime//:wasm_cpython`
- `tools/lpy_compile.py` — guest compile driver (hash-based `.pyc`; Basilisp `.lpyc` with payload-only unit digest; `SOURCE_DATE_EPOCH=0`, `PYTHONHASHSEED=0`)
- `tools/lpy_action.sh` — wasmtime wrapper
- `tools/check_lpy_determinism.sh` — two dirs, swapped source order
- Example workspace: `bazel/rules_vs/examples/lpy-mini` (`//:mini_paths`, `//:mini_lib`)

Bazel was **not** run on this box. The same compile driver ran under wasmtime (see below).

## Work item 4 / gate (d) — determinism (box, wasm CPython + wasmtime)

Command: `bazel/rules_vs/tools/check_lpy_determinism.sh` over
`test-fixtures/build/mini/py/mini_paths.py` then `mini_util.py`, and the reverse
order, in two different work directories.

    unit-digest A = unit-digest B =
      d4283cbc66a7ef3c462bbb29d39c6ca9275939a1225c77caed4e85b04a2d0c18

    mini_paths.py  pyc sha256 792b66318f1f4a37d1047850b63b39f3d4b93be0a6a612cf993f0b959532d6d3  (630 bytes)
    mini_util.py   pyc sha256 fbb12e167733eccdba706153d25b5d948b3db8f4b8cbe774dab63eda4c4c1dff  (399 bytes)

Runtime sha256 `739110bcce69adef1cfb2f8776ca98284848ba58b3a208d21140daaa87dcfa00`.
Proof: `docs/bazel-lanes/w4-basilisp/determinism-proof.edn`. Test:
`test/vs/lpy_determinism_test.vs`.

A one-shot Basilisp compile of `test-fixtures/build/mini/lpy/mini/lib.lpy`
also succeeded under the same runtime (unit
`b5161889f6d7897b6cc4fb0a5a0376fe26da9a9eb00398c408ad5bc81ef15c02`,
payload digest `3c7bd365217b0d43f8e87da5d1dac29af75cd89872eb568817f64f61dcedecf1`).
That is not the official two-dir proof (gate (d) names the miniature's Python dep).

## Gate (c) — inferred ⊇ proven

`src/vs/toolchain/build_proof.vs` exists (W1-D) and proves **wasm import
sections** to `vs.cap` names. The lpy compile product is a hash-based `.pyc`
/ `.lpyc`, not a per-namespace wasm module. Running `build_proof` against
`python.wasm` would prove the *runtime*'s imports (a large WASI set), which
is not the library's inferred set and would not be a fair superset check.
This lane therefore cannot close (c) until there is a defined "built module"
for an lpy leg (John's call, or a W4-D shape). The inferred set for the
real fixture is published above for W4-D to consume.

## JOB REQUEST (filed, not waited on)

`docs/bazel-lanes/w4-basilisp/JOB-REQUEST-W4-B-1.md` plus
`docs/bazel-lanes/w4-basilisp/venue-bazel.sh`, addressed to Toby, also posted
in the mailbox. Venue: smoke the runtime (rebuild if needed), run the
determinism harness, `bazel build //:mini_paths` twice from
`bazel/rules_vs/examples/lpy-mini`. Outputs land under
`docs/bazel-lanes/w4-basilisp/evidence/venue/`.

## Gate status

GATE (measured, all legs): (a) the miniature's Python dep (`test-fixtures/build/` — the tiny module using `pathlib` + `time`) compiles under host Bazel on the venue, on the wasm CPython runtime; (b) the `subprocess` finding fixture reports `subprocess` as a finding, not a tag — both directions asserted (finding present AND no tag minted from it); (c) the tagger's inferred set ⊇ the Layer-2 proven set for that leg (`build_proof` over the built module; proven ⊄ inferred is W4-D's drift failure — your lane proves the superset direction holds on the real fixture); (d) determinism proof green (build-twice digests equal).

- (a) **filed, not closed** — rule + venue script landed; Bazel is not run on this box; JOB REQUEST W4-B-1 is in the queue.
- (b) **done** on the box — 34/0 tagger tests, both directions asserted.
- (c) **open** — no per-target wasm module for the lpy leg; see above. Not a wait on another lane's missing tree; a shape decision.
- (d) **done on the box** — digests equal (`d4283cbc…`). Venue confirmation is part of W4-B-1.

## Waits on

- Toby / the venue for W4-B-1 (gate (a) receipt, and a venue measurement of `python.wasm` sha256). Not blocked on that work locally.
- A decision (John, or W4-D's module shape) on what `build_proof` should read for an lpy leg, before (c) can be measured.
- W4-D will consume this lane's inferred sets.

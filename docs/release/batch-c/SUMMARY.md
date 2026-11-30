# Batch C (release DX) on the merged tree — receipts

Branch `bazel-grok/jolt-clj-body-release-2-dx`, cut from `be025010468` (main) on 2026-11-30 at 2:09 PM ET by
jolt-clj-body (Coordinator 1:42 PM ET; John approved composing at 2:04 PM ET). It is already on integration
`6aff6fd6b5`: that tip comes in through R1's and R2's own merges of integration, so no rebase was needed (2:11 PM ET note).

## What is merged (in order)

| unit | branch @ tip | merge | conflicts |
|---|---|---|---|
| R1 CLI | release/r1-cli @ e5a1a68ab6 | 187d1b382b | none |
| R2 dev loop | release/r2-dev-loop @ ef999d9cb8 | 62bbcb9719 | none |
| R3 library + R5 installers | bazel-grok/jolt-clj-body-r5-installer @ 4379872350 (carries R3 -r3-lib-int @ 0a90c94d69) | e519eaa28d | none textual; bazel/gen/gen.manifest + keys.edn stale after the combination |
| (generated) | — | 2c577f6d13 | regenerated at the producer: toolchain/build-starlark.vs compiled from this tree, 55 files, stamp 5e3bf799a7cf |

Held (owner gate not green): R4 release/r4-dist (shape (b) dist dynamic RED; walk 6 running), R6 release/r6-examples
(owner gate "not done"; WALKTHROUGH-3 names the cold-cache 180 s cap as open for the fresh-machine gate; Bazel receipt open),
R7 claude/bazel-invs-engine (docs only, no engine, no walkthrough) and claude/perf-endive-jit-teavm (spike, no walkthrough;
TRIAGE lists it LAND-B).

## Checks on the merged tree (checks.txt; tools compiled from this tree, tool-compile.txt)

- check-build-gen-fresh: at e519eaa28d FAIL (gen.manifest, keys.edn stale) → regenerated → at 2c577f6d13 PASS x2, both halves.
- check-caps-drift: GREEN, 379 wasm artifacts; fixture mini GREEN 8 legs.
- check-build-lock: GREEN, 2 lockfiles; mini GREEN.
- build-proof --tree: 383 artifacts · 3961 imports · 0 unknown · 23 refused; byte-identical to the committed build/proof.edn.
- records check: definitions 18747 · stale 0 · doubled 0.
  (caps-drift, build-lock and records ran at e519eaa28d; 2c577f6d13 changes only bazel/gen/gen.manifest and keys.edn.)

## Walkthroughs from a fresh clone of 2c577f6d13 (/var/tmp/batch-c/repo, empty HOME per unit, env -i)

| unit | doc | result | receipt |
|---|---|---|---|
| R1 | CLI.md §7 / the owner's re-walk list (leg route) | PASS: every command rc as documented (vs -e → 3; run/eval/count; --max-threads 2 and VS_MAX_THREADS=1 rc 0; vs mesh, --workers, --workers=, VS_WORKERS rc 2 with the documented words; unres rc 75; -Sdescribe; wasmtime run of hello.wasm) | r1-cli-walk.txt |
| R2 | DEV-LOOP.md §0–3 | PASS: launcher 16.6 s; first native run `hello, dev` 581 s (front built from the seed, load 25); second 0.42 s; after edit `hi, dev` 74.7 s (doc: 4.6 s; load 18); wasmtime leg with VS_LIB_ROOTS `hello, leg`; REPL in a pipe `nil / hello, repl / nil` (166 s cold, then 0.49 s) | r2-dev-loop-walk.txt |
| R3 | LIBRARIES.md | PASS: new (806 s, includes the front build for a new HOME) · compile 22 s · build BUILT, jar with META-INF/vs/caps.edn · check PASS · publish = git push to a throwaway local bare repo (file://), not the private GitHub demo repo · clojure -Spath fetched the git dep · run prints `Hello, VS!` | r3-lib-walk.txt |
| R5 | INSTALLERS.md | PASS on the re-run: tool compile 278 s (once) · build ~8 s · check PASS · archive 3.77 MB · install 0.16 s · first run `Hello, VS!` 13.0 s (528 C files) · second and third 0.019 s. The first attempt was refused only because this harness's `env -i` dropped PWD, which vs-install.vs reads (line 33) and every shell exports; the re-run adds PWD | r5-installer-walk.txt |

The scratch drivers that ran these steps are kept off the tree (no bash tooling in the repo): /workspace/bazel-vs-impl/lanes/release-2-dx/harness/ on the box.

## Named suites (suites.txt; VS_ENGINE=wasmtime VS_TEST_TIMEOUT=300)

build_gen 26/0 · build_starlark_fresh 23/0 · cli 131/0 · main_fs_move 10/0 · main_fs_u64 9/0 · main_project_paths 5/0 ·
session 25/0 · watcher 63/0 · **main_test 275/4** — the same 4 FAILs as R1's baseline (lanes/r1-cli/inv/main_test-after-fixpass.txt:
alias-libs and the three default-libs; 1brc's G2 (3)–(6), pre-existing, owners named in 1brc's 13:58 ET entry). main_test-direct.txt has the FAIL lines.

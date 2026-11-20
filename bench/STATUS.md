# Language-suites port — lane STATUS

Lane: `bench/language-suites-port` on johnmn3/valuescript.
Base: origin main `5e76f093be3b86c6c994615e6aa7397a98d56a5a` (re-verified by
`git ls-remote` at lane start, 2026-11-20 ~01:05 ET — matches dispatch pin, main had not moved).
Worktree: `~/workspace/bench-lane/vs` (fresh clone; shared clones untouched).
Toolchain on PATH for all runs: node v24.22.1, wasmtime 45.0.1 (`/home/hatch/.local/bin`),
repo launcher `bin/vs` → `scripts/vs-wasm-leg --cli`. Current CLI shape:
`vs run <file> [args…]` (args bound to `*command-line-args*`).

## Census (2026-11-20, against spring list in atom.broker `vs/bench/INVENTORY.md`, 2026-04-27)

| Suite | Spring list | On valuescript main @5e76f093be | State |
|---|---|---|---|
| plb2 | matmul, nqueen, sudoku, bedcov, auto_bench, run.sh | all present | complete; run.sh drifted (see below) |
| kostya | base64, brainfuck, json, matmul, primes, generate_data, compare, run_all, README, data/ | json.js, primes.js MISSING; rest present | restore owed |
| languages | fibonacci, loops, levenshtein, hello_world, benchmark.clj, run.sh, setup.sh, compare.sh, RESULTS.md, ANALYSIS.md | all present | complete; run.sh drifted (see below) |

Restore provenance for kostya json.js/primes.js: absent from the atom.broker
working tree, absent from valuescript history (bench tree arrived in one seed
commit `040cea4ba5` "valuescript seed: vs/ tree from atom.broker release/vs"),
and atom.broker history walk in the shared clone fails on missing objects
(partial clone: `Could not read 5398cbde…` / `d2451323…`). Surviving spec of
both files: kostya README (interfaces + modes) and run_all.js (invocations).
Reconstruction in the exact shape of the surviving entries (base64.js /
matmul.js / brainfuck.js) is the fallback if no historical copy surfaces.

## Drift found so far (measured, at pin above)

- `bench/plb2/run.sh` invokes `node bin/valuescript.js` — that launcher no
  longer exists (now `bin/vs`). It also references vanilla JS references
  `bench/plb2/{nqueen,matmul,sudoku,bedcov}.js` that are NOT in the tree
  (spring inventory claimed them in-tree; they are absent in both repos'
  current trees).
- `bench/languages/run.sh` requires a `valuescript` executable on PATH
  (npm-link era) and an external bddicken/languages checkout; the bench
  programs themselves are plain `.clj` run through the VS CLI.

## Findings

- **F1 — kostya slab substrate retired (measured).** json.js/primes.js slab
  modes import `src/vs/core_surface_boot_artifact.mjs` +
  `core_host_boot_artifact.mjs` (JS-host Eve HAMT surface). Those modules
  were retired in atom.broker `ba91dce910ea` (2026-10-03, "retire the
  JS-host modules") and do not exist in present-day VS (no `.mjs` under
  `src/vs/`). Not a bench bug and not worked around: the restored files
  load the substrate lazily; slab mode exits 1 printing this blocker.
  Provenance: valuescript @5e76f093be tree census + atom.broker API
  history for both files (last live at bb18e8e35088, 2026-09-11).
- **F2 — VS matmul scaling (measured, local box).** plb2 matmul.vs:
  n=100 correct in 51.50s (compile-dominated); n=500 did not finish in
  240s (rc=124) while vanilla JS does 500 in 2.85s. Compile-vs-run split
  not yet isolated; full-size (1500) runs are venue-owed regardless.

## Per-bench state

Full numbers: `bench/RESULTS-2026-11-20.md`. All numbers are this loaded
local box (1.5 shared CPUs, load 4–16), compile+run wall for VS.

- languages/hello_world — RUNNING (cold 11m33.9s wall / warm 10.28s, rc=0).
- languages/fibonacci, loops, levenshtein — RUNNER IN FLIGHT.
- plb2/nqueen — RUNNING, correct vs JS at 8 (92) and 12 (14200).
- plb2/matmul — RUNNING at 100 (correct vs JS); 500 NOT COMPLETED (F2).
- plb2/sudoku, bedcov, auto_bench — RUNNER IN FLIGHT.
- kostya/base64, brainfuck, matmul(500,1500), primes heap, json typed,
  json heap — RUNNING, all self-/cross-verified (see RESULTS).
- kostya/json slab, primes slab — BLOCKED (F1).
- jolt suite — census pending (scope added 2026-11-20).
- geomean harness — pending (scope added 2026-11-20).

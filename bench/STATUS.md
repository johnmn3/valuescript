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

## Per-bench state

(Updated as benches move. Miniature-first: correctness + timing at reduced
size locally; full standard sizes are venue-owed where they exceed the
10-second local rule.)

- languages/hello_world — FIRST RUN IN FLIGHT (cold compile on this box is
  slow: an earlier attempt was still compiling at 19.6 s wall / 0.42 s user
  before being stopped; measuring one clean cold run + one warm run).
- All other benches — NOT YET RUN.

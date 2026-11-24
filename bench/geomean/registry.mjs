// registry.mjs — the VS bench suite as geomean entries.
//
// Shape adapted from cohost.cljc's bench harness (dev/bench_programs.clj,
// dev/bench_report.clj): a case produces a ratio only when both sides ran
// AND their answers agree; the summary is the geometric mean of the ratios
// over exactly those cases; every other case is listed as missing with its
// reason, never silently dropped.
//
// ratio = vs-ms / ref-ms  (< 1 means VS is faster than the reference).
//
// ref kinds:
//   run       — reference command run in the same sitting (same box).
//   published — a published number; `refSource` names it. Cross-box, so
//               indicative only — the report says so on every such row.
//
// value modes (how the answer-agreement token is taken from stdout):
//   first-line   — first non-empty line, trimmed.
//   stdout-md5   — md5 of the whole stdout (multi-line answers: sudoku).
//   csv-result   — last comma field of the first line (languages harness).
//   jolt-mean    — jolt benches self-time: vs-ms is the printed `mean: X ms`
//                  (run time only, compile excluded) and the token is the
//                  printed `result N` when present, else rc=0.
//   rc0          — no checkable token (self-verifying programs: rc=0 IS
//                  the verification, e.g. kostya's internal asserts).

const VS = './bin/vs';
const run = (...a) => a;

export const entries = [
  // ---- plb2 (reference: vanilla JS, same sitting) ----
  { id: 'plb2/nqueen', suite: 'plb2', size: 'n=12',
    vs: run(VS, 'run', 'bench/plb2/nqueen.vs', '12'),
    ref: { run: run('node', 'bench/plb2/nqueen.js', '12') }, value: 'first-line' },
  { id: 'plb2/matmul', suite: 'plb2', size: 'n=100',
    vs: run(VS, 'run', 'bench/plb2/matmul.vs', '100'),
    ref: { run: run('node', 'bench/plb2/matmul.js', '100') }, value: 'first-line' },
  { id: 'plb2/sudoku', suite: 'plb2', size: 'n=1 (20 puzzles)',
    vs: run(VS, 'run', 'bench/plb2/sudoku.vs', '1'),
    ref: { run: run('node', 'bench/plb2/sudoku.js', '1') }, value: 'stdout-md5' },
  { id: 'plb2/bedcov', suite: 'plb2', size: 'n=100000',
    vs: run(VS, 'run', 'bench/plb2/bedcov.vs', '100000'),
    ref: { run: run('node', 'bench/plb2/bedcov.js', '100000') }, value: 'first-line' },
  { id: 'plb2/auto_bench', suite: 'plb2', size: 'self-timed pipelines',
    vs: run(VS, 'run', 'bench/plb2/auto_bench.vs'),
    ref: null, missingReason: 'self-comparison bench (->> vs x>> vs auto>>); no external reference exists', value: 'rc0' },

  // ---- kostya (reference: spring README published seconds, other box) ----
  { id: 'kostya/primes', suite: 'kostya', size: 'sieve 5M, heap',
    vs: run('node', 'bench/kostya/primes.js'),
    ref: { publishedMs: 800, publishedSource: 'bench/kostya/README.md spring results (Primes 0.8s)' }, value: 'rc0' },
  { id: 'kostya/brainfuck', suite: 'kostya', size: 'data/bench.b',
    vs: run('node', 'bench/kostya/brainfuck.js', 'bench/kostya/data/bench.b'),
    env: { QUIET: '1' },
    ref: { publishedMs: 3500, publishedSource: 'bench/kostya/README.md spring results (Brainfuck 3.5s)' }, value: 'rc0' },
  { id: 'kostya/base64', suite: 'kostya', size: '128KB x 8192',
    vs: run('node', 'bench/kostya/base64.js'),
    ref: { publishedMs: 3000, publishedSource: 'bench/kostya/README.md spring results (Base64 3.0s)' }, value: 'rc0' },
  { id: 'kostya/matmul', suite: 'kostya', size: 'n=1500',
    vs: run('node', 'bench/kostya/matmul.js', '1500'),
    ref: { publishedMs: 5500, publishedSource: 'bench/kostya/README.md spring results (Matmul 1500 5.5s)' }, value: 'rc0' },
  { id: 'kostya/json-typed', suite: 'kostya', size: '/tmp/1.json (524288 coords)',
    vs: run('node', 'bench/kostya/json.js'),
    needsData: true,
    ref: { publishedMs: 1200, publishedSource: 'bench/kostya/README.md spring results (JSON typed 1.2s)' }, value: 'rc0' },
  { id: 'kostya/json-heap', suite: 'kostya', size: '/tmp/1.json (524288 coords)',
    vs: run('node', 'bench/kostya/json.js', 'heap'),
    needsData: true,
    ref: { publishedMs: 1200, publishedSource: 'bench/kostya/README.md spring results (JSON heap 1.2s)' }, value: 'rc0' },
  { id: 'kostya/json-slab', suite: 'kostya', size: '/tmp/1.json, slab mode',
    vs: run('node', 'bench/kostya/json.js', 'slab'),
    blocked: 'F1: slab substrate (JS-host boot artifacts) retired 2026-10-03, absent from present-day VS', value: 'rc0' },
  { id: 'kostya/primes-slab', suite: 'kostya', size: 'sieve 5M, slab mode',
    vs: run('node', 'bench/kostya/primes.js', 'slab'),
    blocked: 'F1: slab substrate (JS-host boot artifacts) retired 2026-10-03, absent from present-day VS', value: 'rc0' },

  // ---- languages (reference: bddicken published Python 3.12 numbers, spring RESULTS.md) ----
  { id: 'languages/fibonacci', suite: 'languages', size: 'fib(37), harness mean',
    vs: run(VS, 'run', 'bench/languages/fibonacci.clj', '3000', '500', '37'),
    ref: { publishedMs: 2531, publishedSource: 'bench/languages/RESULTS.md (Python 3.12, fib(37))' },
    value: 'csv-result', expectValue: '24157817', vsMsFromStdout: 'csv-mean' },
  { id: 'languages/loops', suite: 'languages', size: '10k x 10k, u=40, harness mean',
    vs: run(VS, 'run', 'bench/languages/loops.clj', '3000', '500', '40'),
    ref: { publishedMs: 5031, publishedSource: 'bench/languages/RESULTS.md (Python 3.12, loops)' },
    value: 'rc0', vsMsFromStdout: 'csv-mean',
    note: 'result value is random-offset dependent by design (rand-int); runs + CSV shape are the check' },
  { id: 'languages/levenshtein', suite: 'languages', size: '72-word list, harness mean',
    vs: run(VS, 'run', 'bench/languages/levenshtein.clj', '3000', '500', 'bench/languages/levenshtein-words.txt'),
    ref: { publishedMs: 11024, publishedSource: 'bench/languages/RESULTS.md (Python 3.12, levenshtein)' },
    value: 'csv-result', expectValue: '554324', vsMsFromStdout: 'csv-mean' },
  { id: 'languages/hello_world', suite: 'languages', size: 'startup floor',
    vs: run(VS, 'run', 'bench/languages/hello_world.clj'),
    ref: null, missingReason: 'startup floor; no external reference in the suite', value: 'first-line', expectValue: 'Hello, World!' },

  // ---- 1brc (reference: in-tree baseline.js, same sitting) ----
  { id: '1brc/bench_parallel-1M', suite: '1brc', size: '1M rows',
    vs: run(VS, 'run', 'bench/1brc/bench_parallel.vs', '/tmp/1brc_1m.txt'),
    ref: { run: run('node', 'bench/1brc/baseline.js', '/tmp/1brc_1m.txt') },
    needs1brcData: true, value: 'stdout-md5' },

  // ---- jolt entries are generated from UPSTREAM-README.md by sitting.mjs
  // (one entry per published scorecard row; file = bench/jolt/<name>.clj
  // with dashes mapped to underscores). Reference: published JVM ms.
];

export const joltPublishedSource =
  'bench/jolt/UPSTREAM-README.md scorecard (JVM Clojure ms, Apple M1 Max, 2026-10-06)';

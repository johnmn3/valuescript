# VS bench geomean — vm-shipped, 2026-11-30
VS @ c5f6bec8e145ce754c8bcc2498f85f12fd24c868 · node v24.22.3 · box: vm-shipped
VS ms are compile+run wall clock unless marked self-timed (bench-reported mean).

| bench | size | VS ms | ref ms | ratio | ref kind |
|---|---|---:|---:|---:|---|
| plb2/nqueen | n=12 | 44853 | 240 | ×186.9 | same-sitting |
| plb2/matmul | n=100 | 33238 | 60.0 | ×554.0 | same-sitting |
| plb2/sudoku | n=1 (20 puzzles) | 51880 | 91.0 | ×570.1 | same-sitting |
| plb2/bedcov | n=100000 | 67474 | 277 | ×243.6 | same-sitting |
| kostya/primes | sieve 5M, heap | 580 | 800 | ×0.72 | published |
| kostya/brainfuck | data/bench.b | 3606 | 3500 | ×1.0 | published |
| kostya/base64 | 128KB x 8192 | 1151 | 3000 | ×0.38 | published |
| kostya/matmul | n=1500 | 5787 | 5500 | ×1.1 | published |
| kostya/json-typed | /tmp/1.json (524288 coords) | 719 | 1200 | ×0.60 | published |
| kostya/json-heap | /tmp/1.json (524288 coords) | 660 | 1200 | ×0.55 | published |
| languages/fibonacci | fib(37), harness mean | 4507 (self) | 2531 | ×1.8 | published |

**Suite geomean: ×7.16** over 11 benches (4 same-sitting refs, 7 published refs).
**Coverage: 11 of 12 benches in the geomean.**

## Not in the geomean (named, with reason)
- plb2/auto_bench — no reference: self-comparison bench (->> vs x>> vs auto>>); no external reference exists

## Per-suite geomeans (counted benches only)
- plb2: ×346.27 over 4 benches
- kostya: ×0.68 over 6 benches
- languages: ×1.78 over 1 benches

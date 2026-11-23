# VS bench geomean — j-smoke, 2026-11-21

VS @ 89934ffb9f24a4c14f2e7d1f059a651a72ffab51 · node v24.4.1 · box: j-smoke
VS ms are compile+run wall clock unless marked self-timed (bench-reported mean).

| bench               | size                               |        VS ms | ref ms |   ratio | ref kind     |
| ------------------- | ---------------------------------- | -----------: | -----: | ------: | ------------ |
| plb2/nqueen         | n=12                               |        11977 |   52.0 |  ×230.3 | same-sitting |
| plb2/matmul         | n=100                              |         6335 |   34.0 |  ×186.3 | same-sitting |
| plb2/sudoku         | n=1 (20 puzzles)                   |        19361 |   89.0 |  ×217.5 | same-sitting |
| plb2/bedcov         | n=100000                           |        53973 |    465 |  ×116.1 | same-sitting |
| kostya/primes       | sieve 5M, heap                     |          528 |    800 |   ×0.66 | published    |
| kostya/brainfuck    | data/bench.b                       |         3866 |   3500 |    ×1.1 | published    |
| kostya/base64       | 128KB x 8192                       |         1262 |   3000 |   ×0.42 | published    |
| kostya/matmul       | n=1500                             |         3765 |   5500 |   ×0.68 | published    |
| kostya/json-typed   | /tmp/1.json (524288 coords)        |          748 |   1200 |   ×0.62 | published    |
| kostya/json-heap    | /tmp/1.json (524288 coords)        |          738 |   1200 |   ×0.61 | published    |
| languages/fibonacci | fib(37), harness mean              |  4474 (self) |   2531 |    ×1.8 | published    |
| jolt/tak            | upstream default (self-timed mean) |   124 (self) |   19.5 |    ×6.4 | published    |
| jolt/collections    | upstream default (self-timed mean) | 11078 (self) |   12.9 |  ×858.8 | published    |
| jolt/metadata       | upstream default (self-timed mean) | 27547 (self) |   71.0 |  ×388.0 | published    |
| jolt/fib            | upstream default (self-timed mean) |   369 (self) |   7.10 |   ×51.9 | published    |
| jolt/literals       | upstream default (self-timed mean) | 25711 (self) |   21.0 | ×1224.3 | published    |
| jolt/nth-access     | upstream default (self-timed mean) |  3904 (self) |   26.5 |  ×147.3 | published    |
| jolt/loop-recur     | upstream default (self-timed mean) |  3725 (self) |   17.4 |  ×214.1 | published    |
| jolt/transients     | upstream default (self-timed mean) | 17538 (self) |   63.0 |  ×278.4 | published    |
| jolt/keyed-lookup   | upstream default (self-timed mean) | 17321 (self) |   25.0 |  ×692.8 | published    |
| jolt/apply-rest     | upstream default (self-timed mean) | 13097 (self) |   56.2 |  ×233.0 | published    |

**Suite geomean: ×31.52** over 21 benches (4 same-sitting refs, 17 published refs).
**Coverage: 21 of 24 benches in the geomean.**

## Not in the geomean (named, with reason)

- plb2/auto_bench — failed: vs run exited 1
- jolt/gc-arrays — a side timed 0 ms — not a measurement, excluded
- jolt/compile-forms — failed: vs run exited 1

## Per-suite geomeans (counted benches only)

- plb2: ×181.43 over 4 benches
- kostya: ×0.66 over 6 benches
- languages: ×1.77 over 1 benches
- jolt: ×212.87 over 10 benches

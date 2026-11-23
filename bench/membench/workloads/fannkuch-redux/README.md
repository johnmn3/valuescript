# fannkuch-redux — Track 1 (the brief's optional row)

The brief's "only if everything else is done" row — and by
the time it was written, everything else was done or
dispositioned, so it was done. The Benchmarks Game task:
permutations of [1..n] in the task's rotation-counter order;
per permutation, flip the prefix whose length equals the first
element until the first element is 1, counting flips; report
the alternating checksum of the flip counts (first permutation
positive) and the maximum flips.

## Verification

Reference = the C port (re-derived from the task spec; also
cross-checked against the game's known values). All cells run
at n=9: `checksum = 8629`, `Pfannkuchen(9) = 30`
(n=7: 228/16; n=8: 1616/22 — all three match the published
sequence).

| Column          | State                        |
| --------------- | ---------------------------- |
| C (reference)   | 8629 / 30                    |
| Rust            | MATCH                        |
| Go              | MATCH                        |
| Java            | MATCH                        |
| Node            | MATCH                        |
| Clojure         | MATCH                        |
| VS (both hosts) | in STATUS when the runs land |

Variant: rules-faithful everywhere (int-arrays for the
permutation state in Clojure/VS; no memoization, no
shortcuts). Permutation generation is the standard
rotation-counter construction, identical in all ports.

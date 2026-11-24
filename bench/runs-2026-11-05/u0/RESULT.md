# U0 — inliner off vs on, 1BRC vanilla 500k serial (2026-11-05 14:24–14:32 ET)

Pair 7ef0932c706badf9 / core e2514ccdc64d028b (claude/vs-1brc-o4c). All outputs byte-identical to the C reference.
Caveat: the Unit 1 implementation agents were editing files on this box during the runs; off run 2 (64.9 s) is an
outlier from that load. The final matrix after the Unit 1 landing re-measures this axis on a quiet box.

|                                           | inliner off           | inliner on                                  |
| ----------------------------------------- | --------------------- | ------------------------------------------- |
| wasmtime compile of the program (1.31 MB) | 0.64 s, 120 MB peak   | 3.33 s, 1.17 GB peak                        |
| machine code (.cwasm)                     | 6.6 MB                | 19.4 MB                                     |
| run 1 / 2 / 3 wall                        | 54.3 / 64.9* / 55.6 s | 57.2† / 54.3 / 52.0 s                       |
| median wall                               | 55.6 s                | 54.3 s (−2.3%)                              |
| maxrss (runs 2–3)                         | 1.17 GB               | 1.17 GB (run 1: 2.29 GB, compile included†) |

† run 1 with the inliner paid the compile (no code cache hit yet).

Profile self time by family (categories-on.txt vs ../b1/categories.txt, inliner off):

- keystream shims (`ks_on`/`ks_load*`): 10.5% → 2.3%, and the debug trace 1.7% → 0.03%. The inliner removes these shims.
- The real work stays: the tally is 33.7% → 38.1% of a slightly shorter run, and SHA-256 sealing is 10.9% → 12.9%.

Reading: the inliner removes the trivial call shims, but the wall gain is only ~2–5%, because the cost is the tally,
allocator and sealing work itself, not calls.

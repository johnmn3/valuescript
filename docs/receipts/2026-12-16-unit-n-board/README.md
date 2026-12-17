# Unit N, L1's ledger item 3: the num_rows board on the landed pair (2026-12-16)

Type-system unit N (`docs/type-system/UN-one-number-system.md` §9). The board N.0 measured
(`docs/receipts/2026-12-11-unit-n-baselines/num-rows-board.tsv`, geometric mean ×18.9), now on main 7a1a33a5e97's
shipped pair, builder `a0388bd686e1352b`, from the tree `eaf7aa5b30` (main and the two unit N fixes, which that pair
does not carry). One cloud box: Intel Xeon 2.30 GHz, 4 cores, 16 GB, OpenJDK 21.0.13.1. It ran alone, in the
background, with its log. Times are US Eastern.

    bin/vs bench --prog test/perf/scoreboard/num_rows.clj --ns perfc.num-rows

10:19:10 – 10:23:10 PM ET, rc 0. `num-rows-board.txt` is the board's table as it printed it:
`GEOMEAN VS÷JVM ×1.1 · 17 rows · 3 processes a side · answers 17/17`.

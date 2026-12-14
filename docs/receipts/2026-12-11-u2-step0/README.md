# Unit 2, step 0 — the receipts (2026-12-11 ET)

Tree: valuescript main `118cc688a50`, the pack's pinned linux-x86_64 engine, `bin/vs run`. Read in
`docs/type-system/U2-unboxing.md` §5.1 (the tables) and §5.2 (the restated targets).

| file | what | command |
| --- | --- | --- |
| `board-rows.txt` | the eight board rows and their `-L` / `-D` gates, three VS processes, the blocks per op, the JVM | `bin/vs run test/perf/levers/u2_gates.clj 100000` ×3 · `bin/vs run test/perf/levers/u2_alloc.clj 100000` · `clojure -M test/perf/levers/u2_gates.clj 1000000` |
| `proven-type-gates.txt` | record-field `-F`, multimethod `-H` | `bin/vs run test/perf/levers/u2_gates2.clj 100000` ×3 · JVM at 1e6 |
| `red-test-shapes.txt` | the u2 red tests' shapes against their hand gates, with the tests' `grown` instrument | `bin/vs run test/perf/levers/u2_gates3.clj` ×3 |
| `u2_call_edge_test.txt` | the call-edge red test's failing rows | `bin/vs run test/xfail/type-system/u2/u2_call_edge_test.vs` |
| `u2_loop_carry_test.txt` | the loop-carry red test's failing rows | `bin/vs run test/xfail/type-system/u2/u2_loop_carry_test.vs` |

Each test file through the suite's runner: `VS_TEST_DIR=test/xfail/type-system/u2 bin/vs test -v u2_loop_carry_test`
→ `FAIL u2_loop_carry_test.vs (19 passed, 4 failed)`; `… u2_call_edge_test` → `FAIL (17 passed, 2 failed)`.

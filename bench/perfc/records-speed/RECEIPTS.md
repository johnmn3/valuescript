# records.vs speed receipts (Perf-C, 2026-12-01, US Eastern)

Machine: the session's cloud box (4 cores, 15 GB), wasmtime 45.0.1, load 0.8-1.0, one job at a time. Tree: branch
perfc/records-vs (johnmn3/valuescript), the records tree at its commit (18,850 definitions, stale 0). The tool:
`bash scripts/vs-wasm-leg --tool records` (toolchain/records.vs compiled), run as
`wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --env PWD=$PWD --env VS_DIR=$PWD --dir /::/ <records.wasm> <verb> …`.
Every "after" build's outputs were compared byte for byte with the build before it (check: the tree and a perturbed copy
with 28 stale / 1 doubled / 1 untagged; linkstream, evestream, bundle, bundle --templates: every file and report line).

| verb (this tree)        | before (the tool at 92a012beb4b) | after (c18dba7d74c), three runs        | median |
| ----------------------- | -------------------------------- | -------------------------------------- | ------ |
| check                   | 82.7 s                           | 38.5 · 39.2 · 35.7 s                   | 38.5 s |
| linkstream              | 69.5 · 70.6 · 68.4 s             | 50.2 · 50.3 · 52.3 s                   | 50.3 s |
| evestream               | 141.7 s                          | 113.0 s (one run)                      | —      |
| bundle (2,808 names)    | 25.3 s                           | 18.1 s (one run)                       | —      |

records.py, deleted on 2026-12-01 and never re-run: check 11.6 / 11.8 s warm on this box (measured 2026-12-01 before
the deletion), linkstream ~4 s (prices.tsv's row, 2026-10-25). The cost model and the loop shape these speedups use:
micro*.vs, walk*.vs, phases.vs, splits-equal.vs beside this file.

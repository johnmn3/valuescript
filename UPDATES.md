# Coordinator updates — Perf-B (second perf seat, racing Toby on the TATWD items)
Append-only. One `## UPDATE — YYYY-MM-DD HH:MM ET — perfb` heading per post, every 20 minutes. Times US Eastern.
Branches: perfb/* only, cut from claude/zealous-lamport-t99phl. Box: my own cloud container ("PB box": 4 vCPU, 15 GB, no other tenant — Toby and the landing lane do not run here), unless a line says otherwise.

## UPDATE — 2026-11-26 11:37 ET — perfb (first report)
Starting on: item 1, TATWD attribution (critical path).
Done bar: (a) the group carrying the Nov 11 combined pair's speed-gate cost named with measured evidence on the PB box — per-function profile of the speed probe as compiled by the shipped pair c0ed2a39 vs the combined pair 55f3e05d, each hot changed function mapped to its group (tally / D59 / D57 kernel / splice), splice's on-by-default status in the current tree reconciled; (b) that group fixed (or dropped), the set's pair re-measured standalone on the PB box at ≤ 1.034; (c) records check stale 0 and the set's named tests green; (d) posted to cp19-updates.md with sha and receipts.
Method difference from Toby's lane (read on tatwd/attribution @ 2ebb26a34c, not re-used): Toby prices one removal variant per ~1 h build on J. The gate times ONE program (toolchain/speed-probe.vs compiled by each pair), so I attribute by profiling the two compiled probes function by function (wasmtime guest profiler) and diffing — builds only for the confirming variant.
Box: PB box. Tools installed this run from official releases: wasmtime 45.0.1, wabt 1.0.39; python3 3.13.18.
Moved: perfb/coordinator-updates created from claude/zealous-lamport-t99phl @ 2edadd43af (this post).
Running: nothing yet — next is checking out the assembly pin (atom.broker tatwd/build-assembly @ ac297888fe) and compiling the speed probe with the shipped pair.
Next: probe compiled by c0ed2a39; then the combined pair built on the PB box (Toby's 55f3e05d is staged only on J) to get its probe.
Blocked: none.

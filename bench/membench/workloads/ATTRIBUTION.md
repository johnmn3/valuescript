# Track 2 attribution

The `kostya-*` workloads in this directory derive from the
[kostya/benchmarks](https://github.com/kostya/benchmarks) suite
(MIT License, © Kostya and contributors) — specifically from this
repository's own JavaScript entries in `vs/bench/kostya/`
(`base64.js`, `brainfuck.js`, `matmul.js`, and the `bench.b`
program in `vs/bench/kostya/data/`, copied into
`kostya-brainfuck/` as the workload input).

What Lane C changed, uniformly across the three rows: the
TCP-notify timing harness and wall-clock reporting are stripped;
each workload instead runs its computation core and prints
checksums, so the membench harness can verify output equality
before measuring. Sizes, iteration counts, and algorithms are the
originals' unless a row's README says otherwise.

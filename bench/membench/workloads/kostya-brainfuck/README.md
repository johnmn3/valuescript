# kostya-brainfuck — Track 2

A brainfuck interpreter executing `bench.b` (copied unchanged
from `vs/bench/kostya/data/bench.b`; see `../ATTRIBUTION.md`).
Semantics copied exactly from the original JS entry in
`vs/bench/kostya/`: the program parses to an op tree (non-command
characters ignored, no run compression); cells are Int32 with
wrapping `+`/`-`; a loop runs while the current cell is `> 0`
(signed); the tape doubles on rightward growth. Every port
follows the same construction — this row measures interpreter
allocation behavior, so nobody gets a smarter machine.

## Checksum

The Fletcher-style checksum from the original: over the raw
output bytes, `sum1 = (sum1 + b) % 255`, `sum2 = (sum2 + sum1) %
255` with TRUNCATED remainder semantics (C `%`, Rust `%`, Go `%`,
JS `%`, Java `%`, Clojure/VS `rem` — `mod` would differ on the
negative intermediates some ports produce);
`checksum = (sum2 << 8) | sum1`. Ports print the program's raw
output, then a line `checksum <n>`.

## Verification

Reference = the original JS entry's own output, reproduced
byte-exactly by the C port (the row's reference):

- full `bench.b`: raw output `ZYXWVUTSRQPONMLKJIHGFEDCBA\n`,
  `checksum 23280`.
- **C, Rust, Go, Java, Node: full bench.b MATCH.**
- **Clojure, VS (both hosts): verified on `bench-small.b`** — a
  reduced program exercising the same interpreter paths
  (hello-world loops, 5000-cell tape growth, 10⁴ nested loop
  iterations, print + checksum; reference output
  `Hello World!\nAB` + `checksum 206`, computed by the C port) —
  **all three MATCH**. Full-bench.b attempts from this box:
  Clojure timed out at 280 s under contention (a 1500 s retry
  was still running when this README was banked; its verdict
  lands in STATUS when it lands); VS on wasmtime was host-killed
  (rc 137) at ~400 s under contention with the JVM run. Both
  full runs are dispositioned to the pilot's server window; the
  ports are the natural interpreters, unverified-at-scale rather
  than incorrect.

## Ports and variants

| Column  | File                           | Variant                                                                    |
| ------- | ------------------------------ | -------------------------------------------------------------------------- |
| C       | `c/brainfuck.c`                | rules-faithful (reference)                                                 |
| Rust    | `rust/brainfuck.rs`            | rules-faithful                                                             |
| Go      | `go/brainfuck.go`              | rules-faithful                                                             |
| Java    | `java/KostyaBrainfuck.java`    | rules-faithful                                                             |
| Node    | `node/brainfuck.js`            | rules-faithful (mirrors the original JS construction)                      |
| Clojure | `clojure/kostya_brainfuck.clj` | idiomatic (atoms holding an int-array tape + position)                     |
| VS      | `vs/brainfuck.vs`              | idiomatic (op vectors; tape = atom holding an int-array, copy-loop growth) |

Input vehicle note (VS): the program path comes from argv (see
the suite README); the Node host wants an absolute path, wasmtime
a relative path under `--dir`.

# fasta — Track 1 (rules-faithful)

Benchmarks Game task, re-derived from the published spec: an LCG
(last = (last·3877 + 29573) mod 139968, seed 42; draw = last/139968
as an IEEE double) emits three FASTA sections — the ALU sequence
repeated for 2n bases, 3n bases from the IUB ambiguity table, 5n
bases from the Homo sapiens frequency table — wrapped at 60 bases
per line. Also the deterministic input generator for the
reverse-complement, k-nucleotide, and regex-redux rows: their input
is this program's output at a stated n, checksummed below.

## Rules-faithfulness checklist (every port)

- [x] Same LCG, seed, tables, section lengths (2n/3n/5n), 60-base wrap
- [x] Cumulative probabilities built by successive IEEE-double
      addition in table order in every port (selection boundaries
      therefore agree bit for bit)
- [x] No output buffering tricks that change bytes; headers exact

## Ports

All eight columns (C reference, Rust, Go, Java, Node, Clojure/JVM,
VS on both hosts) are `rules-faithful`; representations are each
language's plain string/byte building.

## Verification (sha256 of stdout)

| parameters | result                                                                                                       |
| ---------- | ------------------------------------------------------------------------------------------------------------ |
| n=1000     | **all 8 cells identical:** `62d1e8d0df7938d2aefda9a37887e0389231ea72c099c29a51afb6edca1bdc73` (10,245 bytes) |

Input checksums for downstream rows (this program's output):
n=1000 → `62d1e8d0…` above.

**Found defect (VS compiler, 2026-10-25):** a var call whose name
collides with an in-scope local — `(count alu)` beside a loop
binding named `count` — mis-resolves to the local in a compiled
program and throws `ClassCastException` carrying the local's value.
Bisected to a 6-line repro (t9 in the lane's scratch: loop binding
`count` + `(count alu)` in a nested loop; renaming either side, or
removing the call, passes). The port renames its binding to
`remaining` and notes it inline; the defect itself is the compiler
lanes' to fix.

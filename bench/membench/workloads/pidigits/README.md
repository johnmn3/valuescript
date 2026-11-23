# pidigits — Track 1 (rules-faithful, exact)

Benchmarks Game task, re-derived from the published spec: print
n digits of pi in rows of 10, `<digits padded to 10>\t:<count>`.
Digits are exact in every cell — no tolerance.

## Row algorithm (one algorithm in every port)

The published entries use an unbounded spigot whose division is
big÷big. This row instead evaluates **Machin's formula**
pi = 16·arctan(1/5) − 4·arctan(1/239) in scaled integer
arithmetic at scale 10^(n+15−1): each arctan series runs by
repeated integer division (by x², then by the odd divisor), 15
guard digits absorb the truncation error (bounded by the term
count, ≪ 10^15ths of the last kept digit at the sizes used), and
the guard digits are divided away at the end. The observable
digits are the same mathematical digits either way; the
algorithm choice is the row's own and is identical in all eight
ports, so no cell gains an arithmetic advantage.

The practical consequence: only big×small and big÷small operations
are needed, so **C and Rust carry the same minimal base-10⁹
bignum** (~120 lines, written for this row) while Java, Go, Node,
Clojure, and VS use their native exact integers. VS note: its
plain `*` on longs throws on overflow rather than promoting, so
the VS port seeds its arithmetic with `(bigint …)` values (probed:
bigint operands promote across `*`, `quot`, `+`, `-`).

## Verification (sha256 of stdout)

| parameters          | result                                                                                        |
| ------------------- | --------------------------------------------------------------------------------------------- |
| n=1000              | **all 8 cells identical:** `fffa76efea29ad89ff0bfe661f469218fffa154a1ed8774a7a75dd5e488c6ea1` |
| n=27 spot check (C) | partial-row padding exact: `6264338   \t:27`                                                  |

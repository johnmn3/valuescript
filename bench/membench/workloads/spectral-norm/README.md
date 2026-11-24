# spectral-norm — Track 1 (rules-faithful, float protocol)

Benchmarks Game task, re-derived from the published spec:
spectral norm of A[i][j] = 1/(((i+j)(i+j+1))/2 + i + 1) by power
iteration (u = ones; 10× { v = AᵀA u; u = AᵀA v }; print
sqrt((u·v)/(v·v)) at 9 decimals).

## Float protocol (the row rule)

Every port performs the **same operations in the same order** —
naive double loops, j ascending, no parallelism, no fused or
reassociated reductions — so IEEE-double results agree. The
plan's documented tolerance for this row (|diff| ≤ 1e-9 relative
on the printed value) is the backstop; it was not needed: all
cells agree at full printed precision.

## Ports

All `rules-faithful`. C/Rust/Go/Java/Node/Clojure work on flat
double arrays; the VS port works on persistent vectors (the way
this program is written in VS) with the identical operation order.

## Verification

| parameters           | result                                                                                                                                                        |
| -------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| n=100                | **all 8 cells print `1.274219991`** (identical output bytes)                                                                                                  |
| n=5500 (C reference) | `1.274224153` — **matches the Benchmarks Game's published value for this task**, validating the reference against an external number, not just against itself |

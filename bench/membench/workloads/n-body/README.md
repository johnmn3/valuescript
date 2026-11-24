# n-body — Track 1 (rules-faithful, float protocol)

Benchmarks Game task, re-derived from the published spec: the
five-body solar system (Sun, Jupiter, Saturn, Uranus, Neptune)
with the published initial conditions, momentum offset onto the
Sun, energy printed, N steps of dt = 0.01, energy printed again —
both at 9 decimals.

## Float protocol (the row rule)

Every port performs the same operations in the same order —
pairs i<j ascending, `(dx * mass) * mag` update shapes,
bodies-then-pairs energy summation. The plan's documented
tolerance (|diff| ≤ 1e-9 relative) is the backstop; it was not
needed: all cells agree at full printed precision.

## Ports

All `rules-faithful`. Flat structs/arrays in C, Rust, Go, Java,
Node, Clojure (double-arrays); the VS port carries the bodies as
persistent vectors with the identical operation order.

## Verification

| parameters                 | result                                                                                                                         |
| -------------------------- | ------------------------------------------------------------------------------------------------------------------------------ |
| N=1000 steps               | **all 8 cells print `-0.169075164` / `-0.169087605`** (identical bytes)                                                        |
| N=50,000,000 (C reference) | `-0.169075164` / `-0.169059907` — **both match the Benchmarks Game's published energies**, validating the reference externally |

Porting note: the first reference run printed −0.169086130 —
Uranus's initial vx/vy signs had been flipped in transcription;
the published initial energy exposed it and the constants were
re-checked against the spec text. This is why the row validates
against published numbers wherever they exist.

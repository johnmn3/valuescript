# 1brc — Track 3, same-input references

The bench (`vs/bench/1brc/`) already carries several VS
implementations (including the streaming one) and C/Rust/Node
references. This row pins **one deterministic input** and puts
every reference on it, adding the two references the bench
lacks (Go, Java).

## Input

The bench's `generate.js` draws from `Math.random()` — a
different file every run — so this row's generator (`gen.c`,
the lane's xorshift32 stream, seed `0x9E3779B9`) replaces it for
the row: station = `draw % 407` from the bench's own station
vocabulary (`stations.h`, extracted verbatim from
`vs/bench/1brc/stations.js`), temperature uniform in integer
tenths (`draw % 1999 − 999`). Verification input:
`measurements-200000.txt` (200,000 rows, FNV-1a/64
`1d262e27eecebeda`).

## Output contract

The bench's format, byte-compared on **stdout** (every
implementation prints its timing stats to stderr):
`{name=min/mean/max, ...}` with entries sorted by the whole
entry string, then `stations=N`. Temperatures are integer
tenths end to end; the mean is **round-half-away-from-zero**
(`cref.c`'s `round_div`).

## Verification (200,000 rows)

Reference output sha256:
`804206935af58b0302af3a48cbcae9fb581558db9f0367018208f2632b358a8f`
(`stations=407`).

| Column | File                                      | Origin                          | State           |
| ------ | ----------------------------------------- | ------------------------------- | --------------- |
| C      | `c/cref.c`                                | promoted from `vs/bench/1brc/`  | reference       |
| Rust   | `rust/rsfast.rs`                          | promoted from `vs/bench/1brc/`  | MATCH           |
| Node   | `node/jsref.mjs`                          | promoted from `vs/bench/1brc/`  | MATCH           |
| Go     | `go/brc.go`                               | **written for this row**        | MATCH           |
| Java   | `java/Brc.java`                           | **written for this row**        | MATCH           |
| VS     | `vs/bench_stream.vs` (+ `vs/solution.vs`) | the bench's own implementations | see disposition |

## VS cell disposition (written, not silent)

`bench_stream.vs` is the brief's "existing VS streaming
implementation" and is the row's VS cell; `solution.vs` was
considered and rejected as the cell, in writing: it prints no
`stations=` line and forms its mean with `Math/round`
(half-up) where the bench rounds half-away-from-zero, so its
stdout cannot match the contract.

Two hatch compile attempts of `bench_stream.vs` (1200 s and
1500 s budgets) timed out silently under sustained multi-lane
contention (load ~9–10) — banked in STATUS per the two-attempt
rule. The implementation itself is already proven: the landed
1BRC stream round (2026-10-25) ran this same program with
output byte-identical to C at scale. What remains open is only
its run against this row's deterministic file, which is
mechanical: the pilot compiles and runs it in the server
window (1 worker is enough for a correctness cell) and diffs
against the reference hash above. The cell is therefore
**verified-by-prior-round for the program, pending for this
input** — stated plainly rather than rounded up to done.

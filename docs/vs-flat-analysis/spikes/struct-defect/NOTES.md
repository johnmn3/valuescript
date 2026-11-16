# struct-defect — the struct digest defect (lane M, phase 2)

Agent id: `struct-defect`. Work tree for the patch: `/home/user/vs-kfix` (local branch `lane-m/vs-flat-kfix`, base
`77ebaa7a8` = main `e62199fce` + this lane's two doc commits). Notes and exported patches live here.

All times US Eastern. Every claim is tagged **measured here** (command + log), *read* (file:line at the pin) or
*cited*.

Provenance of every measurement below: valuescript `e62199fce` (the shipped pair in `/home/user/valuescript`,
branch `lane-m/vs-flat-analysis` at `77ebaa7a8`, which changes docs only), wasmtime 45.0.1, a fresh scratch directory
per probe under `/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/struct-defect/r<N>/`, each
run started through `/home/user/lane-tools/bench.sh` (alone on the box). Probe sources and trimmed logs: `probes/`.

## 1. Re-derivation (Nov 15 2026, 11:49 PM – Nov 16 12:00 AM ET)

**The defect stands, and it is wider than phase 1 wrote down.** A fixed-layout deftype instance (a kernel struct
block) has an all-zero digest; everything that goes by digest treats it as absent.

| # | measured (probe · log) | answer today | Clojure / the operator's model |
|---|---|---|---|
| 1 | `(get {[(P. 1 2)] :hit} [(P. 1 3)])` (`eq.vs` · `eq.log`) | `:hit` | `nil` |
| 2 | `(= [(P. 1 2)] [(P. 1 3)])` (`eq.vs`) | `false` | `false` |
| 3 | `(= (hash {:k (P. 1 2)}) (hash {:k (P. 1 3)}))` (`eq.vs`) | `true` | `false` |
| 4 | `(= (P. 1 2) (P. 1 2))` (`eq.vs`) | `false` | `true` (operator: strong equality) |
| 5 | root digest of `[(P. 1 2)]` and of `[(P. 1 3)]` (`wire.vs` · `wire.log`) | both `c10293e9…ce3326` | must differ |
| 6 | digest of an instance itself (`wire.vs`) | 64 zeros | type identity + fields |
| 7 | `(vs.merkle/diff-paths {:k (P. 1 2)} {:k (P. 1 3)})` (`wire.vs`) | `[]` | `[[:k]]` (invariant M4) |
| 8 | `(vs.merkle/diff-paths {:k (P. 1 2) :j 1} {:k (P. 1 3) :j 2})` | `[[:j]]` | `[[:k] [:j]]` |
| 9 | `vs.tier/write-pages` over `{:r (Q. "<marker>" [11 22 33])}` (`wire.vs`) | 3 blocks; the marker string is in no written page | the control (a vector in the instance's place) writes 10 blocks, marker present |
| 10 | `(get {(P. 1 2) :hit} (P. 1 2))` (`eq2.vs`, `key.vs` · `key.log`) | **trap**: `unreachable` in `vs.core/-c2-get3` | `:hit` |
| 11 | `(= (hash (P. 1 2)) (hash (P. 1 2)))` (`eq2.vs`) | `false` (identity hash) | `true` |
| 12 | `(= @a (P. 1 2))` after `(reset! a (P. 1 2))` (`atom.vs` · `atom.log`) | `false` | `true` |
| 13 | `(compare-and-set! b [(P. 1 3)] :swapped)` with `b` holding `[(P. 1 2)]` (`atom.vs`) | `false` (no wrong swap) | `false` |

Rows 5–9 are new faces of the same cause: the pruned diff misses a struct-only change (M4 broken), and the page writer
copies the struct block as an opaque value and never follows its reference fields (the phase-1 "read, not executed"
claim is now **measured**). Row 10 is a second, separate defect on the same road: a struct as the key of `get` traps
(the emitter's inline key classifier has no arm for it; `core.vs:4185-4189` routes only fn / atom / volatile / Java
array keys to the map's own lookup). Row 13: `compare-and-set!` is not fooled.

**How vectors, maps and records treat the same questions today** (`dbl.vs` · `dbl.log`) — the rules a struct must
follow:

| measured | answer |
|---|---|
| `(= [0.0] [-0.0])` | `true` |
| `(get {[0.0] :hit} [-0.0])` | `:hit` |
| `(= (hash [0.0]) (hash [-0.0]))` | `false` — an existing `=` / `hash` disagreement, not this lane's |
| `(= [##NaN] [##NaN])` | `false` |
| `(get {[##NaN] :hit} [##NaN])` | `:hit` (by digest) |
| `(= [1] [1.0])` · `(get {[1] :hit} [1.0])` | `false` · `nil` |
| `(= [[1 2]] [(list 1 2)])` · `(get {[[1 2]] :hit} [(list 1 2)])` | `true` · `:hit` |
| `(= (R. 1 2) (R. 1 2))` (defrecord) | `true` |
| `(= (R. 1 2) (R2. 1 2))` · `(= (R. 1 2) {:a 1 :b 2})` | `false` · `false` |
| `(get {(R. 1 2) :hit} (R. 1 2))` · `… (R2. 1 2)` · `… {:a 1 :b 2}` | `:hit` · `nil` · `nil` |
| `(= (hash (R. 1 2)) (hash (R. 1 2)))` · `… (R2. 1 2)` | `true` · `false` |

A record is already what the operator describes: equal fields are `=`, hash alike and are one key; two record types
with one field list are apart (its `:vs-type "<ns>/<T>"` entry is inside its map, so inside its digest). The struct
is the one typed value outside that rule.

## Log

- Nov 15 2026 11:49 PM ET — started. Read REPORT.md and STATUS.md in full. Tree state: `/home/user/vs-kfix` clean on
  `lane-m/vs-flat-kfix` at `77ebaa7a8`.
- 11:49 PM — `eq.vs` re-run on fresh state: byte-identical answers to phase 1 (`probes/eq.log`).
- 11:54 PM – 12:00 AM — extended probes `eq2`, `dbl`, `atom`, `wire`, `key` run; table above. `eq2.vs` died at its
  first struct-keyed `get` (row 10); `keyops.vs` (one operation per run) replaces it for the keyed operations.

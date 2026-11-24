# VS micro-op suite — predictions (written BEFORE measuring)

Lane C, 2026-10-25. These predictions were written from the
boxing census (`~/workspace/boxing-census-2026-10-24.md`, bases:
atom.broker main `9345b0d1c58`) **before** the extended suite
(`vs/opcost2.vs`) was run anywhere. The pilot/Lane D measures on
the pinned tree on the server and fills the measured column;
each row is then marked confirmed / refuted / refined in the
report's representation chapter (plan §7 ch. 10).

Conventions: VS numbers are **net of the harness loop floor** —
the suite's own "nothing" row (the loop + `reset!` that holds
each result) is measured in the same run and subtracted. "Alloc"
= bytes allocated per op; "kept" = bytes still allocated after
the op (on this runtime a compiled program frees only what an
atom's write replaces, so superseded versions stay — census §2b,
and the original opcost header's model).

## VS cells

| #   | Op                                                  | Predicted alloc                    | Predicted kept      | Census basis                                                                                                                                                                                                                                                    |
| --- | --------------------------------------------------- | ---------------------------------- | ------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| P1  | `(+ i 100000)`, results ≥4096, distinct             | 32                                 | 32                  | §2a: one fresh 32 B INT32 block per arithmetic result (`runtime_add` layer); ≥4096 results ride the `$bdm` cache — the block stays resident as a cache entry, so kept = alloc                                                                                   |
| P2  | `(+ i 1)`, results inside 0..4095                   | 0 (steady state)                   | 0                   | §2a: values 0..4095 live in the box table, one block per distinct value per run; repeat ops mint nothing                                                                                                                                                        |
| P3  | `(+ x 1.5)`, non-integral doubles                   | 32                                 | 32                  | §2a/§3.3: `mk_dbl` never uses a cache — fresh 32 B FLOAT64 block per result                                                                                                                                                                                     |
| P4  | `(+ x 1.0)`, integral results in [0,4096)           | 0 (steady state)                   | 0                   | §2a: integral f64 in [0,4096) is box-table cached like small ints                                                                                                                                                                                               |
| P5  | bigint `(+ b b)`, ~20-digit operands                | 300–900                            | 32–64               | §2a/§3.4: digit TEXT parsed to base-10⁹ limbs per op (transient limb arrays dominate alloc); the kept residue is the result's digit-text block                                                                                                                  |
| P6  | `(bigint 12345678901234567890)` construction        | 32–64                              | 32–64               | §1a: one digit-text block (16 B CID + count + text)                                                                                                                                                                                                             |
| P7  | `(cons i xs)`                                       | ~288                               | ~288                | §1a: a collection node carries a 256 B ExtCID slot; class-6 root = 16 hdr + 4 + 256 = 288 B. LOW CONFIDENCE — list-node layout is the least directly censused shape here                                                                                        |
| P8  | `(conj v32 i)` tail growth past 32                  | 600–900                            | ~600                | opcost header's growth note (HAMT/vec node copies into the next size class, superseded nodes stay) + §2b embedded/inner-offset staging; the int itself is cached per P1/P2                                                                                      |
| P9  | `(assoc m11 :parent i)` (11-key map)                | 300–600                            | 300–576             | §1a/§2b: HAMT path copy — one node copied per level on the path; small map = root only                                                                                                                                                                          |
| P10 | `(dissoc m11 :parent)`                              | 288–576                            | 288–576             | path copy without a new leaf; same node-copy mechanics as P9                                                                                                                                                                                                    |
| P11 | `(get m11 :tag)`                                    | 0                                  | 0                   | §2b: keywords are interned (one block per distinct value); a lookup stages nothing. NOTE: the 2026-10-17 opcost table measured 2688/320 for this row on the old core — census says the lookup itself mints nothing; the run settles which is a harness artifact |
| P12 | seq traversal step `(first (rest v))` over a vector | 0–64                               | 0                   | reads of existing elements stage nothing (§2e); a seq object per step is the only possible residue                                                                                                                                                              |
| P13 | `(reduce + v100)` per element                       | = P2 (0) for in-range partial sums | 0                   | traversal adds nothing over the arithmetic itself (P12 + P2 composed)                                                                                                                                                                                           |
| P14 | `(str "a" i)` (short string)                        | 64–128                             | 64                  | §1a: short strings are class-4 (64 B) blocks; one copy beyond the result at most                                                                                                                                                                                |
| P15 | `(count s)` / `(nth s 3)` on a string               | 0                                  | 0                   | §2e: reads at fixed offsets; chars box once per distinct value (§1a) and the probe chars are ASCII-table residents                                                                                                                                              |
| P16 | `(swap! a assoc :k i)` on a small-map atom          | 300–600                            | 300–576             | = P9 + the atom write itself, which replaces a root pointer and stages no block of its own                                                                                                                                                                      |
| P17 | `@a` (deref)                                        | 0                                  | 0                   | a load of the root pointer                                                                                                                                                                                                                                      |
| P18 | `(keyword "fresh-name-N")`, N distinct              | 64–128 first, 0 repeat             | 64–128 per distinct | §2b interning: one STRING_LEAF-shaped block per distinct keyword, held for the run                                                                                                                                                                              |
| P19 | `(symbol "fresh-name-N")`, N distinct               | 64–128 first, 0 repeat             | 64–128 per distinct | §2b: symbols intern through the same leaf machinery                                                                                                                                                                                                             |
| P20 | `(conj #{} i)` into a 32-element set                | 300–600                            | 300–576             | set = HAMT mechanics as P9                                                                                                                                                                                                                                      |
| P21 | transient `(conj! tv i)` amortized + `persistent!`  | 32–64                              | ~32                 | the 2026-10-17 table's transient rows ran far below their persistent counterparts; transient nodes are mutated in place, growth copies amortize                                                                                                                 |

## Cross-language anchors (platform-model predictions, NOT from the VS census)

Stated so the anchor cells are also falsifiable; confidence is
lower and they are priors, not census derivations.

| Op                                 | Java (JDK 21, compressed oops)                                                                             | Clojure/JVM                                              | Node (V8)                                                                                 |
| ---------------------------------- | ---------------------------------------------------------------------------------------------------------- | -------------------------------------------------------- | ----------------------------------------------------------------------------------------- |
| integer add, result in cache range | 0 B (Integer cache −128..127; unboxed in JIT'd loops → 0)                                                  | 0 B (longs unboxed in tight loops)                       | 0 B (SMI arithmetic)                                                                      |
| integer add, large result          | 16 B per boxed Integer/Long object (12 B header + 4 B payload, 8-aligned; Long = 16 B payload-padded 24 B) | 24 B per boxed Long                                      | 0 B while SMI; ~16–24 B per heap double beyond SMI range                                  |
| double add                         | 0 B (unboxed in loops); 24 B if boxed as Double                                                            | 0 B unboxed; 24 B boxed Double                           | 0 B (doubles are the native number) unless a HeapNumber is forced (~16–24 B)              |
| string concat short                | one byte[] + one String ≈ 40–64 B per result                                                               | same as Java                                             | one flat string ≈ 24–48 B                                                                 |
| map assoc (small)                  | HashMap node ≈ 48–56 B + entry arrays amortized                                                            | HAMT path copy, same order as VS P9 (one node per level) | Map/Set entry ≈ 50+ B, engine-dependent — WIDE range, marked as the anchor's softest cell |

## What would refute the census (watch items)

- P2/P4 coming back **nonzero** in steady state would mean the
  box-table caches do not serve compiled-program arithmetic on
  the current tree (a regression vs the census, or the census's
  program-leg description does not cover `opcost2`'s call
  shape).
- P11 coming back at the 2026-10-17 level (~2.7 KB) would mean
  lookups stage per-call blocks the census does not describe.
- P5's kept exceeding its alloc band would mean limb scratch is
  being retained, not transient.

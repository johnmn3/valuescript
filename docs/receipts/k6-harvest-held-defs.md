# The harvest's memory: what held it, and the held value def (K6, 2026-12-22 / 23 ET)

Order: John's ruling of 2026-12-22 on cycles — measure and classify, prevent the spurious ones, eliminate necessary ones
only at construction, no collector and no scan. Pair `f5e58ef8e00f64db`, dev image `f5e58ef8e00f64db-3c2cb01c0db57639`,
the usermanager harvest (149 entries: 143 libraries, their Java, the program) under `session lazy macros library`. The
classifier reads the session's memory from outside after a load: it walks the holders' counts, writes nothing, and is no
part of the product.

## Before

**A cycle leaks, a tree does not.** 16,000 pairs of an atom and a fn that closes over it, held by nothing:

```
ZM 1 245773028
ZM 2 323086580    with the cycle      +73.73 MB
ZM 3 323933700    without it           +0.81 MB
```

**The harvest as shipped**, and the same harvest with the 28 value defs that nothing reads at compile time left out
(their text blanked), 0 E rows in each:

| at the end                              | as shipped  | without the 28 | the 28 (spurious) |
| --------------------------------------- | ----------- | -------------- | ----------------- |
| live                                    | 1,219.11 MB | 1,031.48 MB    | 187.63 MB         |
| pages                                   | 1,513 MB    | 1,319 MB       | 194 MB            |
| cycles                                  | 799         | 796            | 3                 |
| in the cycles themselves                | 54.11 MB    | 9.30 MB        | 44.81 MB          |
| rows of the permanent map-key registry  | 36,567      | 6,240          | 30,327            |
| held by run-kept alone                  | 5.51 MB     | 5.51 MB        | 0                 |
| held by a cycle nothing reaches         | 0.00 MB (1) | 0.00 MB (1)    | 0                 |

So the growth is neither orphaned cycles nor run-kept blocks. One def is nearly all of it: `instaparse.abnf/abnf-parser`
parses a grammar at load, and the parser keys maps by vectors that hold parsers; a composite map key is permanent
(`docs/memory-model.md`, the key registry), so everything a key reaches stays. A control with no cycle at all: 16,000 fresh
vectors as map values +0.8 MB, as map keys +98.4 MB.

## The change

A library's `(def name <computed>)` is installed and not run; the first read of the name runs it (`boot.vs` `ses_hold`,
`program_runtime.vs` `held_def`, `analyzer.vs` `ses-hold?`). The acceptance test is `test/hosts/session/held_defs.vs`.

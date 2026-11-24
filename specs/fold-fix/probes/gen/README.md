# probes/gen — the generality bar for the fold: one computation, four spellings

The vanilla 1BRC program (`../vanilla_main.vs`) and three reworded twins. Each computes the same answer; each is checked
against cfast's answer and against JVM Clojure 1.12.0. The bar (2026-11-24): with no recogniser in the compiler, all
four fold at the same speed. A spelling that changes the speed by more than noise names a recogniser.

| file             | what is reworded                                                                                                                                           |
| ---------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `twin_rename.vs` | every function and local renamed; shapes and order kept                                                                                                    |
| `twin_let.vs`    | lets reordered; vectors destructured instead of read by `nth`; `if-let` written as `let` + `if`; the file work in one function's `let`, not top-level defs |
| `twin_parse.vs`  | the line cut at its LAST `;`; the temperature read digit by digit in a loop; the per-station value a map `{:lo :sum :hi :n}`; the merge `merge-with`       |

## Running

```bash
node bench/1brc/generate.js --rows 500000 --output /home/user/w/data/v500k.txt
```

```bash
bin/vs mesh specs/fold-fix/probes/gen/twin_let.vs --workers 4 -- /home/user/w/data/v500k.txt 20000 phases
```

The last output line is `MAIN rows … slurp-ms … split-ms … fold-ms … format-ms …`. `generate.js` is unseeded: every
generated file differs, so an answer is compared with cfast's on the SAME file (`cc -O2 -o cfast bench/1brc/cfast.c
-lpthread -lm`), and a fold-ms is quoted with the file's sha256 beside it.

The JVM reference (the jars are Clojure 1.12.0, spec.alpha 0.5.238, core.specs.alpha 0.4.74 from Maven Central):

```bash
java -cp clojure-1.12.0.jar:spec.alpha-0.5.238.jar:core.specs.alpha-0.4.74.jar clojure.main specs/fold-fix/probes/gen/twin_let.vs /home/user/w/data/v500k.txt 20000 phases
```

## The other probes here

- `slot_cost.vs` — what it costs to hold a large string in a var, a map, an atom, a struct field, a vector, a closure.
- `carrier_cost.vs` — a line chunk as a LineRange struct, a vector, a generator carrier: built, and through `pmap`.
- `door_cost.vs` — the fused loop's line door over a large text.

Measurements are in `specs/fold-fix/cohost-parfuse/LOG.md`, the 2026-11-24 entries.

# Type system — dispatch list (2026-12-11)

One row per unit of `PLAN.md` §8. Each implementing agent reads, in order: `CLAUDE.md`, `PLAN.md`, its unit's spec, the
phase 0 receipt (`docs/receipts/2026-12-11-type-system-phase0/README.md`), then the specs of the units it depends on.
Its red tests are in `test/xfail/type-system/<folder>/`; a test moves to `test/vs/` when it is green on a landed pair.

The coordinator (the release and pack builder) lands every change that needs a probe pair, a landing or packs. Units
push their work to their own branch, with the change list frozen before any probe pair (rule 22).

| unit | spec | tests | can start now | waits on | done bar (the spec's own) | needs |
|---|---|---|---|---|---|---|
| N — one number system (wasm, then Clojure, then CLJS; `--long-overflow wrap\|throw`) | `UN-one-number-system.md` | `un/` | yes, all of it | — | no source file carries the marker; one number path; the per-op rows answer per PLAN §3a (wasm, then Clojure), both overflow modes keyed apart and measured; every number row at or under the JVM | landing L1 (fast paths), landing L2 (corpus moved, marker removed); front sources with packs |
| 1 — types as facts | `U1-types-as-facts.md` | `u1/` | steps 1–5 (trace, syntax, table, prelude, inference) | N, for typing the corpus (steps 6–8) | every corpus definition has a type or Any with a reason, in its record | probe pair; landing with packs (records, front sources) |
| 2 — unboxing from types | `U2-unboxing.md` | `u2/` | step 0 (fresh hand gates) | 1 (the table) | the rung reads the table; no 0xF2 / 0xF3 test outside it; targets restated at step 0 | probe pair; kernel port (`u.t<k>`); landing |
| 3 — effects and ownership | `U3-effects-ownership.md` | `u3/` | step 1 (measure) | 1 | effect rows replace `f1-purity`; modi's state takes the in-place path | probe pair; landing |
| 4 — capabilities through eval | `U4-capabilities.md` | `u4/` | step 1 (the full host-name table: today's misses `slurp`, `spit`, `sleep`, `mmap/*`, stdout) | 3 (effect rows), 1 | an over-ceiling form is refused at compile; `eval` carries the caller's ceiling; G1–G9 closed | probe pairs; front sources with packs; landing |
| 5 — fused pipelines | `U5-fused-pipelines.md` | `u5/` | step 0 (sink-alone rows) | 1, 2, 3 | the pipeline rows allocate their sink plus their stage fns' own | one probe pair; landing |
| 6 — VsM in VS | `U6-vsm-model.md` | `u6/` | steps 1–9 (kernel, verbs, model, translator, proofs, Lean re-check) | N (the corpus differential), then the analyzer hook | the theorems checked by `vs.vsm.kernel` under `vs`, re-checked by Lean 4 (`vs recheck`) | front sources with packs; landing for the analyzer hook |
| 7 — cost types and certificates | `U7-cost-certificates.md` | `u7/` | steps 1–4 (axioms, pin harness, inference, checker) | 1, 3, 5 (inference); 6 (σ meter) | the scoreboard rows carry claims the checker proves and the pins confirm | probe pair; landing with packs |
| 8 — retire the shape passes | `U8-retire-shape-passes.md` | `u8/` | steps 0–1 (does each switch reach the compiler; `VS_SHAPE_OFF`) | 2, 3, 5, pass by pass | the retired passes are gone from `analyzer.vs`; the board does not move | front change + probe pair; one landing |

**Interfaces between units.** Unit 1 §6 is the authority for the type table's names (`ty-…` in `vs.analyzer`, text
summaries). Units 2, 4 and 5 were written against placeholders (`tt/…`, `vs.types.caps`, `ty-of` on reader forms) and
adopt unit 1's names on start.

**Rules every unit keeps.** Product code and tooling are `.vs`; no bash, no Python, no `.clj` outside the scoreboard
programs; no `{:vs/lang true}` in any new file; Clojure/JVM number semantics only. Lean 4 runs only in unit 6's
`vs recheck`. Times in ET. No estimate without a measured or cited basis.

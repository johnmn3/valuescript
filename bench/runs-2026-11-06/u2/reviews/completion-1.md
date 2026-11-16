# U2.0 item 7 — the completion table, reviewer 1 of 2 (against Clojure's own source)

Written 2026-11-07 (ET). Static review: no build, no rig, no run. "B" = the brief
`docs/vs-in-vs/closing-briefs/c-speed-unit2-transducer-core.md`, §2.1 = B:245-313.

Provenance. Clojure source: `https://raw.githubusercontent.com/clojure/clojure/master/src/clj/clojure/core.clj`, fetched
this session with curl (8498 lines; the WebFetch tool truncated it). "core.clj:N" below are lines of that master copy,
read this session. Java-side behaviour (Reduced, PersistentVector.reduce, transient/persistent!, Eduction, coll-reduce in
`clojure/core/protocols.clj`) is NOT in that file; those rows are tagged "knowledge" (clojure.core 1.11/1.12 from memory,
unverified here).

## Verdict: NOT SOUND AS WRITTEN — 8 of 10 fixtures agree; 1 differs in the printed/typed answer; the :into formula
## differs from Clojure on a halt-when completion; one unverified claim about `into` and metadata.

## The table

| # | Claim (B line) | Clojure's source / behaviour | Agrees? | Correction |
|---|---|---|---|---|
| T1 | `:transduce` = `(f (rt-reduce* SRC f INIT))`, f = (XF RF), completion once, also after an early `reduced`; INIT = `(rf)` for the 3-arity (B:272) | `transduce` core.clj:7188-7203: `([xform f coll] (transduce xform f (f) coll))`, `(let [f (xform f) ret (… .reduce/coll-reduce coll f init)] (f ret))`. Note `(f)` is the **un-transformed** rf, and the completion is `((xform rf) ret)`. reduce unwraps the Reduced before `(f ret)` (knowledge) | yes | None. Say explicitly INIT is `(RF)` on the original rf, not on `(XF RF)` (B's "INIT as (rf)" is ambiguous) |
| T2 | `:reduce`: `RF' = (completing RF identity)`, answer `(f' (rt-reduce* SRC f' INIT))`, stage completions run, RF's 1-arity never called (B:273-277) | `completing` core.clj:7176-7186 (`([x] (cf x))`). `Eduction.reduce` (core.clj:8106-8110, "NB (completing f) isolates completion of inner rf from outer rf") does exactly this. A real `(reduce f lazy-seq)` is not a transducer at all; the normalised form is an optimisation that must be indistinguishable, and `completing` makes it so | yes | None. Add the case where a stage completion returns a non-accumulator (halt-when): under `:reduce` it is only reachable if the analyzer fuses `halt-when`, which has no lazy-seq twin; B must say halt-when is `:transduce`/`:into` only, or not fuse it under `:reduce` |
| T3 | `:into`: editable target → `(with-meta (persistent! (transduce XF conj! (transient to) SRC)) (meta to))`, else `(transduce XF conj to SRC)` (B:278-281) | `into` 3-arity core.clj:7205-7226 (the xform arity is at 7219-7225): `(let [rf (fn ([coll] (persistent! coll)) ([coll v] (conj! coll v)))] (transduce xform rf (transient to) from))`, else `(transduce xform conj to from)`. **persistent! is rf's 1-arity, run inside the composed completion, not around transduce's result** | **no (formula)** | See BLOCKING 1. Also master core.clj has no `with-meta`/`(meta to)` in `into` (grep: no match); 1.7-1.11 had `(let [tm (meta to) rf (fn ([coll] (-> (persistent! coll) (with-meta tm))) …` (knowledge). Whether 1.12 keeps meta via transient/persistent! itself is unverified here. The observable answer `{:m 1}` is what I believe both versions return, but the brief's source-equivalence citation is wrong for master |
| T4 | editable = "a vector, map or set; not a list, sorted collection or other non-editable target" (B:279) | Editable (IEditableCollection, knowledge): PersistentVector, PersistentHashMap, PersistentArrayMap, PersistentHashSet. Not editable: PersistentList, EmptyList, PersistentQueue, PersistentTreeMap/Set, records, `nil` | yes | Add: `nil` target → `(transduce XF conj nil SRC)` = a list (`(into nil (map inc) [1 2])` → `(3 2)`); records are not editable, so a record target takes the conj path |
| T5 | `:run` = `run!`, `doseq`; RF = `(fn [_ x] (proc x))`, INIT nil, answer nil (B:282) | `run!` core.clj:8129-8135: `(reduce #(proc %2) nil coll) nil`. matches. `doseq` is **not** a reduce: it loops over `(seq coll)` (chunked) and discards body values (knowledge, macro not read here) | yes for run!, **no for doseq** | See NON-BLOCKING 2: a `proc` that returns `(reduced x)` stops `run!` early but not `doseq` |
| T6 | no-init: no item reaches terminal → `(f)`; first item is acc without a call; exactly one item → that item, f never called; else `(f acc x)` (B:284-292) | `reduce` 2-arity core.clj:7119-7131 → IReduce / `coll-reduce` (protocols.clj, knowledge); the docstring at 7120-7126 states all three cases | yes | None |
| T7 | `(reduce f (partition-all 2 [1 2 3]))` calls `(f [1 2] [3])` (B:291) | `partition-all` coll arities core.clj:7643-7647: `(cons seg …)` with `seg (doall (take n s))` — items are **lazy seqs (1 2) and (3)**, not vectors. Only the transducer arity builds `(vec (.toArray a))` (core.clj:7625-7636) | **no (type)** | `(f '(1 2) '(3))`; `=` to `[[1 2] [3]]` but `vector?` false and `pr-str` differs. See BLOCKING 2 |
| F1 | `(transduce (partition-all 2) conj [1 2 3])` → `[[1 2] [3]]` | init `(conj)`=`[]`; step 2-arity buffers; completion core.clj:7625-7631: flush `[3]` via `(rf result v)`, then `(rf result)`; `conj` 1-arity = identity | yes | none |
| F2 | `(transduce (halt-when odd?) conj [2 4 5 6])` → `5` | halt-when core.clj:8050-8071: step returns `(reduced {::halt input})` (retf nil → input 5); completion `([result] (if (and (map? result) (contains? result ::halt)) (::halt result) (rf result)))` → `5`; conj's 1-arity is **not** called | yes | none |
| F3 | `(into [] (partition-all 2) [1 2 3])` → `[[1 2] [3]]` | transducer arity → vectors; persistent! at completion after the flush | yes | none |
| F4 | `(reduce (fn [a x] (conj a x)) [] (partition-all 2 [1 2 3]))` → `[[1 2] [3]]`, user fn without 1-arity | coll arity → `((1 2) (3))` lazy seqs; result is `[(1 2) (3)]`; 1-arity never called | **= yes, print/type no** | Claimed `[[1 2] [3]]`; Clojure prints `[(1 2) (3)]`. BLOCKING 2 |
| F5 | `(reduce + [])` → `0` | `(coll-reduce [] +)` → `(+)` = 0 | yes | none |
| F6 | `(reduce (fn [a b] (throw …)) [7])` → `7` | docstring core.clj:7125-7126 ("only 1 item, it is returned and f is not called") | yes | none |
| F7 | `(reduce + (filter odd? [2 4 5]))` → `5`, `+` not called | one element reaches the seq-reduce, returned uncalled (knowledge of protocols.clj; docstring core.clj:7125) | yes | none |
| F8 | `(into (with-meta [] {:m 1}) (map inc) [1])` keeps `{:m 1}` | by the 1.7-1.11 code above yes → `[2]` with `{:m 1}`; master source shows no with-meta, so it relies on transient/persistent! preserving meta (unverified) | yes (believed) | Pin the expected meta by `(meta …)` and say which Clojure the claim is taken from; do not cite `(with-meta … (meta to))` as master's source |
| F9 | `(into '(1) (map inc) [1 2])` → `(3 2 1)` | list not editable → `(transduce (map inc) conj '(1) [1 2])` → `(3 2 1)` | yes | none |
| F10 | `(into (sorted-set) (map inc) [2 1])` → `#{2 3}` | sorted set not editable → conj path → `#{2 3}` | yes | none |

Also checked, no divergence: `reduced`/`ensure-reduced`/`unreduced` (core.clj:2853, and the fetched text of `ensure-reduced`,
`unreduced`: `(if (reduced? x) x (reduced x))`, `(if (reduced? x) (deref x) x)`); `(= (reduced 1) (reduced 1))` false
(Reduced has no equals override: knowledge) and `@(reduced x)` = x (IDeref); `eduction` core.clj:8113-8118 (reduce via
`(transduce xform (completing f) init coll)`, core.clj:8106-8110); `sequence` core.clj:2664-2690 (xform arity via
TransformerIterator: lazy, completion runs when the source is exhausted — not in §2.1 but `:seq` contexts elsewhere in the
brief should say so).

## BLOCKING items

1. **`:into` formula puts `persistent!` (and `with-meta`) outside the completion.** Clojure puts persistent! inside rf's
   1-arity (core.clj:7221-7223), so a stage whose completion does not call rf's 1-arity short-circuits it. Concrete case:
   `(into [] (halt-when odd?) [2 4 5 6])` → `5` in Clojure (halt-when's completion returns `(::halt result)` without calling
   `(rf result)`, core.clj:8062-8065). B's `(persistent! (transduce XF conj! (transient to) SRC))` calls persistent! on `5`
   and throws; B's with-meta wrapper would also hit `5`. No fixture catches it. Correction: `:into` is
   `(transduce XF rf-into (transient to) SRC)` with `rf-into = ([c] (-> (persistent! c) (with-meta (meta to)))) ([c v] (conj! c v))`
   and, for the meta, apply it only inside the 1-arity; add the fixture `(into [] (halt-when odd?) [2 4 5 6])` → `5`
   and `(into [] (halt-when odd? (fn [r i] [r i])) [2 4 5])` → `[[2 4] 5]` (retf receives `(rf result)`, i.e. the
   persisted vector, core.clj:8068-8069).
2. **F4 and T7 claim vectors where Clojure yields seqs.** `(partition-all n coll)` yields lazy seqs (core.clj:7643-7647);
   only the transducer yields vectors. Either the fixtures state the comparison is `=` (then they agree) or the analyzer's
   fusion of `(partition-all 2 coll)` into the transducer changes `vector?`/`pr-str`/`class` of the elements, which is a
   divergence from Clojure. Correction: write F4 as `[(1 2) (3)]` compared with `=`, add a fixture `(vector? (first
   (reduce conj [] (partition-all 2 [1 2 3]))))` → `false`, and either materialise a seq in the fused terminal or
   exclude `partition-all` from `:reduce` fusion in the (coll) form. T7's `(f [1 2] [3])` becomes `(f '(1 2) '(3))`.

## NON-BLOCKING items

1. F8 / T3 `with-meta` citation: master core.clj has none; 1.11 did (knowledge). Name the Clojure version the claim is
   taken from and verify against a real Clojure if one is reachable (none on this box was probed).
2. `doseq` is not `run!`: it ignores a `reduced` returned by the body and takes `:while`/`:when`/nested bindings. Drop
   `doseq` from the `:run` row, or state it only for the plain single-binding, no-modifier shape.
3. `:transduce` INIT is `(RF)` on the untransformed rf (core.clj:7195), not on `(XF RF)`.
4. `into` arities `(into)` → `[]`, `(into x)` → `x`, and the 2-arity (no xform) with its IKVReduce map path
   (core.clj:7207-7217) are not in §2.1; if `:into` is meant to cover `(into to from)` it differs: no transducer, `reduce conj!`
   with no completion call at all.
5. `nil` and record targets (T4).

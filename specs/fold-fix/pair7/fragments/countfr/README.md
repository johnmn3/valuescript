# COUNTFR — DRAFT, NOT MINTED (box 2026-11-15 4:40 PM ET; FRRANGE lane stopped by the two-failure rule)

## The defect, re-derived on pair 7e (builder d3102962c248, core 40cf6b87388d, kernel b8e2bf4c8f78)

probes: vol/1brc/diag/frr/p7e/wf.vs, ph.vs (box)

- `(count (slurp f))` -> `RUN-TRIP form 409 UnsupportedOperationException "count not supported on this type: DeferredText"` (main AND worker, 1w and 4w).
- `(count c)` for c a FileRange chunk of `(partition-all n (str/split-lines (slurp f)))` -> the same, "...: FileRange".
- `(vec c)` -> `IllegalArgumentException "Don't know how to create ISeq from: object"` (1w and 4w).
- `(first c)` and `(reduce f 0 (map identity c))` answer correctly (1w and 4w).

PRODUCER: kernel/wasm/program_runtime.vs `cnt` (the linked program's `count` row). Both DeferredText and FileRange are
core.vs slab structs (type byte 26). `cnt` serves only two structs, the tuple (`tupp`) and the LineView (`lvp`), then
refuses every other type-26 block (`pthrow_nocount_t`). core.vs `prog--count--1` has DeferredText / FileRange arms
(materialise-text!, the " vs-file-range-count" hook), but a compiled program's `count` never gets there. The same shape
of gap is in `$pitems` (vec / into / seq over the structs), which gives the "ISeq from: object" row.

## The fix (at the producer)

1. program_runtime.vs, `cnt`, before the type-26 refusal: a FileRange / DeferredText (tested by type word, as `lvp` tests
   LineView's -254797750; the two words read with `(vs.core/rt-type-word "vs.core/FileRange")` / `"vs.core/DeferredText"`
   on the pair) goes to core: `(closures/clo-invoke1 (fnval (bake/vs.core/prog--count--1)) x)`.
2. core.vs `fr-range-count`: the line count comes from ONE streaming newline count over [a, e) (fr-cut-block's scan, no
   line made, no split vector). With FileRange's tail rule it is the number of `\n` in [a, e) plus 1 when the last
   byte before e is not `\n`. O(bytes), O(1) memory; a counted range can cache it in a fifth field later.
3. DeferredText: count = the byte-length of the text with no materialisation, `(file-range-size)` when the text is a
   whole file of single-byte chars. Otherwise it is the materialise-text! arm that already exists.
4. `$pitems` over the two structs: the same delegation, to core `rt-items` (a FileRange -> fr-range-lines' LineView).

## Proof owed (pre-registered)

wf7e: count / vec / first / reduce on a FileRange chunk and count on the DeferredText answer the 6K values at 1w and 4w.
Then the vanilla ladder (v500k and m5, 1w/4w): hash = cfast.

Not minted: the FRRANGE lane is stopped (7d and 7e both RUN-TRIP form-17 NPE at 4w). Minting this needs a 7f pair and
John's go-ahead.

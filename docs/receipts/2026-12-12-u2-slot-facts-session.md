# U2 step 2 over unit 1's facts, checked in the dev-image session (2026-12-12, about 10:40 PM ET)

What: U2's readers of unit 1's env — ty-long-slot-mask (THE SLOT FACTS, step 2) and ty-typed-sigs (THE TYPED ENTRY,
step 4) — run over unit 1's real inference (ts/unit-1 @ 78c25c5393, merged locally into ts/unit-2, not pushed).

How: the resident dev-image session (valuescript-dev.wasm, `session exec lazy`), the TYPE FACTS section of the merged
analyzer.vs loaded as session code, with U2's two vs.jit-wasm installers cut (not in the dev image) and the exec test
read as false; each source's roots analyzed with the ns context threaded and passed to ty-infer-root!, armed.

| source | summary | slots of arity 1 | mask | sigs |
|---|---|---|---|---|
| (defn bs [n] (bit-shift-left n 2)) | [:fn [[:long] :long]] | [:long] | 1 | [[long] long] |
| (defn add [a b] (+ a b)) | [:all [t0 t1 t2] [[:Arith :add t0 t1 t2]] [:fn [[t0 t1] t2]]] | (arity 2) two vars | 0 | [[long long] long], [[double double] double] |
| (defn sumto [n] (loop [i 0 acc 0] …)) | [:all [t0] [] [:fn [[t0] :long]]] | [t, :long, :long] | 0 (was 6) | [[any] long] |
| (defn kx [p] (:x p)) | [:all [t0 t1] [[:Get t0 [:key :x] t1]] [:fn [[t0] t1]]] | two vars | 0 | [] |

Defect found and fixed at its producer (ty-long-slot-mask): a frame's slots are its params, then its locals.
The mask read every slot as a param, so sumto's loop locals i and acc (both :long) set bits 1 and 2 of a 1-param
frame's PARAMETER EDGE mask. It now reads the first arity slots only (none for the variadic arm, -1).

Notes for unit 1, not defects here: a slot whose type is a free variable reads as the solver's name (t100190), which
ty-id answers nil for (Any, correct); nth, subs read [:no-summary "vs.core/prog--nth--2"] / "vs.core/rt-text-subs2"
(the prelude census, U1 step 3). ty-frames is the last root's, as U1 §2.3 says: a later root replaces it.

UNVERIFIED: session code is compiled unmarked; the emitter's use of the mask is reached only on a probe pair.

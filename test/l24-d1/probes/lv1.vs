;; U1.1 lookup-value / type 0 (2026-10-29): the smallest value-position read of a def under `link`. The stage-4 pre-pass
;; rewrites `a` into `(lookup-value "a")` with an args 'list' it mints outside every scope; on probe pair 3
;; 23e4038e4f41a4da the scoped emitter's first read of that list freed it (program_runtime.vs, the pre-pass, before
;; $ppblk): `UNI-GAP w5-emit-typed: type 0`, the fallback frame's `lookup-value` called with no argument, run
;; `RUN-TRIP form 1 lookup-value`. ae af347a6aa6b9f200 prints 1. Its gate: no `type 0` under VS_UNI_FRAME=why, then 1.
;; expect: 1
(def a 1)
(println a)

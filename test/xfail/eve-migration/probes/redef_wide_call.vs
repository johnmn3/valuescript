;; redef_wide_call.vs — EM4's seed for eve.sorted's compile wall on this base's builder (2026-10-18 ET; JIT-03's family,
;; ../../jit-backend/redef_test.vs): a top-level fn defined twice, then called with 4 or more arguments.
;;   vs compile redef_wide_call.vs -o r.wasm   → rc 77, `V 3 0 3009 vs.jit-wasm/emit-gap` (the call's form)
;; With 3 arguments it compiles (and answers the first def: redef_test.vs's row). Different arities, the same, or a
;; deftype's own ->T redefined (deftype T [a b c d]) (defn ->T [a b c d e g] …) (->T 1 2 3 4 5 6): the same gap. The
;; deftype's own ->T with no redefinition, a 6-parameter fn called once defined: no gap.
;; eve's shape: VS's deftype emits (defn ->T [fields] (T--vs-new …)) (macros.vs:1904) and eve's slab types define ->T
;; again (sio.cljc's constructor) — eve.sorted's ->SortedNode (arities 5, 6), ->EveSortedMap and ->EveSortedSet (3, 4;
;; their 4 is also the field count, the arity JIT-03's link resolves to the FIRST def: VS's positional factory).
;; Clojure 1.12 (JVM): [4 3 2 1].
(ns em4.redef-wide-call)

(defn f [a b c d] [a b c d])
(defn f [a b c d] [d c b a])
(println (f 1 2 3 4))

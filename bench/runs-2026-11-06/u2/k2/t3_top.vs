;; t3_top.vs — K2 fixture (e)1: T3's program, verbatim from the review that rejected T3
;; (vs/bench/runs-2026-11-05/b1/plans-raw.json:328; b1/PLANS.md:262-265). Must print 5.0.
;; `a` is made at the top level, outside every unit: its data block's tag is 0 (design.md §2 P2), so bump!'s
;; overwrite releases B1 (the 1.5 box) into the RUN's scope, as today; the first argument of `+` — B1, uncounted on
;; the wasm stack (jit_wasm.vs:16556-16558, 16612-16614: no argument hold for a numeric callee, none in a scoped
;; frame) — is still B1 when `+` reads it. Under T3's store rule (a plain drop) the third argument's box takes B1's
;; freed address and the program prints 7.0 (3.5 + 0.0 + 3.5).
(def a (object-array 1))
(aset a 0 (+ 1.0 0.5))
(defn bump! [a] (aset a 0 (+ 0.25 (aget a 0))) 0.0)
(println (+ (aget a 0) (bump! a) (* 2.0 (aget a 0))))

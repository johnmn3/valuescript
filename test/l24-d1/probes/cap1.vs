;; U1.4 Shape B (2026-10-29): the smallest capturing fn literal inside a defn — w4's family without the let (y is a param).
;; $masplit → $ma_walk runs $co_drop on every fn nested in a single-arity defn, re-minting its IRFn meta outside every
;; scope; on probe pair 4 dea527b58ef864b5 that meta was held by nothing (program_runtime.vs, the pre-pass, before
;; $ppheld) and the scoped emitter's w9-walk freed it: the closure was minted with `u.C0`, the lifted body read y from an
;; unset local, the run printed 0. ae af347a6aa6b9f200 and the shipped 3967497266143636 print 30.
;; expect: 30
(ns cap1)
(defn f [xs y] (reduce (fn [a s] (+ a y)) 0 xs))
(println (f [1 2 3] 10))

;; Recipe B witness (docs/build-system/09-build-recipes.md, the four witnesses; plan coordinator 2026-10-29 7:33 PM): the form below is verbatim; the println is the observable.
;; Shape B: a closure capturing a local, plus a run of it (Recipe B's control printed 30).
;; expect: 30
(ns w4)
(defn f [xs] (let [y 10] (reduce (fn [a s] (+ a y)) 0 xs)))
(println (f [1 2 3]))

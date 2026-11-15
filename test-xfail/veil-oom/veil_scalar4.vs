(ns veil-scalar4
  "Fourth bisect (see veil_scalar3.vs): arity scaling of the per-call growth, and whether plain
   vector values dropped per iteration grow the same way. All fns are top-level defns (no
   captures). Rows: call0..call5, vec-lit ([1 2 3 4] built and dropped), vec-fn ((vector ..)).")

(defn pages [] (js/kr.memory_pages))
(defn row [label f!]
  (f! 500)
  (js/kr.retire_sweep)
  (dotimes [w 2]
    (let [p0 (pages)]
      (f! 4000)
      (println label "window" w "pages-delta:" (- (pages) p0) "per-call B:" (quot (* (- (pages) p0) 65536) 4000)))))

(defn g0 [] nil)
(defn g1 [a] nil)
(defn g2 [a b] nil)
(defn g3 [a b c] nil)
(defn g4 [a b c d] nil)
(defn g5 [a b c d e] nil)

(row "call0   " (fn [n] (dotimes [i n] (g0))))
(row "call1   " (fn [n] (dotimes [i n] (g1 i))))
(row "call2   " (fn [n] (dotimes [i n] (g2 i i))))
(row "call3   " (fn [n] (dotimes [i n] (g3 i i i))))
(row "call4   " (fn [n] (dotimes [i n] (g4 i i i i))))
(row "call5   " (fn [n] (dotimes [i n] (g5 i i i i i))))
(row "vec-lit " (fn [n] (dotimes [i n] [1 2 3 4])))
(row "vec-fn  " (fn [n] (dotimes [i n] (vector 1 2 3 4))))
(println "SCALAR4 DONE")

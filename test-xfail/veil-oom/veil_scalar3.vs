(ns veil-scalar3
  "Third bisect of the per-watch-call growth (see veil_scalar2.vs): is the ~8.25 KB charged by
   calling a 4-arg closure at all, by (apply f [..]) (the prog-h-hof tower the notify uses),
   or only by the notify's own wrapping? Rows: direct4 (a plain 4-arg call in a loop),
   apply4 ((apply f [k a i i])), apply4v (apply over a vector built fresh per call).")

(defn pages [] (js/kr.memory_pages))
(defn row [label f!]
  (f! 500)
  (js/kr.retire_sweep)
  (dotimes [w 2]
    (let [p0 (pages)]
      (f! 4000)
      (println label "window" w "pages-delta:" (- (pages) p0) "per-call B:" (quot (* (- (pages) p0) 65536) 4000)))))

(let [a (atom 0)
      f (fn [k at o n] nil)]
  (row "direct4 " (fn [n] (dotimes [i n] (f :k a i i)))))
(let [a (atom 0)
      f (fn [k at o n] nil)]
  (row "apply4  " (fn [n] (dotimes [i n] (apply f [:k a i i])))))
(let [a (atom 0)
      f (fn [k at o n] nil)]
  (row "apply4v " (fn [n] (dotimes [i n] (apply f (vector :k a i i))))))
(println "SCALAR3 DONE")

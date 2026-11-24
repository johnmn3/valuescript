;; door_cost.vs — what the line arm's DOOR costs over the 6.85 MB text (ms a call, five calls each): the 4-vector
;; [leaf lo hi lim] vs.core/prog-h-line-parts answers for a LineRange, a 4-vector built by vs.core/prog--vector--4, a
;; vector literal, and the reads the arm then makes of it.
(ns door-cost)
(def file (first (filter #(not= "--" %) *command-line-args*)))
(defn ms [t0] (/ (quot (- (System/nanoTime) t0) 10000) 100.0))
(defn -main []
  (let [text (slurp file)
        n (count text)
        lr (vs.core/line-range text 0 n n)]
    (dotimes [r 5]
      (let [t0 (System/nanoTime) lp (vs.core/prog-h-line-parts lr) a (ms t0)
            t1 (System/nanoTime) v4 (vs.core/prog--vector--4 text 1 2 3) b (ms t1)
            t2 (System/nanoTime) lit [text 1 2 3] c (ms t2)
            t3 (System/nanoTime) x (+ (nth lp 1) (nth lp 2) (nth v4 1) (nth lit 1)) d (ms t3)
            t4 (System/nanoTime) lf (nth lp 0) e (ms t4)
            t5 (System/nanoTime) cn (count (nth lit 0)) f (ms t5)]
        (println "round" r "line-parts" a "vector--4" b "literal" c "nth ints" d "nth leaf" e "count leaf" f x cn (identical? lf text))))))
(-main)

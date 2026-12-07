;; lever P6 — reduce (docs/perf-research/GEOMEAN-LEVERS.md §4.2 P6). Commit: fce322b4023 (analyzer rm-site, fused
;; reduce-map). What it changes: (reduce F I (map M V)) — reduce and map the clojure.core fns, map with exactly one
;; collection — is rewritten to bind F, I, M, V once in order and, when V is a vector at run time, run ONE index loop
;; (F acc (M (nth V k))), a Reduced ending it; any other V (a range, a list, a set, nil) or a with-redefs of reduce /
;; map runs the form as written. Test test/vs/reduce_map_fused_test.vs (sum-inc: (reduce + acc (map inc v)); sum-sq:
;; (reduce (fn [a x] (+ a x)) 0 (map (fn [x] (* x x)) v))).
;; Scoreboard row (prim_rows.clj, verbatim): lazy-map-reduce — (reduce + 0 (map f1 (range n))) has the form but its V is
;; a RANGE, not a vector, so it takes the "as written" arm. The control: expected flat (a vector? test added). It is
;; here because it is the scoreboard row of this shape, and a move on it would NOT be this lever's.
;; Micro rows (the shape the rewrite fires on, over a 1000-element vector built at run time, n/1000 passes):
;;   p6-reduce-map-vec  (reduce + acc (map f1 v)) — §4.2 P6's own measured shape (748 ns an element on main): the lazy
;;                      chunked seq of map and reduce's walk over its cells replaced by one index loop. Expected: much faster.
;;   p6-reduce-fn-map   (reduce (fn [a x] (+ a x)) acc (map inc v)) — a fn literal for F (the range kernel takes `+`
;;                      alone; this F would take prog--reduce--3, prog-h-reduced? per step, as written). Expected: much faster.
;;   VS:   VS_MAX_THREADS=1 bin/vs run test/perf/levers/p6.clj 100000
;;   JVM:  clojure -M -i test/perf/levers/p6.clj -e '(perfc.lever-p6/-main "100000")'
(ns perfc.lever-p6)

(defn f1 [x] (+ x 3))
(defn lazy-map-reduce [n] (reduce + 0 (map f1 (range n))))

(defn p6-reduce-map-vec [n v] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (reduce + acc (map f1 v))) acc)))
(defn p6-reduce-fn-map [n v] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (reduce (fn [a x] (+ a x)) acc (map inc v))) acc)))

(defn med [v] (nth (sort v) (quot (count v) 2)))

(defn row* [tag nm n g]
  (loop [i 0] (if (< i 5) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5)
               (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
               acc))
        r (g)]
    (println tag nm (pr-str r) "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n))))

(defn row [nm n g] (row* "ROW" nm n g))

(defn -main [& args]
  (let [n (parse-long (first args))   ;; NOT Long/parseLong (prim_rows.clj)
        v (vec (range 1000))]
    (row "lazy-map-reduce" n #(lazy-map-reduce n))
    (row "p6-reduce-map-vec" n #(p6-reduce-map-vec n v))
    (row "p6-reduce-fn-map" n #(p6-reduce-fn-map n v))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))

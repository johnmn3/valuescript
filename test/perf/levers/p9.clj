;; lever P9 — building values that must exist (docs/perf-research/GEOMEAN-LEVERS.md §4.2 P9; gate vec-assoc-transient
;; §6: ÷28). Commits:
;;   f72cf0fbae4  analyzer (zh-init-ok?) — the zh in-place loop (assoc → assoc! over (transient seed)) takes an
;;                accumulator seeded from a LOCAL: a bare symbol bound outside the loop (a fn argument, an outer let),
;;                where only an empty literal was a seed before; the rewritten loop runs under (vector? seed), else the
;;                loop as written. (transient v) copies v into a fresh builder: v is never written.
;;                Test test/vs/zh_local_seed_test.vs (bump-all: (loop [acc v i 0] ... (assoc acc i (* 10 (get acc i)))).
;;   2a8468f6de6  kernel program_runtime — persistent! builds its vector (accvec's n linear conjs) under ONE pm guard,
;;                not one per element.
;; Scoreboard rows (prim_rows.clj, verbatim):
;;   vec-assoc   (loop [i 0 v v] ... (assoc v (rem i 1000) i)) — the seed is the argument v: the zh rewrite now fires
;;               (f72cf0fbae4). Expected: much faster (toward the ÷28 gate).
;;   vec-conj    (loop [i 0 v []] ... (conj v i)) — already zh (empty seed); persistent! of n elements is one guard now
;;               (2a8468f6de6; §4.2: persistent! 30 % of the row). Expected: faster.
;;   map-assoc   an empty-map seed, already zh; persistent! of a map is not the vector build the kernel commit changed.
;;               Expected: flat.
;;   alloc-vec2, alloc-map2 — a literal built from the carried value, not an assoc / conj step: neither commit's shape.
;;               Listed under P9 by §4.2 (aggregates); expected: flat. They are here so a move on them is seen, not
;;               credited to this lever.
;; Micro rows:
;;   p9-seed-assoc   the test's bump-all shape: (loop [acc v i 0] (if (< i (count acc)) (recur (assoc acc i (* 10 (get acc
;;                   i))) (inc i)) acc)) with v a fn argument, n/1000 passes over a 1000-element vector. The local-seed
;;                   arm and nothing else. Expected: much faster.
;;   p9-conj-1000    1000 conjs onto an empty seed, then persistent!, n/1000 times — persistent! of a 1000-element
;;                   builder per pass, so the per-element guard 2a8468f6de6 removed is a large share. Expected: faster.
;;   VS:   VS_MAX_THREADS=1 bin/vs run test/perf/levers/p9.clj 100000
;;   JVM:  clojure -M -i test/perf/levers/p9.clj -e '(perfc.lever-p9/-main "100000")'
(ns perfc.lever-p9)

(defn map-assoc [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m (rem i 1000) i)) (count m))))
(defn vec-conj [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) (count v))))
(defn vec-assoc [n v] (loop [i 0 v v] (if (< i n) (recur (inc i) (assoc v (rem i 1000) i)) (count v))))
(defn alloc-vec2 [n] (loop [i 0 v [0 0]] (if (< i n) (recur (inc i) [i (nth v 0)]) (+ (nth v 0) (nth v 1)))))
(defn alloc-map2 [n] (loop [i 0 m {:a 0 :b 0}] (if (< i n) (recur (inc i) {:a i :b (:a m)}) (+ (:a m) (:b m)))))

(defn p9-bump [v] (loop [acc v i 0] (if (< i (count acc)) (recur (assoc acc i (* 10 (get acc i))) (inc i)) acc)))
(defn p9-seed-assoc [n v] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (+ acc (nth (p9-bump v) (rem (+ k 999) 1000)))) acc)))
(defn p9-build [] (loop [j 0 v []] (if (< j 1000) (recur (inc j) (conj v j)) v)))
(defn p9-conj-1000 [n] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (+ acc (nth (p9-build) (rem (+ k 999) 1000)))) acc)))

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
    (row "vec-assoc" n #(vec-assoc n v))
    (row "vec-conj" n #(vec-conj n))
    (row "map-assoc" n #(map-assoc n))
    (row "alloc-vec2" n #(alloc-vec2 n))
    (row "alloc-map2" n #(alloc-map2 n))
    (row "p9-seed-assoc" n #(p9-seed-assoc n v))
    (row "p9-conj-1000" n #(p9-conj-1000 n))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))

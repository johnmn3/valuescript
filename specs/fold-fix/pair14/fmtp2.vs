;; Format-path probe v2: internal reps, median reported; splits the entry-access cost.
(def stations (mapv #(str "Station" %) (range 413)))
(def stats (reduce (fn [m i] (assoc m (nth stations i) [(* -1 i) (* 37 i) (* 2 i) (+ 100 i)])) {} (range 413)))
(def vecs (mapv (fn [i] [(* -1 i) (* 37 i) (* 2 i) (+ 100 i)]) (range 413)))
(defn med [xs] (nth (sort xs) (quot (count xs) 2)))
(defn bench [label f]
  (f)
  (let [ts (mapv (fn [_] (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)] (quot (- t1 t0) 1000))) (range 7))]
    (println label "median-us" (med ts))))
(bench "seq-only" #(seq stats))
(bench "walk-keys" #(reduce (fn [a e] (+ a (count (nth e 0)))) 0 (seq stats)))
(bench "walk-vals" #(reduce (fn [a e] (+ a (nth (nth e 1) 3))) 0 (seq stats)))
(bench "vec-nth" #(reduce (fn [a v] (+ a (nth v 3))) 0 vecs))
(bench "reduce-kv" #(reduce-kv (fn [a k v] (+ a (nth v 3))) 0 stats))
(bench "into-vec" #(into [] stats))
(defn fmt-tenths [t] (str (quot t 10) "." (mod (if (neg? t) (- t) t) 10)))
(bench "format-full" #(clojure.string/join ", " (map (fn [e] (str (nth e 0) "=" (fmt-tenths (nth (nth e 1) 0)) "/" (fmt-tenths (quot (nth (nth e 1) 1) (nth (nth e 1) 3))) "/" (fmt-tenths (nth (nth e 1) 2)))) (sort-by first (seq stats)))))

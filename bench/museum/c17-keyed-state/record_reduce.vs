(ns museum.record-reduce)
;; c17 records as reduce state: defrecord Stats folded over n values with ->Stats; the record never escapes the
;; reduce until the end.
;; args: <n>

(defrecord Stats [n sum lo hi])

(defn add [s x]
  (->Stats (inc (:n s)) (+ (:sum s) x) (min (:lo s) x) (max (:hi s) x)))

(defn run [n]
  (let [s (reduce add (->Stats 0 0 Long/MAX_VALUE Long/MIN_VALUE) (map #(- (mod (* % 7919) 20011) 10000) (range n)))]
    [(:n s) (:sum s) (:lo s) (:hi s)]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))

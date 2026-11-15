(defn now [] (System/nanoTime))
(defn run [label x]
  (let [t0 (now) h1 (hash x) t1 (now) h2 (hash x) t2 (now)
        t3 (now) _ (dotimes [_ 100000] (hash x)) t4 (now)
        m (zipmap (map (fn [i] [i (inc i)]) (range 2000)) (range 2000))
        t5 (now) _ (dotimes [i 2000] (get m [i (inc i)])) t6 (now)]
    (println label "hash1-ns" (- t1 t0) "hash2-ns" (- t2 t1) "hash-x100k-ns" (- t4 t3)
             "get-vec-key-x2000-ns" (- t6 t5) "eq" (= h1 h2))))
(run "vec-1000" (vec (range 1000)))
(run "map-1000" (zipmap (range 1000) (range 1000)))
(run "list-1000" (apply list (range 1000)))
(run "vec-3" [1 2 3])

(ns q2-throw-pages
  "L24 isolation probe for the deftest red r4: pages after each of 50 rounds of eight caught throws through nested
   scopes; then the per-class counters of one round. Run on both builders.")
(defn build [n] (reduce (fn [m i] (assoc m i (* i 10))) {} (range n)))
(defn classes [s]
  (loop [i 0 acc []]
    (if (< i 16)
      (recur (inc i) (let [a (vs.core/rt-kstat-at s i) f (vs.core/rt-kstat-at s (+ 16 i))]
                       (if (or (> a 0) (> f 0)) (conj acc [i a f (- a f)]) acc)))
      acc)))
(defn tracked [f]
  (vs.core/rt-alloc-track-start)
  (f)
  (let [s (vs.core/rt-alloc-track-stop) r (classes s)]
    (vs.core/rt-kstat-free s)
    r))
(defn deep [d k]
  (let [m (build 50)]
    (if (= d 0)
      (throw (ex-info "x" {:m m}))
      (let [r (try (deep (dec d) k)
                   (catch Exception e
                     (if (= d k) (get (:m (ex-data e)) 49) (throw e))))]
        (if (= d k) (+ r (count m)) r)))))
(defn one [] (loop [k 1 acc []] (if (<= k 8) (recur (inc k) (conj acc (deep 8 k))) acc)))
(println "Q2 one" (one))
(println "Q2 pages0" (vs.core/rt-memory-pages))
(loop [i 0]
  (when (< i 50)
    (one)
    (when (= 0 (mod i 5)) (println "Q2 iter" i "pages" (vs.core/rt-memory-pages)))
    (recur (inc i))))
(println "Q2 pages end" (vs.core/rt-memory-pages))
(println "Q2 tracked one" (tracked (fn [] (count (one)))))
(println "Q2 tracked one" (tracked (fn [] (count (one)))))
(println "Q2 tracked deep8-1" (tracked (fn [] (deep 8 1))))
(println "Q2 tracked deep1-1" (tracked (fn [] (deep 1 1))))
(println "Q2 tracked catch-only" (tracked (fn [] (try (throw (ex-info "x" {:a 1})) (catch Exception e 7)))))
(println "Q2 tracked catch-map" (tracked (fn [] (try (throw (ex-info "x" {:m (build 50)})) (catch Exception e (get (:m (ex-data e)) 49))))))

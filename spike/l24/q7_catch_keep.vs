(ns q7-catch-keep
  "L24 R4 sharpening: the catch answers a structure built in a scope the throw skipped; after churn it reads whole.")
(defn build [n] (reduce (fn [m i] (assoc m i (* i 10))) {} (range n)))
(defn churn [] (loop [i 0 acc 0] (if (< i 50) (recur (inc i) (+ acc (count (build 200)))) acc)))
(defn thrower [d] (let [m (build 60)] (if (= d 0) (throw (ex-info "x" {:m m})) (let [r (thrower (dec d))] (if (= d 1) r r)))))
(defn catcher [d] (try (thrower d) (catch Exception e (:m (ex-data e)))))
(defn catcher-vec [d] (try (thrower d) (catch Exception e (let [v (build 40)] [(:m (ex-data e)) v]))))
(let [m (catcher 5) c (churn) m2 (catcher 0) c2 (churn) [a b] (catcher-vec 3) c3 (churn)]
  (println "Q7 m count" (count m) "get-59" (get m 59) "free-bit" (vs.core/rt-kstat-block-free (vs.core/rt-addr m)) "churn" c)
  (println "Q7 m2 count" (count m2) "get-59" (get m2 59) "free-bit" (vs.core/rt-kstat-block-free (vs.core/rt-addr m2)) "churn" c2)
  (println "Q7 a count" (count a) "get-59" (get a 59) "free-bit" (vs.core/rt-kstat-block-free (vs.core/rt-addr a)) "b count" (count b) "get-39" (get b 39) "free-bit" (vs.core/rt-kstat-block-free (vs.core/rt-addr b)) "churn" c3))
(println "Q7 pages" (vs.core/rt-memory-pages))
(loop [i 0] (when (< i 30) (catcher 5) (catcher-vec 3) (recur (inc i))))
(println "Q7 pages after 30 rounds" (vs.core/rt-memory-pages))

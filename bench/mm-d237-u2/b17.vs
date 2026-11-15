(defn now [] (System/nanoTime))
(defn run [label s]
  (let [n (count s)
        t0 (now) c1 (count s) t1 (now) c2 (count s) t2 (now)
        k (- c1 5)
        t3 (now) x1 (nth s k) t4 (now) x2 (nth s k) t5 (now)
        t6 (now) y (dotimes [_ 1000] (nth s (- k 77))) t7 (now)]
    (println label "count" c1 "count1-ns" (- t1 t0) "count2-ns" (- t2 t1)
             "nth1-ns" (- t4 t3) "nth2-ns" (- t5 t4) "nth-x1000-ns" (- t7 t6) "eq" (= x1 x2))))
(let [t0 (now) a (apply str (repeat 1000000 "a")) t1 (now)]
  (println "build-ascii-1MB-ns" (- t1 t0))
  (run "ascii-1MB" a))
(let [t0 (now) u (apply str (repeat 500000 "é")) t1 (now)]
  (println "build-nonascii-1MB-ns" (- t1 t0))
  (run "nonascii-1MB" u))
(let [t0 (now) u (str (apply str (repeat 300000 "ab")) "é" (apply str (repeat 200000 "cd"))) t1 (now)]
  (println "build-mixed-1MB-ns" (- t1 t0))
  (run "mixed-1MB" u))

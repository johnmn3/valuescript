(defn run-aget [n]
  (let [a (int-array 64)]
    (loop [i 0 s 0] (if (< i n) (recur (+ i 1) (bit-or (+ s (aget a (bit-and i 63))) 0)) s))))
(let [n (js/parseInt (first *command-line-args*)) t0 (System/currentTimeMillis) r (run-aget n)]
  (println "aget" n r (- (System/currentTimeMillis) t0) "ms"))

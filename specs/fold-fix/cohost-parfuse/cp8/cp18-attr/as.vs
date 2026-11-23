(defn run-aset [n]
  (let [a (int-array 64)]
    (loop [i 0] (if (< i n) (do (aset a (bit-and i 63) (bit-or (* i 3) 0)) (recur (+ i 1))) (aget a 5)))))
(let [n (js/parseInt (first *command-line-args*)) t0 (System/currentTimeMillis) r (run-aset n)]
  (println "aset" n r (- (System/currentTimeMillis) t0) "ms"))

(defn run-toss [n]
  (loop [i 0 s 0] (if (< i n) (recur (+ i 1) (let [x (bit-xor s i)] (bit-and (+ x 7) 1048575))) s)))
(let [n (js/parseInt (first *command-line-args*)) t0 (System/currentTimeMillis) r (run-toss n)]
  (println "tossl" n r (- (System/currentTimeMillis) t0) "ms"))

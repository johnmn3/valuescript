(defn run-tossa [n]
  (let [a (int-array 8)]
    (loop [i 0 s 0] (if (< i n) (let [x (bit-and (+ (bit-xor s i) 7) 1048575)] (aset a (bit-and i 7) x) (recur (+ i 1) (bit-xor x (aget a (bit-and (+ i 3) 7))))) s))))
(let [n (js/parseInt (first *command-line-args*)) t0 (System/currentTimeMillis) r (run-tossa n)]
  (println "tossa" n r (- (System/currentTimeMillis) t0) "ms"))

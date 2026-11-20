(defn ld [v] (let [q (inc v)] q))
(def e (loop [i 0 out []] (if (>= i 3) out (let [c (inc i)] (recur (inc i) (conj out (ld c)))))))
(println e)

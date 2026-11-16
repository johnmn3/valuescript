(def e (loop [i 0 out []] (if (>= i 3) out (let [c (inc i)] (recur (inc i) (conj out (let [q (inc c)] q)))))))
(println e)

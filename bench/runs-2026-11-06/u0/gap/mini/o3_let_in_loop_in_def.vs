(def e (loop [i 0 out []] (if (>= i 3) out (recur (inc i) (conj out (let [a (inc i)] (str a)))))))
(println e)

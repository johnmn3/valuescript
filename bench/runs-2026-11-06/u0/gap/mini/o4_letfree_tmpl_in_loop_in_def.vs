(defn sq [v] (* v v))
(def e (loop [i 0 out []] (if (>= i 3) out (recur (inc i) (conj out (sq i))))))
(println e)

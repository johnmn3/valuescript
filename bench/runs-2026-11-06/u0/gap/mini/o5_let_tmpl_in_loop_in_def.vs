(defn ld [v] (let [q (inc v)] q))
(def e (loop [i 0 out []] (if (>= i 3) out (recur (inc i) (conj out (ld i))))))
(println e)

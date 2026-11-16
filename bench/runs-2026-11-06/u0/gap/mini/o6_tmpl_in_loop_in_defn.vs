(defn fmt-tenths [v]
  (let [neg (neg? v)
        a (if neg (- v) v)]
    (str (if neg "-" "") (quot a 10) "." (rem a 10))))
(defn g [] (loop [i 0 out []] (if (>= i 3) out (recur (inc i) (conj out (fmt-tenths i))))))
(println (g))

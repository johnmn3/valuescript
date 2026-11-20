(defn fmt-tenths [v]
  (let [neg (neg? v)
        a (if neg (- v) v)]
    (str (if neg "-" "") (quot a 10) "." (rem a 10))))
(def e (fmt-tenths 5))
(println e)

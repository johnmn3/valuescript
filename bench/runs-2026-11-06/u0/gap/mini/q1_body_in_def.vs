(def e (let [v 5 neg (neg? v) a (if neg (- v) v)] (str (if neg "-" "") (quot a 10) "." (rem a 10))))
(println e)

;; the loop in a one-argument defn the def calls with a var
(def n 3)
(defn f [k] (loop [i 0 out []] (if (>= i k) out (recur (inc i) (conj out i)))))
(def e (f n))
(println e)

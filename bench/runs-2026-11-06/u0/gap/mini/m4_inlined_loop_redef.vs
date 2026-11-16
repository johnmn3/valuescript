;; m2 with ^:redef: no template, the def's init stays a call
(defn ^:redef f [] (loop [i 0 out []] (if (>= i 3) out (recur (inc i) (conj out i)))))
(def e (f))
(println e)

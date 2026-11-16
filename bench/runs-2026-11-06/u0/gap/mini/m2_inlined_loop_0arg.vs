;; the same loop in a zero-argument defn the def calls (THE INLINER copies it into the def's init)
(defn f [] (loop [i 0 out []] (if (>= i 3) out (recur (inc i) (conj out i)))))
(def e (f))
(println e)

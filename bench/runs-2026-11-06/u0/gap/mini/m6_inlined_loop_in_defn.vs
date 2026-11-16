;; the loop template inlined into a DEFN's body (a fn root, not a value def)
(defn f [] (loop [i 0 out []] (if (>= i 3) out (recur (inc i) (conj out i)))))
(defn g [] (f))
(println (g))

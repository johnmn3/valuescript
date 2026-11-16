;; the loop template called from a non-def top-level form (no inlining: only DEF roots inline)
(defn f [] (loop [i 0 out []] (if (>= i 3) out (recur (inc i) (conj out i)))))
(println (f))

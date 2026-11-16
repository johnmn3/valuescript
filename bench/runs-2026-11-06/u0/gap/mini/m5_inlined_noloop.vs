;; a template with no loop, inlined into a def's init
(defn f [k] (conj [] k (inc k)))
(def e (f 3))
(println e)

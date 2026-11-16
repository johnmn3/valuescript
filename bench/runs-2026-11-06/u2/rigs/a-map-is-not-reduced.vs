;; K3 red 1 (brief §3 K3): a plain two-entry map {:vs-type "clojure.lang.Reduced" :val 9} returned by the step must NOT
;; stop the reduce — Clojure answers the map; today prog-h-reduced? (core.vs:7674-7680) reads it as a Reduced and
;; reduce/3 answers 9.
(println (reduce (fn [a x] {:vs-type "clojure.lang.Reduced" :val 9}) 0 [1 2]))

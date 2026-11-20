;; K3 red 2 (brief §3 K3): Clojure's Reduced compares by identity, so (= (reduced 1) (reduced 1)) is false; today the
;; map stand-in (core.vs:7681) compares by value and answers true. The second line reads class, deref and the printer.
(println (= (reduced 1) (reduced 1)))
(println (class (reduced 1)) @(reduced 2) (pr-str (reduced 3)))

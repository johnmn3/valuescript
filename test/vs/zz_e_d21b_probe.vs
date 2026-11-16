;; Landing E D21 probe B — par-xf-apply over (range 10) must answer the
;; incremented vector; exercises the same fold slice machinery at n=10.
(ns e-d21b-probe)
(println "D21B" (par-xf-apply (map inc) (range 10)))

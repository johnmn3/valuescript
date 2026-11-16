(ns flatuse.flat
  "The tiny use through eve.flat's public surface on ValueScript. eve.flat reaches each lane by requiring-resolve; on
   VS a namespace is found only when it is linked into the program, so the lane namespace is required here as well.
   A measurement probe (lane M eve-pin), not product code."
  (:require [eve.flat :as flat]
            [eve.flat.chunk]))

(def recs [{:id 1 :name "a" :score 1.5 :active true}
           {:id 2 :name "b" :score 3.0 :active false}])

(println "USE step 1: flat/pack")
(def p (flat/pack recs))
(println "USE step 2: flat/bytes")
(def b (flat/bytes p))
(println "USE packed bytes:" (alength b))
(println "USE step 3: flat/open")
(def f (flat/open b))
(println "USE count:" (count f))
(println "USE field :score of row 1:" (:score (nth f 1)))

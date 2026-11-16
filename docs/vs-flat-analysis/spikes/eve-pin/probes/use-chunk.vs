(ns flatuse.chunk
  "The tiny use of eve.flat.chunk on ValueScript: pack a small vector of maps, open the bytes, read one field.
   A measurement probe (lane M eve-pin), not product code."
  (:require [eve.flat.chunk :as chunk]))

(def recs [{:id 1 :name "a" :score 1.5 :active true}
           {:id 2 :name "b" :score 3.0 :active false}
           {:id 3 :name "c" :score 4.5 :active true}])

(println "USE step 1: pack")
(def p (chunk/pack recs))
(println "USE packed handle type:" (str (type p)))
(println "USE step 2: bytes")
(def b (chunk/bytes p))
(println "USE packed bytes:" (alength b))
(println "USE step 3: open")
(def f (chunk/open b))
(println "USE count:" (count f))
(println "USE field :score of row 1:" (:score (nth f 1)))
(println "USE field :name of row 2:" (:name (nth f 2)))
(println "USE = plain:" (= f recs))

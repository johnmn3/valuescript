(ns flatuse.column
  "The tiny use of eve.flat.column on ValueScript: encode a column of 40 longs, open the segment, read one row in
   place, sum it in place. A measurement probe (lane M eve-pin), not product code."
  (:require [eve.flat.column :as col]))

(def xs (vec (range 100 140)))
(println "USE step 1: encode-column of" (count xs) "longs")
(def seg (col/encode-column xs {}))
(println "USE segment bytes:" (alength seg))
(println "USE step 2: open-column")
(def c (col/open-column seg 0 (count xs) {:bytes seg}))
(println "USE kind:" (:kind c) "n:" (:n c))
(println "USE col-ref 5:" (col/col-ref c 5))
(println "USE scan-sum:" (col/scan-sum c) "expected" (reduce + xs))

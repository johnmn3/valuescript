(ns flatuse.source
  "The tiny use of eve.flat.source on ValueScript: a type implementing IFieldSource (what a generated flat sister
   reads its fields through), called through the protocol. A measurement probe (lane M eve-pin), not product code."
  (:require [eve.flat.source :as src]))

(deftype MapSource [m bs]
  src/IFieldSource
  (-field [_ kw] (get m kw))
  (-field-map [_] m)
  (-source-bytes [_] bs))

(def s (MapSource. {:id 7 :score 1.5} (byte-array 4)))
(println "USE -field :score ->" (src/-field s :score))
(println "USE -field-map ->" (pr-str (src/-field-map s)))
(println "USE -source-bytes length ->" (alength (src/-source-bytes s)))
(println "USE satisfies? ->" (satisfies? src/IFieldSource s))

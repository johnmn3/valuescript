(ns flatuse.deftype-inline
  "ONE eve/deftype type defined in the program itself, through eve.deftype's public macro.
   A measurement probe (lane M eve-pin)."
  (:require [eve.deftype :as eve]))

(defprotocol IFruit (fruit [this]))

(eve/deftype Apple [^:int32 n label]
  IFruit
  (fruit [_] [:apple n label]))

(println "USE ->Apple:" (fruit (->Apple 1 "one")))
(println "USE Apple?:" (Apple? (->Apple 2 "two")))

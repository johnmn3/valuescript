(ns java.text.NumberFormat
  "java.text.NumberFormat — named by Selmer's currency filter (K6); not carried: its factories throw
   java.lang.UnsupportedOperationException." {:vs/lang true}
  (:require [vs.interop :as i]))

(defn getCurrencyInstance [& _]
  (i/throw! "java.lang.UnsupportedOperationException" "java.text.NumberFormat is not carried on this runtime"))

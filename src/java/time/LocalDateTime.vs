(ns java.time.LocalDateTime
  "java.time.LocalDateTime — named by Selmer's date filter (K6); not carried: its factories throw
   java.lang.UnsupportedOperationException." {:vs/lang true}
  (:require [vs.interop :as i]))

(defn ofInstant [instant zone]
  (i/throw! "java.lang.UnsupportedOperationException" "java.time.LocalDateTime is not carried on this runtime"))

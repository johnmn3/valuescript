;; d_var_intern — a var interned per call under a FRESH name (intern), and a var re-def'd under a fixed name
(ns d-var-intern (:require [soak-lib :as s]))
(def W 20)
(def fixed 0)
(defn round [r]
  (dotimes [i W]
    (intern 'd-var-intern (symbol (str "v" r "-" i)) [r i])
    (alter-var-root #'fixed (fn [_] {:r r :i i}))))
(s/soak "d_var_intern" 200 20 round)

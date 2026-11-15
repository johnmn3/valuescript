;; d_keyword_fresh — a FRESH keyword and symbol minted per call ((keyword (str …)) — e.g. parsing untrusted JSON keys
;; into keywords): the keyword table interns every one. Clojure's interned keywords are weakly held (GC'd when unused);
;; here the question is whether the table, or its leaves, ever release one
(ns d-keyword-fresh (:require [soak-lib :as s]))
(def W 50)
(defn round [r]
  (dotimes [i W]
    (let [k (keyword (str "k" r "-" i))
          y (symbol (str "s" r "-" i))]
      (count (str (name k) (name y))))))
(s/soak "d_keyword_fresh" 200 20 round)

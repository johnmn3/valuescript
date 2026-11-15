;; d_keyword_reuse — d_keyword_fresh over a BOUNDED name domain: after warm-up every keyword is already interned
(ns d-keyword-reuse (:require [soak-lib :as s]))
(def W 50)
(defn round [r]
  (dotimes [i W]
    (let [k (keyword (str "k" (mod i 20)))
          y (symbol (str "s" (mod i 20)))]
      (count (str (name k) (name y))))))
(s/soak "d_keyword_reuse" 200 20 round)

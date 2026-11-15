;; c_memoize_hit — a memoized fn over a BOUNDED argument domain: after the first round every call is a cache hit
(ns c-memoize-hit (:require [soak-lib :as s]))
(def K 100) (def W 50)
(def f (memoize (fn [x] (vec (range (mod x 7))))))
(defn round [r] (dotimes [i W] (count (f (mod (+ (* r W) i) K)))))
(s/soak "c_memoize_hit" 200 20 round)

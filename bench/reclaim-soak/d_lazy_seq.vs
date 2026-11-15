;; d_lazy_seq — lazy seqs realized and dropped (map / filter / partition / concat), plus an infinite seq taken
(ns d-lazy-seq (:require [soak-lib :as s]))
(def W 20)
(defn round [r]
  (dotimes [i W]
    (let [xs (filter even? (map inc (range 200)))
          ps (partition 3 xs)
          c (concat xs (take 50 (iterate inc r)))]
      (+ (count ps) (count c) (reduce + (take 10 (repeat i)))))))
(s/soak "d_lazy_seq" 200 20 round)

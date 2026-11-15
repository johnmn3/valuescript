;; L24 S1 P3 (R3 by hand): a value built inside a hand-opened unit and STORED into a holder that outlives it — an
;; atom (the write's hold), a def (the var's hold) — read after the toss: whole, root free-bit 0.
(ns l24-p3)
(defn build [n] (reduce (fn [m i] (assoc m i (* i 10))) {} (range n)))
(def a (atom nil))
(let [m (vs.core/rt-unit-begin)]
  (reset! a (build 500))
  (def dv (build 300))
  (vs.core/rt-unit-end m))
(let [churn (loop [i 0 acc []] (if (< i 50) (recur (inc i) (conj acc (build 200))) acc))]
  (println (str "P3 atom: free-bit=" (vs.core/rt-kstat-block-free (vs.core/rt-addr @a)) " whole=" (= 4990 (get @a 499)) " count=" (count @a)))
  (println (str "P3 def: free-bit=" (vs.core/rt-kstat-block-free (vs.core/rt-addr dv)) " whole=" (= 2990 (get dv 299)) " count=" (count dv) " churn=" (count churn))))

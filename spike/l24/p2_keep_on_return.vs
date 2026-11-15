;; L24 S1 P2 (R2): a value built inside a hand-opened unit and RETURNED out of it. With the existing ops (keep into
;; the innermost scope only; the toss drops that scope) the root's free bit after the toss says whether the return
;; survives: 0 = live, 1 = freed (K1 of STATUS 1:58 PM). Reads: rt-addr, rt-kstat-block-free.
(ns l24-p2)
(defn build [n] (reduce (fn [m i] (assoc m i (* i 10))) {} (range n)))
;; S2: the let IS the scope (the hand-opened unit of S1 is gone: a unit tossed inside a let frees what the let bound, now that
;; the let holds nothing — its own scope keeps the value)
(defn ret [n] (let [v (build n)] v))
(let [v (ret 2000)
      a (vs.core/rt-addr v)]
  (println (str "P2 returned root free-bit=" (vs.core/rt-kstat-block-free a) " count=" (count v) " get-1999=" (get v 1999))))
(let [v (ret 2000)
      a (vs.core/rt-addr v)
      churn (loop [i 0 acc []] (if (< i 50) (recur (inc i) (conj acc (build 200))) acc))]
  (println (str "P2 after churn: root free-bit=" (vs.core/rt-kstat-block-free a) " count=" (count v) " get-1999=" (get v 1999) " churn=" (count churn))))

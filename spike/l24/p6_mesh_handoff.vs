;; L24 S1 P6 (R5 b): a value built on a WORKER (a thread-future's body) and delivered to main. The mesh's task is a
;; unit (transform.py: rt-unit-end runs BEFORE the result is stored for the joiner), so with no keep across the
;; hand-off the delivered root's free bit reads 1. Run: vs mesh vs/spike/l24/p6_mesh_handoff.vs --workers 2
(ns l24-p6 (:require [vs.thread :refer [thread-future thread-join]]))
(defn build [n] (reduce (fn [m i] (assoc m i (* i 10))) {} (range n)))
(let [v (thread-join (thread-future (fn [] (build 2000))))
      a (vs.core/rt-addr v)]
  (println (str "P6 delivered root free-bit=" (vs.core/rt-kstat-block-free a) " count=" (count v) " get-1999=" (get v 1999))))
(let [vs (loop [i 0 acc []] (if (< i 8) (recur (inc i) (conj acc (thread-future (fn [] (build 300))))) acc))
      rs (mapv thread-join vs)
      bits (mapv (fn [r] (vs.core/rt-kstat-block-free (vs.core/rt-addr r))) rs)]
  (println (str "P6 eight deliveries: free-bits=" (pr-str bits) " wholes=" (pr-str (mapv (fn [r] (= 2990 (get r 299))) rs)))))

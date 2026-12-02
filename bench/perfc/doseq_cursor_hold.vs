(ns hold (:require [vs.memstat :as m]))
;; does a doseq over a lazy seq hold its head? live blocks at the LAST element of n, for today's expansion, the cursor
;; walk as built (the temp in the first binding's init alone) and the first draft (the collection in a let around the loop)
(defn live-blocks [] (reduce + (:live (:classes (m/snapshot)))))
(defn lazy-of [n] (map (fn [i] (+ i 1)) (range n)))
(defn today [n] (let [out (atom 0)] (doseq [x (lazy-of n)] (when (= x n) (reset! out (live-blocks)))) @out))
(defn built [n]
  (let [out (atom 0)]
    (loop [c (let [c0 (lazy-of n)] (if (vs.core/rt-kvec? c0) (if (< 0 (count c0)) c0 nil) (seq c0)))
           i (if (vs.core/rt-kvec? c) 0 -1)
           k (if (< i 0) 0 (count c))]
      (when c
        (let [x (if (< i 0) (first c) (nth c i))]
          (when (= x n) (reset! out (live-blocks)))
          (recur (if (< i 0) (next c) (if (< (+ i 1) k) c nil)) (if (< i 0) -1 (+ i 1)) k))))
    @out))
(defn draft [n]
  (let [out (atom 0)]
    (let [c0 (lazy-of n) k (if (vs.core/rt-kvec? c0) (count c0) -1)]
      (loop [c (if (< k 0) (seq c0) (if (< 0 k) c0 nil)) i (if (< k 0) -1 0)]
        (when c
          (let [x (if (< i 0) (first c) (nth c i))]
            (when (= x n) (reset! out (live-blocks)))
            (recur (if (< i 0) (next c) (if (< (+ i 1) k) c nil)) (if (< i 0) -1 (+ i 1)))))))
    @out))
(doseq [[nm f] [["today" today] ["built" built] ["draft" draft]]]
  (let [a (f 2000) b (f 20000)]
    (println "HOLD" nm "live at the last of 2,000:" a "of 20,000:" b "growth:" (- b a))))

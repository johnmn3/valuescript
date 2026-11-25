;; probe: tatwd_d3_bars' a-view-mapcat-stops-at-the-quota row, its measured bytes printed (bar 1,048,576 B)
(ns d3q (:require [vs.memstat :as m]))
(defn- alloc-bytes [f]
  (m/lap!)
  (let [r (f) [a _] (m/lap-bytes (m/lap!))] [r a]))
(doseq [n [100000 100000 10000 1000]]
  (let [[r a] (alloc-bytes (fn [] (first (sequence (mapcat (fn [_] (range n))) [1 2 3]))))]
    (println "D3Q n" n "r" r "bytes" a)))

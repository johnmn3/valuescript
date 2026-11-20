;; reduced_lap.vs — U2.0 item 1: the per-call cost of the `reduced?` probe F1's fused step runs once a row (vanilla's
;; fold-chunk__line-fold1 calls prog--reduced?--1 at two sites and prog--unreduced--1 at two, u1/runs/static.txt), to
;; restate U2.1's fold delta from the count × this cost. 10^6 calls over a long and over a vector, with a vs.memstat lap.
(ns reducedlap (:require [vs.memstat :as m]))
(defn lap [label f n]
  (m/lap!)
  (let [t0 (System/nanoTime)
        r (loop [i 0 c 0] (if (< i n) (recur (inc i) (if (f i) (inc c) c)) c))
        t (- (System/nanoTime) t0) ab (m/lap-bytes (m/lap!))]
    (println (str "ROW " label " n=" n " hits=" r " ns/call=" (quot t n) " alloc/call=" (quot (nth ab 0) n)))))
(def v [1 2 3])
(lap "reduced?-long" reduced? 1000000)
(lap "reduced?-vec" (fn [i] (reduced? v)) 1000000)
(lap "unreduced-long" (fn [i] (= i (unreduced i))) 1000000)
(lap "nil?-long" nil? 1000000)
(println "DONE")

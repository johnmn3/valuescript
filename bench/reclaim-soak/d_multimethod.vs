;; d_multimethod — a multimethod dispatched per call over a bounded dispatch domain, plus a protocol call
(ns d-multimethod (:require [soak-lib :as s]))
(def W 50)
(defmulti area :shape)
(defmethod area :sq [m] (* (:w m) (:w m)))
(defmethod area :rect [m] (* (:w m) (:h m)))
(defmethod area :default [m] 0)
(defprotocol P (pv [x]))
(defrecord R1 [a] P (pv [x] (:a x)))
(defn round [r]
  (dotimes [i W]
    (+ (area {:shape (nth [:sq :rect :tri] (mod i 3)) :w i :h r})
       (pv (->R1 i)))))
(s/soak "d_multimethod" 200 20 round)

;; lane D3: where the local multi-arity call's extra time goes — a 'cst ' fn object (leg_W2 -> fobjp -> fobj_call, no pick, no
;; second dispatch) against a plain local fn and the 'afn ' over a list (+ afn_pick + pcalln -> pcall2 -> clo-invoke2)
(ns afnrep2 (:require [vs.memstat :as m]))
(defn call-small [f n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (f (bit-and i 63) 1)) acc)))
(defn row [label f n]
  (let [t0 (System/nanoTime) r (call-small f n) t (/ (- (System/nanoTime) t0) 1000000.0)]
    (println (str "ROW " label " ms=" (long t)))))
(let [lm (fn ([a] a) ([a x] (+ a x)))
      lm1 (fn ([a x] (+ a x)) ([a] a))
      c (constantly 1)
      lf (fn [a x] (+ a x))]
  (dotimes [_ 3]
    (row "local-fn" lf 1000000)
    (row "cst" c 1000000)
    (row "afn-list arm 2nd" lm 1000000)
    (row "afn-list arm 1st" lm1 1000000)))

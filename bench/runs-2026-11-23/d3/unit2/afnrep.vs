;; lane D3: does an 'afn ' over a VECTOR of arms (core's rt-afn, read by index) call faster than one over a LIST (a local
;; multi-arity fn's lowering, read by the node walk)? small args, 10^6 calls through a parameter fn value
(ns afnrep (:require [vs.memstat :as m]))
(defn add2 [a x] (+ a x))
(defn call-small [f n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (f (bit-and i 63) 1)) acc)))
(defn row [label f n]
  (m/lap!)
  (let [t0 (System/nanoTime) r (call-small f n) t (/ (- (System/nanoTime) t0) 1000000.0) [a _] (m/lap-bytes (m/lap!))]
    (println (str "ROW " label " ms=" (long t) " B/call=" (/ (long (* 100 (/ a n))) 100.0)))))
(let [lm (fn ([a] a) ([a x] (+ a x)))
      vm (vs.core/rt-afn [1 (fn [a] a) 2 (fn [a x] (+ a x))])
      lf (fn [a x] (+ a x))]
  (dotimes [_ 3]
    (row "defn-as-value" add2 1000000)
    (row "local-fn" lf 1000000)
    (row "afn-list(local multi-arity)" lm 1000000)
    (row "afn-vector(rt-afn)" vm 1000000)))

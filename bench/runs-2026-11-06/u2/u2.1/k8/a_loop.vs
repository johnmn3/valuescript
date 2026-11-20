(ns k8a)

;; K8 (a): the loop counter `i` is boxed from i >= ~4,090 on when the loop body calls a fn VALUE (`f`), not when it calls
;; `+` inline or a defn by name. Three loops, identical but for the call; compile with --debug and read each function's wat.
(defn add2 [a x] (+ a x))
(defn b-small [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ (bit-and i 63) 1)) acc)))
(defn d-small [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (add2 (bit-and i 63) 1)) acc)))
(defn call-small [f n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (f (bit-and i 63) 1)) acc)))

(println (b-small 10000) (d-small 10000) (call-small + 10000))

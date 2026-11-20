(ns k8b)

;; K8 (b): a LOCAL multi-arity fn called through a fn value costs 7,141 ns and 3,552 B a call (5 class-5 + 5 class-7 blocks,
;; u2/k8/fnval_lap.out `local-multi-arity-fn/small`), where the same fn as a DEFN passed as a value costs 223 ns and 0 B.
;; Compile with --debug and read mk-local (the value-position closure) and call-small's fn-value call.
(defn multi ([x] x) ([x y] (+ x y)))
(defn mk-local [] (fn ([a] a) ([a x] (+ a x))))
(defn call-small [f n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (f (bit-and i 63) 1)) acc)))

(println (call-small multi 100) (call-small (mk-local) 100))

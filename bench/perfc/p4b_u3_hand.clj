(ns perfc.p4b-u3-hand (:require [vs.memstat :as ms]))
;; P4b / U3 (wave 8 PLAN §0.1), the hand gate across a call: the rows as prim_rows.clj writes them, beside the shape a
;; call-site-proven instance would compile to (the callee and its signature known when the caller compiles). args: <n>
;;   hof-call      today: (apply-f f1 n), apply-f calls g by value.
;;   hof-inst      the instance apply-f{g=f1}: the same loop, its call to g a direct call of f1 (which THE INLINER takes).
;;   proto-mono    today: (pm t i) on a (T1. 3) known at the site.
;;   proto-inst    the instance: T1's pm body called directly, its field k passed flattened as an argument.
;;   proto-inline  the same instance inlined: (+ x k) in the caller with k a local.
;; Each also with every number below 65,536 (-small), so the boxed-number cost (U1's) is separated from the call's.
(defn f1 [x] (+ x 3))
(defn apply-f [g n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (g i))) acc)))
(defn apply-f1 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (f1 i))) acc)))
(defprotocol P (pm [this x]))
(deftype T1 [k] P (pm [_ x] (+ x k)))
(defn t1-pm [k x] (+ x k))
(defn hof-call [n] (apply-f f1 n))
(defn hof-inst [n] (apply-f1 n))
(defn proto-mono [n] (let [t (T1. 3)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pm t i))) acc))))
(defn proto-inst [n] (let [k 3] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (t1-pm k i))) acc))))
(defn proto-inline [n] (let [k 3] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (+ i k))) acc))))
;; small: i and acc stay below 65,536
(defn apply-fs [g n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (bit-and (+ acc (g (bit-and i 1023))) 4095)) acc)))
(defn apply-f1s [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (bit-and (+ acc (f1 (bit-and i 1023))) 4095)) acc)))
(defn proto-mono-s [n] (let [t (T1. 3)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (bit-and (+ acc (pm t (bit-and i 1023))) 4095)) acc))))
(defn proto-inst-s [n] (let [k 3] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (bit-and (+ acc (t1-pm k (bit-and i 1023))) 4095)) acc))))

(defn frees [] (let [c (:counters (ms/tally))] (+ (nth c 4) (nth c 7))))
(defn per [d n] (/ (double (long (* 100 (/ (double d) n)))) 100.0))
(defn row [nm n g]
  (g)
  (let [a (frees) t0 (System/nanoTime) r (g) t1 (System/nanoTime) b (frees)]
    (println "ROW" nm "ns/op" (per (- t1 t0) n) "frees/op" (per (- b a) n) "=" r)))
(let [n (parse-long (first *command-line-args*))]
  (dotimes [_ 3]
    (row "hof-call" n #(hof-call n))
    (row "hof-inst" n #(hof-inst n))
    (row "proto-mono" n #(proto-mono n))
    (row "proto-inst" n #(proto-inst n))
    (row "proto-inline" n #(proto-inline n))
    (row "hof-call-small" n #(apply-fs f1 n))
    (row "hof-inst-small" n #(apply-f1s n))
    (row "proto-mono-small" n #(proto-mono-s n))
    (row "proto-inst-small" n #(proto-inst-s n))))

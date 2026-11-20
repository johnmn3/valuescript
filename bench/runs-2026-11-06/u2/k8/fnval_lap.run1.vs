(ns fnvallap
  (:require [vs.memstat :as m]))

;; K8: the fn-value call, attributed by size class. Every shape calls once per iteration (n calls), acc grows past the
;; small-int table (4096) so every sum is a boxed result. Block sizes by class:
;; [4 8 16 32 64 128 288 576 832 1088 1600 2112 3200 4224 10240 0]

(defn add2 [a x] (+ a x))

(defn lap-line [label n t lap]
  (let [nz (filterv (fn [c] (or (pos? (nth lap c)) (pos? (nth lap (+ 16 c))))) (range 16))
        parts (mapv (fn [c] (str "c" c "[" (nth (m/block-sizes) c) "B]=" (nth lap c) "/" (nth lap (+ 16 c)))) nz)
        ab (m/lap-bytes lap)]
    (println (str "ROW " label " n=" n " ns_per_call=" (long (/ (* t 1000000.0) n))
                  " allocB_per_call=" (/ (long (* 100 (/ (nth ab 0) n))) 100.0)
                  " classes(allocs/frees)=" (apply str (interpose " " parts))))
    (println (str "VEC " label " n=" n " " lap))))

(defn shape [label n f]
  (m/lap!)
  (let [t0 (System/nanoTime)
        r (f n)
        t (/ (- (System/nanoTime) t0) 1000000.0)
        lap (m/lap!)]
    (lap-line label n t lap)
    r))

;; baseline: the same loop, + inline (no fn value)
(defn s-inline [n]
  (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (inc i))) acc)))
;; + as a local fn value, every iteration
(defn s-plusval [n]
  (let [f +] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (f acc (inc i))) acc))))
;; the xf_bench2 loop-fnval shape (even i only)
(defn s-loop-fnval [n]
  (let [f +] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (even? i) (f acc (inc i)) acc)) acc))))
;; a local closure fn value
(defn s-localfn [n]
  (let [f (fn [a x] (+ a x))] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (f acc (inc i))) acc))))
;; a closure capturing one local
(defn s-capfn [n]
  (let [k 0 f (fn [a x] (+ a x k))] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (f acc (inc i))) acc))))
;; a top-level defn called directly
(defn s-defn-direct [n]
  (loop [i 0 acc 0] (if (< i n) (recur (inc i) (add2 acc (inc i))) acc)))
;; a top-level defn through a fn value (let [f add2])
(defn s-defn-val [n]
  (let [f add2] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (f acc (inc i))) acc))))
;; through (apply f args) with a literal arg vector
(defn s-apply [n]
  (let [f (fn [a x] (+ a x))] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (apply f [acc (inc i)])) acc))))
;; the 'afn ': a multi-arity fn value
(defn s-afn [n]
  (let [f (fn ([a] a) ([a x] (+ a x)))] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (f acc (inc i))) acc))))

(defn run-size [n]
  (println (str "SIZE " n))
  (shape "inline-baseline" n s-inline)
  (shape "plus-as-value" n s-plusval)
  (shape "loop-fnval(even-only,n/2 calls)" n s-loop-fnval)
  (shape "local-fn" n s-localfn)
  (shape "capturing-fn" n s-capfn)
  (shape "defn-direct" n s-defn-direct)
  (shape "defn-as-value" n s-defn-val)
  (shape "apply-f-args" n s-apply)
  (shape "afn-multi-arity" n s-afn))

(m/lap!)
(run-size 1000)
(run-size 1000)
(run-size 1000000)
(println "DONE")

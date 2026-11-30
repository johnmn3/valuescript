(ns destructured-view-alloc-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as ms]))

;; Wave 8 P4b, THE IN-FRAME VIEW (program_runtime.vs dvw_*): the allocation pin. A served aggregate is never built,
;; so a loop of 2,000 served reads frees nothing; built, each 2-vector or 2-key map frees 2 blocks (MEASURED on the
;; shipped pair f7a16406, bench/perfc/runs-2026-11-30/p4b-vec-return-2.txt: 2.0 frees an op). The pin reads THE TALLY's
;; freed and lost-attempt-frees counters (vs.memstat/tally): run it with VS_TALLY_STATS=1 so every free is counted.
;; Every number stays below 65,536, so no boxed long is made. The bound (n/20) leaves room for unrelated frees and is
;; 40x below the built path's 2n. The answers are pinned against Clojure 1.12 in destructured_view_test.vs.

(defn pair [x] [x (inc x)])
(defn pt [x y] {:x x :y y})

(defn frees []
  (let [c (:counters (ms/tally))] (+ (nth c 4) (nth c 7))))

(defn freed-by [f]
  (f)
  (let [a (frees) r (f) b (frees)] [r (- b a)]))

(def n 2000)

;; each shape a def root, as THE INLINER requires (it inlines calls in a def root, outside nested fns)
(defn kv [n] (loop [i 0 acc 0] (if (< i n) (let [[a b] (pair (bit-and i 1023))] (recur (inc i) (bit-and (+ acc a b) 4095))) acc)))
(defn cv [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (bit-and (+ acc (count [i i])) 4095)) acc)))
(defn cm [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (bit-and (+ acc (count {:a i :b i})) 4095)) acc)))
(defn km [n] (loop [i 0 acc 0] (if (< i n) (let [p (pt (bit-and i 1023) 1)] (recur (inc i) (bit-and (+ acc (:x p) (:y p)) 4095))) acc)))
(defn ev [n] (loop [i 0 keep nil] (if (< i n) (let [p (pair (bit-and i 1023))] (recur (inc i) p)) keep)))

(deftest known-callee-vector-is-never-built
  (let [[r d] (freed-by #(kv n))]
    (is (= 2304 r))
    (is (< d (quot n 20)))))

(deftest literal-count-is-never-built
  (let [[r d] (freed-by #(cv n))]
    (is (= 4000 r))
    (is (< d (quot n 20))))
  (let [[r d] (freed-by #(cm n))]
    (is (= 4000 r))
    (is (< d (quot n 20)))))

(deftest known-callee-map-is-never-built
  (let [[r d] (freed-by #(km n))]
    (is (= 2152 r))
    (is (< d (quot n 20)))))

(deftest an-escaping-vector-is-still-built
  ;; kept as loop state: each iteration's vector is built, and the one it replaces is freed
  (let [[r d] (freed-by #(ev n))]
    (is (= [975 976] r))
    (is (> d n))))

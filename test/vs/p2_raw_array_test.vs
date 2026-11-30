;; p2_raw_array_test.vs — wave-8 P2 (2026-11-30): THE ARRAY EDGE (jit_wasm.vs, vs.wasm.backend's twins). A parameter used as an array
;; of numbers is tested once at entry as a raw i64 array; in the rung body `(aget P i)` is one i64 load into the long its consumer
;; wants and `(aset P i v)` one i64 store — the index a local, a let-bound long, or an inline (rem i 1000) / (+ i 1).
;; MEASURED before (bench/perfc/runs-2026-11-30/p2-gate-shipped-1.txt, shipped pair f7a16406): an aget of a long array ~930 ns and an
;; allocation-prone row call (kind 4 took the row), an aset with an inline (rem i 1000) index 2,301 ns (the whole prog--aset--3 call).
;; Pinned as allocation counts (deterministic on any box) and answers; every answer is JVM Clojure 1.12's (checked 2026-11-30).
;; A frame with a Double literal takes its arrays of numbers as f64 arrays (the double half: one f64 load / store); an argument of
;; the other kind fails the entry test and runs the boxed body, answering as written. No Java interop: a bare probe pair does not
;; resolve the Java shims.
(ns p2-raw-array-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn get-local [n ^longs a] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (aget a i))) acc)))
(defn get-let [n ^longs a] (loop [i 0 acc 0] (if (< i n) (let [j (rem i 1000)] (recur (inc i) (+ acc (aget a j)))) acc)))
(defn get-rem [n ^longs a] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (aget a (rem i 1000)))) acc)))
(defn get-plus [n ^longs a] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (aget a (+ i 1)))) acc)))
(defn set-local [n ^longs a] (loop [i 0] (if (< i n) (do (aset a i (* i 2)) (recur (inc i))) (aget a 999))))
(defn set-let [n ^longs a] (loop [i 0] (if (< i n) (let [j (rem i 1000)] (aset a j i) (recur (inc i))) (aget a 999))))
(defn set-rem [n ^longs a] (loop [i 0] (if (< i n) (do (aset a (rem i 1000) i) (recur (inc i))) (aget a 999))))
(defn set-plus [n ^longs a] (loop [i 0] (if (< i n) (do (aset a (+ i 1) i) (recur (inc i))) (aget a 999))))
(defn lsum [n ^longs a] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (aget a i))) acc)))

(defn dget-rem [n ^doubles a] (loop [i 0 acc 0.0] (if (< i n) (recur (inc i) (+ acc (aget a (rem i 1000)))) acc)))
(defn dget-any [n a] (loop [i 0 acc 0.0] (if (< i n) (recur (inc i) (+ acc (aget a (rem i 1000)))) acc)))
(defn dset-rem [n ^doubles a] (loop [i 0] (if (< i n) (do (aset a (rem i 1000) (* 0.5 i)) (recur (inc i))) (aget a 999))))

(defn filled [] (let [a (long-array 1000)] (loop [i 0] (if (< i 1000) (do (aset a i (* i 3)) (recur (inc i))) a))))
(defn dfilled [] (let [a (double-array 1000)] (loop [i 0] (if (< i 1000) (do (aset a i (* 1.5 i)) (recur (inc i))) a))))

(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))

(deftest a-long-array-read-is-one-load
  (let [a (filled)]
    (testing "a local index"
      (let [[r n] (allocs (fn [] (get-local 1000 a)))] (is (= 1498500 r)) (is (< n 50))))
    (testing "a let-bound index"
      (let [[r n] (allocs (fn [] (get-let 10000 a)))] (is (= 14985000 r)) (is (< n 50))))
    (testing "an inline (rem i 1000) index"
      ;; before: ~930 ns an element through the row
      (let [[r n] (allocs (fn [] (get-rem 10000 a)))] (is (= 14985000 r)) (is (< n 50))))
    (testing "an inline (+ i 1) index"
      (let [[r n] (allocs (fn [] (get-plus 999 a)))] (is (= 1498500 r)) (is (< n 50))))))

(deftest a-long-array-write-is-one-store
  (testing "a local index, a computed value"
    (let [a (long-array 1000) [r n] (allocs (fn [] (set-local 1000 a)))]
      (is (= 1998 r)) (is (= 999000 (lsum 1000 a))) (is (< n 50))))
  (testing "a let-bound index"
    (let [a (long-array 1000) [r n] (allocs (fn [] (set-let 10000 a)))]
      (is (= 9999 r)) (is (= 9499500 (lsum 1000 a))) (is (< n 50))))
  (testing "an inline (rem i 1000) index"
    ;; before: 2,301 ns an element, the whole prog--aset--3 call
    (let [a (long-array 1000) [r n] (allocs (fn [] (set-rem 10000 a)))]
      (is (= 9999 r)) (is (= 9499500 (lsum 1000 a))) (is (< n 50))))
  (testing "an inline (+ i 1) index"
    (let [a (long-array 1000) [r n] (allocs (fn [] (set-plus 999 a)))]
      (is (= 998 r)) (is (= 498501 (lsum 1000 a))) (is (< n 50)))))

(deftest a-double-array-read-and-write-is-one-load-and-one-store
  (let [d (dfilled)]
    (let [[r n] (allocs (fn [] (dget-rem 10000 d)))] (is (= 7492500.0 r)) (is (< n 50))))
  (let [d (double-array 1000) [r n] (allocs (fn [] (dset-rem 10000 d)))]
    (is (= 4999.5 r)) (is (< n 50))))

(deftest the-edge-keeps-every-other-answer
  (testing "an array of the other kind runs the boxed body, answers as written"
    (is (= 7492500.0 (dget-any 10000 (let [o (object-array 1000)] (loop [i 0] (if (< i 1000) (do (aset o i (* 1.5 i)) (recur (inc i))) o))))))
    (is (= 7492500.0 (dget-any 10000 (dfilled))))
    (is (= 1498500 (get-local 1000 (long-array (range 0 3000 3))))))
  (testing "an index out of bounds is still the language's error"
    (is (thrown? Exception (get-plus 1000 (filled)))))
  (testing "an object array of Longs reads as before"
    (let [o (object-array [1 2 3])] (is (= 6 (+ (aget o 0) (aget o 1) (aget o 2)))))))

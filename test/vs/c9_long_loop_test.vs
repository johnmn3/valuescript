;; c9_long_loop_test.vs — perf-C (2026-12-01): C9'S RERUN IS F1'S LOOP. A C9 site whose slice plan is one slice reruns the
;; written form; that rerun now runs arm 2's long loop (P3, macros.vs -f1-arm2): the stage-less site through F1
;; (analyzer.vs f6-c9-walk-f1) and the mapped site, which C9 re-spells as a reduce of an eduction, with its reducer read as
;; clojure.core's (f1-view-site, F through f1-nored-f). MEASURED before (shipped pair fa6ad04c, one thread, a 1,000-long
;; vector): (reduce + 0 v) 1,308 ns and 1.65 allocations an element, (reduce + 0 (map inc v)) 1,222 / 1.64; the same mapped
;; site with VS_F6=0 173 / 0.007 (bench/perfc/runs-2026-12-01/where-shipped-fa6ad04c.txt).
;; Pinned as allocation counts over a 100-long vector — at most the fold floor (core.vs prog-h-fold-floor, 117), so ONE slice
;; at any thread count — and as answers at every size; every answer is JVM Clojure 1.12's. No Java interop. The sites sit in
;; top-level defns: F1 walks a defn's body, never a deftest's.
(ns c9-long-loop-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn sum [v] (reduce + 0 v))
(defn sum-inc [v] (reduce + 0 (map inc v)))
(defn sum2 [v] (reduce + v))
(defn prod [v] (reduce * 1 v))
(defn mx [v] (reduce max 0 v))
(defn sum-odd [v] (reduce + 0 (filter odd? v)))

(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))

(deftest one-slice-sites-run-the-long-loop
  (let [v (vec (range 100))]
    (let [[r n] (allocs (fn [] (sum v)))] (is (= 4950 r)) (is (< n 30)))
    (let [[r n] (allocs (fn [] (sum-inc v)))] (is (= 5050 r)) (is (< n 30)))
    (let [[r n] (allocs (fn [] (sum-odd v)))] (is (= 2500 r)) (is (< n 30)))
    (let [[r n] (allocs (fn [] (mx v)))] (is (= 99 r)) (is (< n 30)))))

(deftest answers-at-every-size
  (testing "empty, one, the two-arity reduce"
    (is (= 0 (sum [])))
    (is (= 7 (sum [7])))
    (is (= 0 (sum2 [])))
    (is (= 7 (sum2 [7])))
    (is (= 499500 (sum2 (vec (range 1000))))))
  (testing "counts around a leaf, the tail, a trie level, the fold floor"
    (doseq [n [2 31 32 33 63 64 65 116 117 118 233 234 235 1023 1024 1025 1057 32767 32768 32801 40000]]
      (is (= (quot (* n (dec n)) 2) (sum (vec (range n)))))
      (is (= (quot (* n (inc n)) 2) (sum-inc (vec (range n)))))))
  (testing "max, a product, a filter"
    (is (= 39999 (mx (vec (range 40000)))))
    (is (= 3628800 (prod [1 2 3 4 5 6 7 8 9 10])))
    (is (= 250000 (sum-odd (vec (range 1000)))))))

(deftest elements-that-are-no-small-long-hand-off
  (testing "a Double, a Long past i32, a Ratio: the answer is the serial reduce's"
    (is (= 499500.5 (sum (assoc (vec (range 1000)) 500 500.5))))
    (is (= 3000499200 (sum (assoc (vec (range 1000)) 300 3000000000))))
    (is (= 500500.5 (sum-inc (assoc (vec (range 1000)) 64 64.5))))
    (is (= 46.5 (sum (conj (vec (range 10)) 1.5))))
    (is (= 135000000000 (sum (vec (map (fn [x] (* x 3000000000)) (range 10))))))
    (is (= 13/2 (sum-inc [1/2 1 2]))))
  (testing "a subvec"
    (is (= 1124205 (sum (subvec (vec (range 2000)) 10 1500)))))
  (testing "a non-number in the middle is the language's error"
    (is (thrown? Exception (sum (vec (concat (range 5) [:a] (range 5 10))))))
    (is (thrown? Exception (sum-inc (vec (concat (range 5) [nil] (range 5 10)))))))
  (testing "a sum past Long/MAX_VALUE throws as the serial reduce; a partial past 2^62 answers the serial value"
    (is (thrown? Exception (sum (assoc (vec (repeat 100 0)) 50 9223372036854775807 51 1))))
    (is (= 9223372036854775800 (sum (assoc (vec (repeat 100 0)) 10 -10 60 9223372036854775800 90 10))))))

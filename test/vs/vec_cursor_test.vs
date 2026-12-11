;; vec_cursor_test.vs — perf-C (2026-12-01): THE CURSOR OVER A VECTOR, its first kernel. A stage-less (reduce + init v) over a
;; kernel vector of longs is summed from the vector's leaves where they lie (core.vs prog-h-vd-sum-range: the cursor an
;; index, a leaf checked once and read two loads an element, nothing built), and the fold's slices are ranges of the vector
;; — [lo hi], no copy — joined in order (prog-h-c9-vsum). Anything else takes the path it took: another element type, a
;; subvec, a seed that is no small Long, a partial past 2^62.
;; MEASURED before (shipped pair fa6ad04c, a 1,000-long vector): 1,224-1,283 ns and 1.65 allocations an element at one
;; thread, 1,625-1,976 at four (bench/perfc/runs-2026-12-01/c9-long-loop-proof-44dd8d46affddcf5.txt).
;; Pinned as allocation counts over a 1,000-long vector (one slice at any thread count: under two slices of 32,768) and as
;; answers at every size; every answer is JVM Clojure 1.12's. No Java interop. The sites sit in top-level defns.
(ns vec-cursor-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn sum [v] (reduce + 0 v))
(defn sum2 [v] (reduce + v))
(defn sum-from [v] (reduce + 1000 v))
(defn sum-let [n] (let [v (vec (range n))] (reduce + 0 v)))

(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))

(deftest a-vector-of-longs-is-summed-where-it-lies
  (let [v (vec (range 1000))]
    (let [[r n] (allocs (fn [] (sum v)))] (is (= 499500 r)) (is (< n 30)))
    (let [[r n] (allocs (fn [] (sum2 v)))] (is (= 499500 r)) (is (< n 30)))
    (let [[r n] (allocs (fn [] (sum-from v)))] (is (= 500500 r)) (is (< n 30))))
  (let [v (vec (range 40000)) [r n] (allocs (fn [] (sum v)))] (is (= 799980000 r)) (is (< n 30))))

(deftest answers-at-every-size
  (testing "empty, one, the two-arity reduce"
    (is (= 0 (sum [])))
    (is (= 7 (sum [7])))
    (is (= 0 (sum2 [])))
    (is (= 7 (sum2 [7])))
    (is (= 1000 (sum-from []))))
  (testing "counts around a leaf, the tail, a trie level"
    (doseq [n [2 31 32 33 63 64 65 1023 1024 1025 1057 32767 32768 32769 32801 40000]]
      (is (= (quot (* n (dec n)) 2) (sum (vec (range n)))))
      (is (= (quot (* n (dec n)) 2) (sum-let n)))))
  (testing "counts around the slice floor and past it: one slice, two, as many as there are processors"
    (doseq [n [65535 65536 65537 65568 98304 100000 131072 131073 262145 300000]]
      (is (= (quot (* n (dec n)) 2) (sum (vec (range n)))))))
  (testing "negatives and a seed"
    (is (= -4999950000 (sum (vec (map (fn [i] (- i)) (range 100000))))))
    (is (= 4999951000 (sum-from (vec (range 100000)))))))

(deftest anything-else-takes-the-path-it-took
  (testing "an element that is no small long — in the first slice, in a late one, in the tail"
    (is (= 499500.5 (sum (assoc (vec (range 1000)) 500 500.5))))
    (is (= 4999950000.5 (sum (assoc (vec (range 100000)) 3 3.5))))
    (is (= 4999950000.5 (sum (assoc (vec (range 100000)) 90000 90000.5))))
    (is (= 4999950000.5 (sum (assoc (vec (range 100000)) 99999 99999.5))))
    (is (= 7999860001 (sum (assoc (vec (range 100000)) 90000 3000000001))))
    (is (= 13/2 (sum [1/2 2 4]))))
  (testing "a subvec, a list, a set"
    (is (= 1124205 (sum (subvec (vec (range 2000)) 10 1500))))
    (is (= 4950 (sum (apply list (range 100)))))
    (is (= 4950 (sum (set (range 100))))))
  (testing "a seed that is no small Long"
    (is (= 499500.5 (reduce + 0.5 (vec (range 1000)))))
    (is (= 9223372036854775807 (reduce + 9223372036854775807 (vec (repeat 1000 0))))))
  (testing "a non-number in the middle is the language's error"
    (is (thrown? Exception (sum (vec (concat (range 5) [:a] (range 5 10))))))
    (is (thrown? Exception (sum (assoc (vec (range 100000)) 70000 nil)))))
  ;; type-system unit N (docs/type-system/UN-one-number-system.md §2.1 D1, §2.4a; John's ruling, 2026-12-11): the sum wraps, the wasm
  ;; instruction's answer, and throws "long overflow" only under --long-overflow throw. Before: an exception always
  (testing "a sum past Long/MAX_VALUE answers as the serial reduce (wrapped, or the throw under :throw); a partial past 2^62 answers the serial value"
    (is (= (if (= :throw (vs.core/long-overflow-mode)) "long overflow" -9223372036854775808)
           (try (sum (assoc (vec (repeat 100000 0)) 50 9223372036854775807 51 1)) (catch ArithmeticException e (ex-message e)))))
    (is (= 9223372036854775800 (sum (assoc (vec (repeat 100000 0)) 10 -10 60000 9223372036854775800 90000 10))))
    (is (= 6442450941 (sum (vec (repeat 3 2147483647)))))
    (is (= 214748364700000 (sum (vec (repeat 100000 2147483647)))))))

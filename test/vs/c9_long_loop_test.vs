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
  ;; type-system unit N (docs/type-system/UN-one-number-system.md §2.1 D1, §2.4a; John's ruling, 2026-12-11): the sum wraps, the wasm
  ;; instruction's answer, and throws "long overflow" only under --long-overflow throw. Before: an exception always
  (testing "a sum past Long/MAX_VALUE answers as the serial reduce (wrapped, or the throw under :throw); a partial past 2^62 answers the serial value"
    (is (= (if (= :throw (vs.core/long-overflow-mode)) "long overflow" -9223372036854775808)
           (try (sum (assoc (vec (repeat 100 0)) 50 9223372036854775807 51 1)) (catch ArithmeticException e (ex-message e)))))
    (is (= 9223372036854775800 (sum (assoc (vec (repeat 100 0)) 10 -10 60 9223372036854775800 90 10))))))

;; ── THE RERUN'S LOOP IS FOR WHAT F1 WALKS BY INDEX (perf-C 2026-12-01; core.vs prog-h-c9-loop-src?) ────────────────────
;; Over a kernel vector or a Long range the rerun of a stage-less reduce is F1's loop; over a list, a set, a lazy seq, a
;; sequence or an eduction of a held transducer it is the written form — core's own reduce. The first pairs that made
;; EVERY rerun F1's loop (44dd8d46affddcf5, e3deca97163dac57) answered the same and cost more. MEASURED there against the
;; shipped pair fa6ad04c, one thread, 1,000 elements (bench/perfc/runs-2026-12-01/c9-rerun-sources-e3deca97163dac57.txt),
;; ns an element / blocks a call: (reduce + 0 a-list) 318 / 647 -> 10,033 / 2,648; a set 3,418 / 2,104 -> 10,656 / 7,126;
;; (reduce max 0 a-list) 849 / 9 -> 6,020 / 2,010; a list of doubles from 0.0 3,949 / 5,023 -> 11,564 / 8,024;
;; (reduce + 0 (sequence xf v)) 3,971 -> 5,142 blocks; an eduction 1,302 -> 3,039. The pins below sit between the two.
;; Every answer is JVM Clojure 1.12's (gen.clj on this box).
(defn r-sum [c] (reduce + 0 c))
(defn r-max [c] (reduce max 0 c))
(defn r-sum-d [c] (reduce + 0.0 c))
(defn r-seq [xf v] (reduce + 0 (sequence xf v)))
(defn r-edu [xf v] (reduce + 0 (eduction xf v)))

(def r-srcs
  {"list" (apply list (range 1000)) "set" (set (range 1000)) "lazy" (map inc (range 1000)) "range" (range 1000)
   "range-d" (range 0.5 5) "range-down" (range 5 0 -1) "range-step-d" (range 0 1 0.25) "vector" (vec (range 1000))
   "empty-list" (list) "nil" nil "dlist" (apply list (map double (range 1000))) "entry" (first {3 4})
   "subvec" (subvec (vec (range 100)) 10 20)})

;; [source [sum max sum-from-0.0]]
(def r-expected
  [["list" [499500 999 499500.0]]
   ["set" [499500 999 499500.0]]
   ["lazy" [500500 1000 500500.0]]
   ["range" [499500 999 499500.0]]
   ["range-d" [12.5 4.5 12.5]]
   ["range-down" [15 5 15.0]]
   ["range-step-d" [1.5 0.75 1.5]]
   ["vector" [499500 999 499500.0]]
   ["empty-list" [0 0 0.0]]
   ["nil" [0 0 0.0]]
   ["dlist" [499500.0 999.0 499500.0]]
   ["entry" [7 4 7.0]]
   ["subvec" [145 19 145.0]]])

(deftest a-stage-less-reduce-answers-clojures-over-every-source
  (doseq [[nm want] r-expected]
    (let [c (get r-srcs nm)]
      (testing nm
        (is (= want [(r-sum c) (r-max c) (r-sum-d c)])))))
  (is (= [500500 250000 9 20]
         [(r-seq (map inc) (vec (range 1000))) (r-edu (comp (map inc) (filter odd?)) (vec (range 1000)))
          (r-seq (map inc) (list 1 2 3)) (r-edu (filter even?) (range 10))])))

(deftest the-rerun-over-a-source-that-is-no-vector-is-cores-own-reduce
  (let [l (get r-srcs "list") s (get r-srcs "set") dl (get r-srcs "dlist") v (get r-srcs "vector") rg (get r-srcs "range")
        xi (map inc) xf (comp (map inc) (filter odd?))]
    (testing "sources F1 does not walk by index: no more blocks than core's reduce makes"
      (is (< (nth (allocs (fn [] (r-sum l))) 1) 1300))
      (is (< (nth (allocs (fn [] (r-max l))) 1) 500))
      (is (< (nth (allocs (fn [] (r-sum s))) 1) 4000))
      (is (< (nth (allocs (fn [] (r-sum-d dl))) 1) 6500))
      (is (< (nth (allocs (fn [] (r-seq xi v))) 1) 4500))
      (is (< (nth (allocs (fn [] (r-edu xf v))) 1) 2000)))
    ;; over 100 elements — at most the fold floor, so ONE slice at any thread count, as this file's other pins (a
    ;; 1,000-long source splits at four threads and takes the parallel path, whose blocks are the engine's on every
    ;; pair). MEASURED, blocks a call, one and four threads alike (bench/perfc/runs-2026-12-01/
    ;; stack-proof-7f48f131a75a4710.txt): (reduce max 0 v) the shipped pair 113, this pair 5; (reduce + 0 a-range)
    ;; 132 and 35. This file's first cut pinned them over 1,000 elements from one-thread readings and failed at four
    ;; threads — where the shipped pair reads the same 1,460 and 692 as this one.
    (testing "sources it does: the loop's gain is kept"
      (let [v100 (vec (range 100))
            r100 (range 100)]
        (is (< (nth (allocs (fn [] (r-max v100))) 1) 60))
        (is (< (nth (allocs (fn [] (r-sum r100))) 1) 80))))))

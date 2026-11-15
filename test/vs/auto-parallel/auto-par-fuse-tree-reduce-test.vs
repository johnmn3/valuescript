;; gaps: APF-2 APF-10 · constraints: C5 C11 C2
;;
;; The D1 band of the deleted VSv2-native fusor's phase-4 suite (a8f515179^:test/vs/auto-par-fuse/phase-4-tree-reduce-
;; test.vs sections 1, 2, 4, 5): value equality of auto-par>> pipelines with the sequential reference over associative
;; reducers (+ * min max bit-or bit-and bit-xor), into-shapes ([] #{}), the cost gate's tiny seeds, and the non-fused
;; paths. WHAT THE VALUES PROVE: a serial outer reduce over the chunked, concatenated transducible group — not a
;; tree-reduce. APF-1 (the fusor's tree-reduce / fold-with-combiner emitters and the automatic ->> rewrite) is BY
;; RULING (a8f515179, operator 2026-08-06) and is not restored; auto-par>> emits (apply concat (pmap-sync …
;; (partition-all 1024 seed))) for a parallel-safe group and the (reduce f) step threads over that (C2); the values
;; hold for any serial outer reduce. The cost gate (C11) fires for (range n) literals under m-auto-par-min-size
;; (1024) — (range 1 11), (range 10) and (range 100) below are the sequential shape; (range 1024) is one chunk;
;; (range 100000) is 98 chunks.
;;
;; RED BY DESIGN on the committed builder (chain10, measured 2026-10-13 7:00 PM ET): `WALLED(compile rc 75: … Unable
;; to resolve symbol: auto-par>> in this context)` (R3). Green on a builder carrying L11's analyzer rows; then moves
;; back to vs/test/vs/auto-parallel/.
(ns auto-parallel.auto-par-fuse-tree-reduce-test
  (:require [clojure.test :refer [deftest is testing]]))

;; section 1 D1 equivalence — associative reducers preserve result equality
(deftest d1-sum-large-range
  (testing "auto-par>> (range 100000) (map inc) (reduce +) matches sequential"
    ;; (range 100000) = 0..99999. (map inc) = 1..100000. Sum = 100000*100001/2.
    (is (= 5000050000 (auto-par>> (range 100000) (map inc) (reduce +))))))

(deftest d1-sum-with-init
  (testing "auto-par>> with reduce init carries through"
    ;; (range 100000) -> (map inc) = 1..100000 -> (filter odd?) = 1,3,5,...,99999
    ;; (50000 odd numbers). Sum = 50000^2 = 2_500_000_000. Plus init 7 = 2_500_000_007.
    (is (= 2500000007 (auto-par>> (range 100000) (map inc)
                                  (filter odd?)
                                  (reduce + 7))))))

(deftest d1-product-small-range
  (testing "auto-par>> (* product) over factorial-style range"
    ;; 1*2*3*...*10 = 3628800. (range 1 11) = 1..10: ten elements, under the gate -> the sequential shape.
    (is (= 3628800 (auto-par>> (range 1 11) (reduce *))))))

(deftest d1-min-large-range
  (testing "auto-par>> min over large range"
    (is (= 1 (auto-par>> (range 100000) (map inc) (reduce min))))))

(deftest d1-max-large-range
  (testing "auto-par>> max over large range"
    ;; (range 100000) -> max = 99999. (map inc) -> 100000.
    (is (= 100000 (auto-par>> (range 100000) (map inc) (reduce max))))))

(deftest d1-bit-or-large
  (testing "auto-par>> bit-or over range — value-equal to sequential"
    (let [n 1024
          par (auto-par>> (range n) (reduce bit-or))
          seq (reduce bit-or (range n))]
      (is (= seq par)))))

(deftest d1-bit-and-large
  (testing "auto-par>> bit-and over range"
    (let [par (auto-par>> (range 1024) (map inc) (reduce bit-and))
          seq (reduce bit-and (map inc (range 1024)))]
      (is (= seq par)))))

(deftest d1-bit-xor-large
  (testing "auto-par>> bit-xor over range"
    (let [par (auto-par>> (range 1024) (reduce bit-xor))
          seq (reduce bit-xor (range 1024))]
      (is (= seq par)))))

;; section 2 into-shapes — vec / set merges match sequential
(deftest d1-into-vec-large
  (testing "auto-par>> (into []) over large range"
    (let [par (auto-par>> (range 1024) (map inc) (into []))
          seq (vec (map inc (range 1024)))]
      (is (= seq par)))))

(deftest d1-into-set-large
  (testing "auto-par>> (into #{}) over range with duplicates"
    ;; (concat (range 1024) (range 512 1536)) has duplicates 512..1023.
    ;; Set semantics preserve uniqueness: 1536 distinct.
    (let [par-result (auto-par>> (concat (range 1024) (range 512 1536)) (into #{}))]
      (is (= 1536 (count par-result)))
      (is (set? par-result)))))

;; section 4 cost-gate interaction — a small input takes the sequential shape (C11), still correct
(deftest cost-gate-tiny-still-correct
  (testing "tiny seed produces the correct sum through the sequential shape"
    ;; (range 10): the (range n) estimate is 10, under m-auto-par-min-size (1024), so the expansion is the x>>
    ;; shape (l06_c11_cost_gate_test.vs pins the shape; this file pins the value).
    (is (= 45 (auto-par>> (range 10) (reduce +))))
    ;; Even the (map inc) prefix variant.
    (is (= 55 (auto-par>> (range 10) (map inc) (reduce +))))))

;; section 5 regression — non-fused and non-auto paths keep working
(deftest regression-no-reduce-still-fuses
  (testing "auto-par>> with no reducer terminal still works"
    (let [par (auto-par>> (range 1024) (map inc))
          seq (vec (map inc (range 1024)))]
      (is (= seq (vec par))))))

(deftest regression-pure-reduce-without-par
  (testing "(reduce + (range 100)) without auto-par>> still produces 4950"
    (is (= 4950 (reduce + (range 100))))))

(deftest regression-mixed-pipeline
  (testing "->> with reduce + still produces correct value"
    (is (= 9 (->> [1 2 3] (map inc) (reduce +))))))

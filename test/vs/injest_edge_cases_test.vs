(ns injest-edge-cases-test
  "Port of injest/edge_cases_test.cljc — edge cases for injest macros."
  (:require [clojure.test :refer [deftest is testing]]))

;; ===================================================================
;; Empty threads — (macro x) returns x unchanged
;; ===================================================================

(deftest empty-thread-returns-identity
  (testing "+> with no forms returns x"
    (is (= 42 (+> 42)))
    (is (= nil (+> nil)))
    (is (= {:a 1} (+> {:a 1}))))
  (testing "+>> with no forms returns x"
    (is (= 42 (+>> 42)))
    (is (= "hello" (+>> "hello"))))
  (testing "x> with no forms returns x"
    (is (= [1 2 3] (x> [1 2 3]))))
  (testing "x>> with no forms returns x"
    (is (= [1 2 3] (x>> [1 2 3]))))
  (testing "=> with no forms returns x"
    (is (= 99 (=> 99))))
  (testing "=>> with no forms returns x"
    (is (= 99 (=>> 99)))))

;; ===================================================================
;; Single-form threads
;; ===================================================================

(deftest single-form-thread
  (testing "+> with single keyword lookup"
    (is (= 1 (+> {:a 1} :a))))
  (testing "+>> with single keyword lookup"
    (is (= 1 (+>> {:a 1} :a))))
  (testing "+> with single integer index"
    (is (= :b (+> [:a :b :c] 1))))
  (testing "+> with single fn"
    (is (= 2 (+> 1 inc))))
  (testing "x>> with single transducer"
    (is (= [2 3 4] (vec (x>> [1 2 3] (map inc)))))))

;; ===================================================================
;; Nil as initial value
;; ===================================================================

(deftest nil-initial-value
  (testing "+> with nil and keyword returns nil"
    (is (nil? (+> nil :a))))
  (testing "+>> with nil and keyword returns nil"
    (is (nil? (+>> nil :a))))
  (testing "x>> with nil values passes them through"
    (is (= [nil nil nil] (vec (x>> [nil nil nil] (map identity)))))))

;; ===================================================================
;; Empty collection inputs
;; ===================================================================

(deftest empty-collection-input
  (testing "x>> with empty vector"
    (is (= [] (vec (x>> [] (map inc))))))
  (testing "=>> with empty vector"
    (is (= [] (vec (=>> [] (map inc)))))))

;; ===================================================================
;; Large collection correctness
;; ===================================================================

(deftest large-collection
  (testing "x>> with 10k elements"
    (is (= (apply + (map inc (range 10000)))
           (x>> (range 10000) (map inc) (apply +)))))
  (testing "=>> with 10k elements"
    (is (= (apply + (map inc (range 10000)))
           (=>> (range 10000) (map inc) (apply +))))))

;; ===================================================================
;; Deeply nested path navigation
;; ===================================================================

(deftest deeply-nested-paths
  (testing "+> navigating 5 levels deep"
    (is (= :found
           (+> {:a {:b {:c {:d {:e :found}}}}}
               :a :b :c :d :e))))
  (testing "+>> navigating 5 levels deep"
    (is (= :found
           (+>> {:a {:b {:c {:d {:e :found}}}}}
                :a :b :c :d :e))))
  (testing "+> mixed path types deep"
    (is (= :val
           (+> {0 [nil {:a {"key" [0 :val]}}]}
               0 1 :a "key" 1)))))

;; ===================================================================
;; Mixed path types in one thread
;; ===================================================================

(deftest mixed-path-types
  (testing "path navigation then function call"
    (is (= "1" (+> {:a 1} :a str)))
    (is (= "1" (+>> {:a 1} :a str)))))

;; ===================================================================
;; Identity passthrough
;; ===================================================================

(deftest identity-passthrough
  (testing "+> with identity"
    (is (= 42 (+> 42 identity))))
  (testing "+>> with identity"
    (is (= 42 (+>> 42 identity))))
  (testing "x>> with (map identity) preserves collection"
    (is (= [1 2 3] (vec (x>> [1 2 3] (map identity)))))))

;; ===================================================================
;; Duplicate transducers
;; ===================================================================

(deftest duplicate-transducers
  (testing "x>> with two (map inc) applies both"
    (is (= [3 4 5] (vec (x>> [1 2 3] (map inc) (map inc))))))
  (testing "x>> with (filter even?) twice"
    (is (= [2 4] (vec (x>> [1 2 3 4 5] (filter even?) (filter even?)))))))

;; ===================================================================
;; Transducer with non-transducer interleaved
;; ===================================================================

(deftest interleaved-transducers-and-fns
  (testing "x>> with transducers then apply"
    (is (= 8 (x>> [1 2 3 4] (map inc) (filter odd?) (apply +)))))
  (testing "x>> with non-xf, xfs, non-xf"
    (is (= 10
           (x>> 10
                (range)
                (map inc)
                (filter even?)
                (apply max))))))

;; ===================================================================
;; Various sequence types
;; ===================================================================

(deftest various-sequence-types
  (testing "x>> works on vectors"
    (is (= [2 3 4] (vec (x>> [1 2 3] (map inc))))))
  (testing "x>> works on lazy seqs"
    (is (= [1 2 3 4 5] (vec (x>> (range 1 6) (map identity)))))))

;; ── Print results ─────────────────────────────────────────────────

(let [r (deref *test-results*)]
  (println (str "\ninjest-edge-cases-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))

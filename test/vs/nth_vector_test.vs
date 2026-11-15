(ns nth-vector-test
  (:require [clojure.test :refer [deftest is testing]]))

;; FIXES-d1.md unit a. A 2-arg `nth` on a vector (a kernel VEC, type-byte 18) is read whole by vs.core/vector-nth2
;; (program-runtime.wat $k7nthv): the total path's answer for every index, without the four host-leg layers of the
;; pair's kept `coll-nth-total` body (~2.05 us and ~354 B per read on B0 c0cd68b6). Two of that path's answers were
;; traps no `try` could catch — a non-number index, and NaN — and are now its own messages as catchable throws.

;; the caught Throwable's message (UP1 A3: a raise is a Throwable carrying its class and the message — the message string
;; itself before)
(defn caught [f] (try (f) (catch :default e (str "caught: " (ex-message e)))))

(deftest in-range-reads
  (testing "every in-range index reads its element"
    (is (= 10 (nth [10 20 30] 0)))
    (is (= 20 (nth [10 20 30] 1)))
    (is (= 30 (nth [10 20 30] 2)))
    (is (= :b (nth [:a :b] 1)))
    (is (= "y" (nth ["x" "y"] 1)))
    (is (= nil (nth [nil 1] 0)))
    (is (= [1 2] (nth [[1 2] [3]] 0)))
    (is (= -1245643825 (nth [1116352408 1899447441 -1245643825] 2))))
  (testing "a 64-element vector at every index, and a trie deeper than one leaf"
    (let [v (vec (range 64))]
      (is (= (range 64) (map (fn [i] (nth v i)) (range 64)))))
    (let [v (vec (range 5000))]
      (is (= 0 (nth v 0)))
      (is (= 1234 (nth v 1234)))
      (is (= 4999 (nth v 4999)))))
  (testing "an index from arithmetic and from a loop"
    (is (= 30 (nth [10 20 30] (+ 1 1))))
    (is (= 60 (loop [i 0 acc 0] (if (< i 3) (recur (inc i) (+ acc (nth [10 20 30] i))) acc)))))
  (testing "a fractional index reads its truncation, as the total path did"
    (is (= 20 (nth [10 20 30] 1.5)))
    (is (= 20 (nth [10 20 30] 1.9999)))
    (is (= 30 (nth [10 20 30] 2.5)))
    (is (= 20 (nth [10 20 30] 1.0)))))

(deftest out-of-range-is-catchable
  (is (= "caught: nth: index out of bounds: 5" (caught (fn [] (nth [10] 5)))))
  (is (= "caught: nth: index out of bounds: -1" (caught (fn [] (nth [10] -1)))))
  (is (= "caught: nth: index out of bounds: 3" (caught (fn [] (nth [10 20 30] 3)))))
  (is (= "caught: nth: index out of bounds: -0.5" (caught (fn [] (nth [10 20 30] -0.5)))))
  (is (= "caught: nth: index out of bounds: 3.5" (caught (fn [] (nth [10 20 30] 3.5)))))
  (is (= "caught: nth: index out of bounds: Infinity" (caught (fn [] (nth [10 20 30] ##Inf)))))
  (is (= "caught: nth: index out of bounds: 5000000000" (caught (fn [] (nth [10 20 30] 5000000000)))))
  (is (= "caught: nth: index out of bounds: 0" (caught (fn [] (nth [] 0)))))
  (is (= "caught: nth: index out of bounds: NaN" (caught (fn [] (nth [10 20 30] ##NaN))))))

(deftest non-number-index-is-catchable
  (is (= "caught: nth: index must be a number, got string" (caught (fn [] (nth [10] "x")))))
  (is (= "caught: nth: index must be a number, got object" (caught (fn [] (nth [10] nil)))))
  ;; a keyword is a value class of its own, never a string (UP1 A1, program-runtime.wat $pkwp), so js-typeof — the
  ;; message's word — says object, as it does for nil
  (is (= "caught: nth: index must be a number, got object" (caught (fn [] (nth [10] :k)))))
  (is (= "caught: nth: index must be a number, got bigint" (caught (fn [] (nth [10 20] 1N))))))

(deftest other-collections-keep-their-paths
  (is (= 3 (nth (list 1 2 3) 2)))
  (is (= \b (nth "abc" 1)))                       ;; a string's element is a char (UP1 A1)
  (is (= nil (nth nil 0)))
  (is (= nil (nth nil 5)))
  (is (= 3 (nth (map inc [0 1 2]) 2)))
  (is (= :nf (nth [10 20] 5 :nf)))
  (is (= 20 (nth [10 20] 1 :nf)))
  (is (= "caught: nth: index out of bounds: 4" (caught (fn [] (nth (list 1) 4)))))
  (is (= true (contains? [0 2 5] 2)))
  (is (= false (contains? [0 2 5] 3)))
  (is (= (list 0 1 2) (range 3)))
  (is (= (list -2 -1 0) (range -2 1))))

(ns vector-invoke-test
  "A vector invoked as a function is `nth` (register #35).

   Contract (Clojure): ([10 20 30] 1) is 20; an out-of-range index
   throws IndexOutOfBoundsException — a vector's one-argument invoke
   has NO not-found default. The two-argument invoke is the lookup:
   ([10 20 30] 9 :nf) is :nf. Maps and sets invoked on a key are
   lookups too: a miss answers nil (one-arg) or the not-found (two-arg).

   The defect: the runtime's apply-value-1 leg routed every collection
   callee through the get-with-not-found path (not-found = nil), so an
   out-of-range vector invoke silently answered nil. The fix routes a
   vector callee through the bounds-checked nth leg ($k7nthv) that
   `nth` itself uses. On a builder cut before the fix the two throwing
   cases FAIL (they answer nil); the controls pass on both."
  (:require [clojure.test :refer [deftest testing is]]))

(deftest vector-invoke-is-nth
  (testing "in range"
    (is (= 20 ([10 20 30] 1)))
    (is (= 10 ([10 20 30] 0))))
  (testing "out of range throws IndexOutOfBoundsException"
    (is (thrown? Exception ([10 20 30] 9)))
    (is (= "nth: index out of bounds: 9"
           (try ([10 20 30] 9)
                (catch Exception e (ex-message e)))))
    (is (= "nth: index out of bounds: -1"
           (try ([10 20 30] -1)
                (catch Exception e (ex-message e))))))
  (testing "the two-argument invoke is the not-found lookup"
    (is (= :nf ([10 20 30] 9 :nf)))
    (is (= 20 ([10 20 30] 1 :nf)))))

(deftest map-and-set-invoke-stay-lookups
  (is (nil? ({:a 1} :b)))
  (is (= :nf ({:a 1} :b :nf)))
  (is (nil? (#{1 2} 9)))
  (is (= 2 (#{1 2} 2))))

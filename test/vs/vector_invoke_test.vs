(ns vector-invoke-test
  "A vector invoked as a function is `nth` (register #35).

   Contract (Clojure): ([10 20 30] 1) is 20; an out-of-range index
   throws IndexOutOfBoundsException — a vector's one-argument invoke
   has NO not-found default. Maps invoked on a key are lookups: a miss
   answers nil (one-arg) or the not-found (two-arg); a set takes one.

   The two-argument invoke of a vector, ([10 20 30] 9 :nf) is :nf, is
   NOT Clojure's, which throws ArityException (run on 1.12.0). It is
   the form ClojureScript's vectors had up to 1.10.879 and dropped by
   1.11.4 (its Subvec and MapEntry keep it); ValueScript keeps it
   (docs/semantics.md, Calling a vector).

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
  (testing "the two-argument invoke is the not-found lookup (ValueScript's, not Clojure's)"
    (is (= :nf ([10 20 30] 9 :nf)))
    (is (= 20 ([10 20 30] 1 :nf)))))

;; THE KEY IS A WHOLE NUMBER (Clojure's APersistentVector.invoke: Util.isInteger, else IllegalArgumentException "Key must be
;; integer"; every expected value here is Clojure 1.12.0's but the integral double's). MEASURED before (2026-12-25, pair
;; 7e9b17a4afec7c58): ([10 20 30] 1.5) answered 20
(defn refusal [f k] (try (f k) (catch IllegalArgumentException e (ex-message e))))

(deftest the-key-of-a-vector-is-a-whole-number
  (let [v [10 20 30] sub (subvec [9 10 20 30] 1) e (first {:a 1})]
    (testing "any other key is refused"
      (doseq [k [1.5 -0.5 ##NaN ##Inf 1/2 1.5M nil :a "1" [1]]]
        (is (= "Key must be integer" (refusal v k)))
        (is (= "Key must be integer" (refusal sub k)))
        (is (= "Key must be integer" (refusal e k)))))
    (testing "called by another function"
      (is (= "Key must be integer" (refusal (fn [k] (apply v [k])) 1.5)))
      (is (= "Key must be integer" (refusal (fn [k] (mapv v [0 k])) 1.5)))
      (is (= "Key must be integer" (refusal (comp v identity) :a))))
    (testing "a BigInt is a whole number"
      (is (= [20 10 1] [(v 1N) (sub 0N) (e 1N)])))
    (testing "an integral double reads its element (ClojureScript's answer; Clojure refuses it: docs/semantics.md)"
      (is (= 20 (v 1.0))))
    (testing "a whole number past the end stays IndexOutOfBounds"
      (is (thrown? IndexOutOfBoundsException (v 3N)))
      (is (thrown? IndexOutOfBoundsException (v 3000000000)))
      (is (thrown? IndexOutOfBoundsException (e 2))))))

(deftest map-and-set-invoke-stay-lookups
  (is (nil? ({:a 1} :b)))
  (is (= :nf ({:a 1} :b :nf)))
  (is (nil? (#{1 2} 9)))
  (is (= 2 (#{1 2} 2))))

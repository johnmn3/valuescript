;; sra_tuple_test.vs — U2.2 L-PORTPASS, F2: scalar replacement of vector-literal bindings (sr_root in
;; vs/src/vs/kernel/wasm/program_runtime.vs, PLAN §L-PORTPASS done-when).
;; A let binding whose init is a vector literal of at most 8 items — or an IRDo whose last form is one, its
;; earlier statements hoisted in their original position — and whose every use in scope is an extractor
;; (nth / get with a constant index, count, first, second) is replaced by one fresh local per item:
;; extractor uses read the element local, count becomes the literal, drops are deleted with the vector,
;; and an out-of-range constant index keeps the original call (its arg rebuilt as a vector of the element
;; locals) so IndexOutOfBoundsException is preserved. Any other use — a bare value, a set!, a capture, a
;; dynamic index — leaves the binding untouched.
;; THE SITES SIT IN TOP-LEVEL DEFNS, not inside `is`: the passes walk compiled defns, so a site written in
;; an assertion would be left as written and test nothing.
;; PAIR-AGNOSTIC: sr_root has no env gate, so "identical on/off" is an A/B across pairs — every assertion
;; in this file must pass on a pair WITHOUT the passes (the pre-edit pair) and on the probe pair WITH them.
;; A value that differs, or an exception class that changes, is the pass mis-firing.
(ns sra-tuple-test
  (:require [clojure.test :refer [deftest is testing]]))

;; ── the extractor surface over one candidate binding ────────────────────────────────────────────────────
(defn t-nth [a b c] (let [v [a b c]] (nth v 1)))
(defn t-nth-ends [a b c] (let [v [a b c]] (+ (nth v 0) (nth v 2))))
(defn t-get [a b] (let [v [a b]] (get v 0)))
(defn t-count [a b c d] (let [v [a b c d]] (count v)))
(defn t-count-plus [a b] (let [v [a b]] (+ (count v) (nth v 1))))
(defn t-first [a b c] (let [v [a b c]] (first v)))
(defn t-second [a b c] (let [v [a b c]] (second v)))
(defn t-first-second [a b c] (let [v [a b c]] [(first v) (second v)]))
(defn t-all [a b c] (let [v [a b c]] (+ (nth v 0) (nth v 1) (nth v 2) (count v))))
(defn t-empty [] (let [v []] (count v)))
(defn t-one [a] (let [v [a]] (nth v 0)))
(defn t-eight [a] (let [v [a a a a a a a a]] (+ (nth v 7) (count v))))   ;; 8 items: the candidate ceiling

(deftest extractor-values
  (is (= 20 (t-nth 10 20 30)))
  (is (= 40 (t-nth-ends 10 20 30)))
  (is (= 7 (t-get 7 8)))
  (is (= 4 (t-count 1 2 3 4)))
  (is (= 4 (t-count-plus 5 2)))
  (is (= 1 (t-first 1 2 3)))
  (is (= 2 (t-second 1 2 3)))
  (is (= [1 2] (t-first-second 1 2 3)))
  (is (= 9 (t-all 1 2 3)) "1+2+3+count 3")
  (is (= 0 (t-empty)))
  (is (= 42 (t-one 42)))
  (is (= 9 (t-eight 1)) "nth 7 = 1, count = 8"))

;; ── computed elements: each element local carries its own value, evaluated once, in order ───────────────
(def eval-log (atom []))
(defn mark [x] (swap! eval-log conj x) x)
(defn t-computed [] (let [v [(mark 1) (mark 2) (mark 3)]] (+ (nth v 2) (nth v 0))))

(deftest computed-elements
  (reset! eval-log [])
  (is (= 4 (t-computed)))
  (is (= [1 2 3] @eval-log) "the literal's elements evaluate once each, left to right, replaced or not"))

;; ── out-of-range constant index: the call is KEPT, nth's IndexOutOfBoundsException and get's nil identical ─
(defn t-oob [a b] (let [v [a b]] (nth v 5)))
(defn t-oob-get [a b] (let [v [a b]] (get v 9)))
(defn t-oob-neg [a b] (let [v [a b]] (nth v -1)))
(defn t-oob-first [] (let [v []] (first v)))

(deftest out-of-range-keeps-the-call
  (is (thrown? IndexOutOfBoundsException (t-oob 1 2)))
  ;; get is not nth: past the end it answers nil (Clojure's APersistentVector.valAt(key, notFound)), replaced or not
  (is (nil? (t-oob-get 1 2)))
  (is (thrown? IndexOutOfBoundsException (t-oob-neg 1 2)))
  (is (= nil (t-oob-first)) "first of the empty vector is nil, replaced or not"))

;; ── IRDo: statements before the literal keep their position and order ─────────────────────────────────
(defn t-do [a b]
  (let [v (do (mark 10) (mark 20) [a b])]
    (+ (nth v 0) (nth v 1) (count v))))

(deftest do-position-kept
  (reset! eval-log [])
  (is (= 5 (t-do 1 2)) "1+2+count 2")
  (is (= [10 20] @eval-log) "the do's earlier statements run first, in order, replaced or not"))

;; ── disqualifying uses: the binding must stay a vector (values identical either way) ──────────────────
(defn t-bare [a b] (let [v [a b]] v))                       ;; bare value use
(defn t-dynamic [a b i] (let [v [a b]] (nth v i)))          ;; dynamic index
(defn t-capture [a b] (let [v [a b]] ((fn [] (nth v 1)))))  ;; captured by a closure
(defn t-conj [a b] (let [v [a b]] (conj v 3)))              ;; a non-extractor call
(defn t-nine [a] (let [v [a a a a a a a a a]] (nth v 8)))   ;; 9 items: over the ceiling, not a candidate

(deftest disqualified-bindings-untouched
  (is (= [1 2] (t-bare 1 2)))
  (is (= 2 (t-dynamic 1 2 1)))
  (is (= 2 (t-capture 1 2)))
  (is (= [1 2 3] (t-conj 1 2)))
  (is (= 5 (t-nine 5))))

;; ── nested and shadowing candidates ────────────────────────────────────────────────────────────────────
(defn t-nested [a b c d]
  (let [v [a b]]
    (let [w [c d]]
      (+ (nth v 1) (nth w 0) (count v) (count w)))))
(defn t-shadow [a b]
  (let [v [a b]]
    (+ (nth v 0) (let [v [9 9]] (nth v 1)))))

(deftest nested-and-shadowed
  (is (= 9 (t-nested 1 2 3 4)) "2+3+2+2")
  (is (= 10 (t-shadow 1 2)) "outer nth 0 = 1, inner nth 1 = 9"))

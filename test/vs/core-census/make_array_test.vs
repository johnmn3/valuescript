;; gaps: CC-MISC-02 · constraints: C11 (constraint 1, the array API)
;;
;; make-array and the nested aget / aset, as VSv1 and Clojure answer them. L15 round 3's hand-off (work doc §6): the 1BRC
;; benches (vs/bench/1brc/solution.vs, solution_parallel.vs) build their records with VSv1's `(make-array 0 999999
;; -999999 0 0 nil)` and their outputs with `(make-array 0)` then `.push`.
;; VSv1 (1b37d45e:src/vs/runtime.js:5432-5437): `'make-array': (...args) => { if (args.length === 1 && typeof args[0]
;; === 'number') return new Array(args[0]).fill(null); return Array.from(args); }`; aget / aset walk nested indices
;; (:5407-5408). Clojure: (make-array type dim & more-dims), (aget array idx & idxs), (aset array idx & idxs+val).
;; The two make-array contracts are one by the first operand: Clojure's is a class, never a number.
;;
;; RED on the committed builder (chain10's) and on chain15's gen1: make-array has rows for one and two arguments only,
;; the second Clojure's (type n) whatever the first operand is, and aget / aset none past 2 / 3.
(ns make-array-test
  (:require [clojure.test :refer [deftest testing is]]))

(deftest make-array-vsv1-element-list
  (let [a (make-array 0 999999 -999999 0 0 nil)]
    (is (= 6 (alength a)))
    (is (= [0 999999 -999999 0 0 nil] (vec a)))
    (is (= -999999 (aget a 2))))
  (is (= [0 5] (vec (make-array 0 5))) "a number first is VSv1's element list")
  (is (= 4 (alength (make-array 4))))
  (is (= [nil nil] (vec (make-array 2))))
  (let [out (make-array 0)]
    (.push out 1)
    (.push out (make-array 7 8))
    (is (= 2 (alength out)))
    (is (= 8 (aget out 1 1)))))

(deftest make-array-clojure-dimensions
  (let [m (make-array Long/TYPE 2 3)]
    (is (= 2 (alength m)))
    (is (= 3 (alength (aget m 0))))
    (is (= 0 (aget m 1 2)))
    (is (= 7 (aset m 1 2 7)) "aset answers the value")
    (is (= 7 (aget m 1 2)))
    (is (= 0 (aget m 0 2)) "each row is its own array"))
  (let [o (make-array Object 2 2 2)]
    (is (= 2 (alength (aget o 1 1))))
    (is (nil? (aget o 1 1 1)))))

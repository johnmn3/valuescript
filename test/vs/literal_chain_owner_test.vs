(ns literal-chain-owner-test
  (:require [clojure.test :refer [deftest is testing]]))

;; model-migration D2-37 unit 1 (U4): the in-place vector builder writes only a root its own chain made. A kernel T_VEC
;; that is a VALUE — def'd, or inside a def'd map — handed to the accumulator push (program-runtime $accpush, the
;; reader-accum-push rows and the pair's k.vj) takes the persistent conj and is never written. MEASURED before (the
;; shipped pair 690665cd): `(def v [1 2 3]) (vs.reader/reader-accum-push v 4)` left v [1 2 3 4], the push's answer the
;; same root, and a vector inside a def'd map grew the same way. The literal chain itself (leg:k.vc then leg:k.vp, in
;; place) and the conj-slab loop (leg:k.vj, persistent) answer as before without the deleted slab-header cell 65520.

(def pv [1 2 3])
(def pm {:k [10 20]})

(deftest a-published-vector-is-never-written-by-the-accumulator-push
  (let [w (vs.reader/reader-accum-push pv 4)]
    (is (= [1 2 3] pv) "the def'd vector is unchanged")
    (is (= 3 (count pv)))
    (is (= [1 2 3 4] w) "the push answers the vector with the element")
    (is (not (identical? pv w)) "a new root, not the def'd one"))
  (let [w (vs.reader/reader-accum-push (get pm :k) 30)]
    (is (= 2 (count (get pm :k))) "a vector inside a def'd map is unchanged")
    (is (= [10 20] (get pm :k)))
    (is (= [10 20 30] w))))

(deftest the-literal-chain-and-the-conj-loop-answer-as-before
  (is (= [[1 2] [3 [4 5]] []] [[1 2] [3 [4 5]] []]) "nested vector literals")
  (is (= 40 (count (vec (range 40)))) "a literal past one 32-slot tail")
  (is (= {:a [1 2] :b #{3 4}} {:a [1 2] :b #{3 4}}) "map and set literals")
  (let [v [1 2] w (conj v 3 4 5)]
    (is (= [1 2] v) "variadic conj (the conj-slab loop) leaves its receiver")
    (is (= [1 2 3 4 5] w))))

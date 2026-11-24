;; small_vector_tuple_test.vs — THE SMALL VECTOR (C11, wave 3 lane A, 2026-11-23): vs.core/prog-h-tuple-lit<n> (the door
;; analyzer.vs tuple-lit? lowers a numeric vector literal to under VS_TUPLE=lit) builds ONE struct block, a
;; uniform tuple, when every element is a number of one class at run time — and it IS a vector to every reader: vector?,
;; =, hash, nth, get, invoke, count, seq, print, compare, conj / assoc / pop (promoted), map keys either way round.
;; Any other element — a Double, a BigInt, nil, a string — keeps `vector`'s vector. The fields read back as the Longs
;; stored: int32-range Longs, Longs past it.
(ns small-vector-tuple-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn mk4 [a b c d] (vs.core/prog-h-tuple-lit4 a b c d))   ;; the door analyzer.vs tuple-lit? lowers to (VS_TUPLE=lit)
(defn mk2 [a b] (vs.core/prog-h-tuple-lit2 a b))

(deftest the-literal-is-a-tuple
  (is (vs.core/rt-tuple? (mk4 -3 7 9 1)) "four int-range Longs: one block")
  (is (vs.core/rt-tuple? (mk4 -3 7 9 4294967296)) "a Long past the int range: a long tuple")
  (is (not (vs.core/rt-tuple? (mk4 1.5 2.5 3.0 -0.5))) "Doubles: the vector (a Double field read an integral value back as a Long)")
  (is (not (vs.core/rt-tuple? (mk4 1 2.5 3 4))) "a Long beside a Double: the vector")
  (is (not (vs.core/rt-tuple? (mk4 1 "a" 3 4))) "a string: the vector")
  (is (not (vs.core/rt-tuple? (mk4 1 nil 3 4))) "nil: the vector")
  (is (not (vs.core/rt-tuple? (mk4 1 2N 3 4))) "a BigInt keeps its class: the vector"))

(deftest a-tuple-is-a-vector
  (let [t (mk4 -3 7 9 1) v (vector -3 7 9 1)]
    (is (vector? t)) (is (sequential? t)) (is (coll? t)) (is (counted? t)) (is (associative? t))
    (is (= t v)) (is (= v t)) (is (= (hash t) (hash v)))
    (is (= clojure.lang.PersistentVector (type t)))
    (is (= -3 (nth t 0))) (is (= 1 (nth t 3))) (is (= :nf (nth t 9 :nf)))
    (is (= 7 (get t 1))) (is (= :nf (get t 9 :nf))) (is (= 9 (t 2)))
    (is (= 4 (count t))) (is (= '(-3 7 9 1) (seq t))) (is (= '(7 9 1) (rest t)))
    (is (= 1 (peek t))) (is (= [-3 7 9] (pop t))) (is (= [-3 7 9 1 5] (conj t 5))) (is (= [0 7 9 1] (assoc t 0 0)))
    (is (= [-3 7 9 2] (update t 3 inc)))
    (is (= "[-3 7 9 1]" (pr-str t))) (is (= "[-3 7 9 1]" (str t)))
    (is (= 14 (reduce + t))) (is (= 14 (apply + t))) (is (= [-2 8 10 2] (mapv inc t))) (is (= [-3 7 9 1] (into [] t)))
    (is (= 4 (let [[a b] t] (+ a b))))
    (is (= -1 (compare t [-3 7 9 2]))) (is (= 0 (compare t v)))
    (is (= [[-3 7 9 0] [-3 7 9 1]] (sort [t (mk4 -3 7 9 0)])))
    (is (= 1 (count (set [t v]))))
    (is (= [7 9] (subvec t 1 3)))
    (is (= '(1 9 7 -3) (rseq t))) (is (= 1 (last t)))
    (is (= [-3 7 9 1 5] (persistent! (conj! (transient t) 5))))
    (is (= {:m 1} (meta (with-meta t {:m 1}))))))

(deftest a-tuple-keys-a-map-as-its-vector
  (let [t (mk4 -3 7 9 1) m {(vector -3 7 9 1) :hit}]
    (is (= :hit (get m t)) "get: core's -c2-get3 reads a tuple key through rt-hm-get3")
    (is (= :hit (m t)))
    (is (contains? m t))
    (is (= :hit (get {t :hit} (vector -3 7 9 1))) "a vector finds the entry a tuple keyed")
    (is (= {(vector -3 7 9 1) 1} {t 1}))
    (is (= {1 2} (conj {} (mk2 1 2))) "a 2-tuple conj'd onto a map is an entry")
    (is (= 3 (get {[1 2] 3} (mk2 1 2))) "a vector key found by an equal tuple")
    (is (= :grid (get {(mk2 1 2) :grid} (mk2 1 2))))))

(deftest the-fields-are-the-numbers-stored
  (let [l (mk4 -2147483648 2147483647 4294967296 -9223372036854775808)
        d (mk4 1.5 2.0 1.0E300 2.5)]
    (is (= [-2147483648 2147483647 4294967296 -9223372036854775808] l))
    (is (= 4294967296 (nth l 2)))
    (is (= 1.5 (nth d 0))) (is (double? (nth d 1))) (is (= [1.5 2.0 1.0E300 2.5] d))
    (is (not= d [1.5 2 1.0E300 2.5]) "2.0 stays a Double")
    (is (integer? (nth (mk4 1 2 3 4) 0)))))

(deftest the-stats-shape
  (let [s (mk4 -3 7 9 1)
        f (fn [s t] (mk4 (min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))))
        r (reduce f s [5 -10 20])]
    (is (vs.core/rt-tuple? r))
    (is (= [-10 22 20 4] r))))

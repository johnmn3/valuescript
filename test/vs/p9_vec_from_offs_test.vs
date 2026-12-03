;; p9_vec_from_offs_test.vs — P9 vec-conj (2026-12-03): persistent! of a transient vector builds its vector in one kernel
;; call over the builder's value slots (program_runtime.vs accvec_run → vec.vs vec_from_offs). The vector must be the one
;; n conjs make: equal, the same hash, the same elements at every index, and usable by every later operation (conj, pop,
;; assoc, a transient again, a key in a map) at every trie depth — a tail alone, one leaf of trie, two levels, three.
(ns p9-vec-from-offs-test
  (:require [clojure.test :refer [deftest is]]))

(defn built [n] (persistent! (reduce conj! (transient []) (range n))))
(defn looped [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) v)))
(defn by-conj [n] (reduce conj [] (range n)))

(def sizes [0 1 2 31 32 33 63 64 65 1023 1024 1025 1056 1057 32800 32801 33000])

(deftest equal-to-conj-at-every-depth
  (doseq [n sizes]
    (let [a (built n) b (by-conj n) c (looped n)]
      (is (= n (count a)) (str "count " n))
      (is (= b a) (str "= " n))
      (is (= b c) (str "loop = " n))
      (is (= (hash b) (hash a)) (str "hash " n))
      (is (= (hash b) (hash c)) (str "loop hash " n))
      (is (= (seq b) (seq a)) (str "seq " n))
      (when (pos? n)
        (is (= 0 (nth a 0)) (str "first " n))
        (is (= (dec n) (nth a (dec n))) (str "last " n))
        (is (= (quot n 2) (nth a (quot n 2))) (str "mid " n))
        (is (= (dec n) (peek a)) (str "peek " n))))))

(deftest later-operations
  (doseq [n [1 32 33 1025 32801]]
    (let [a (built n)]
      (is (= (conj (by-conj n) :x) (conj a :x)) (str "conj " n))
      (is (= (pop (by-conj n)) (pop a)) (str "pop " n))
      (is (= :y (nth (assoc a 0 :y) 0)) (str "assoc " n))
      (is (= (range (+ n 3)) (seq (persistent! (conj! (conj! (conj! (transient a) n) (+ n 1)) (+ n 2))))) (str "again " n))
      (is (= :v (get {(by-conj n) :v} a)) (str "map key " n))
      (is (= (reduce + (range n)) (reduce + a)) (str "reduce " n)))))

(deftest elements-of-every-kind
  (let [xs [nil 1 -7 2.5 "s" :k \c [1 2] {:a 1} #{3} '(4) 5N 4294967301 true false]
        a (persistent! (reduce conj! (transient []) xs))]
    (is (= xs a))
    (is (= (hash xs) (hash a)))
    (is (= (count xs) (count a)))
    (is (nil? (nth a 0)))
    (is (= [1 2] (nth a 7)))))

(deftest transients-of-a-persistent-source
  (let [base (by-conj 40)
        a (persistent! (reduce conj! (transient base) (range 40 100)))]
    (is (= (by-conj 100) a))
    (is (= (by-conj 40) base))
    (is (= (hash (by-conj 100)) (hash a)))))

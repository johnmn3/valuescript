;; key_kind_test.vs: WHAT WAS PUT IN AS A MAP'S KEY COMES BACK OUT. Clojure keeps the key object: a list or a lazy sequence
;; used as a map key is still a sequence in `keys`, in the printed map and in `seq`.
;; Here a key that is a collection is stored by its content, a sequence's as the vector of its items, so that a list, a
;; lazy sequence and a vector that are `=` are one key (program_runtime.vs $kcanon, KE-2 §6.2); `keys` answers the block
;; of that content, and that is a vector. Equal, found, counted and hashed alike; its kind and its printing are not. (A set
;; keeps the member itself beside its key and gives it back as it was: test/vs/sequence_keys_test.vs.)
;; gaps: KEY-KIND-1
(ns key-kind-test
  (:require [clojure.test :refer [deftest is]]))

(deftest a-list-comes-back-a-list
  (let [m {(list 1 2) :a}]
    (is (= [[1 2]] (keys m)))
    (is (= "{(1 2) :a}" (pr-str m)))
    (is (list? (first (keys m))))
    (is (= [0 1 2] (conj (first (keys m)) 0)) "conj onto a list puts in front")))

(deftest a-lazy-sequence-comes-back-a-sequence
  (let [m (assoc {} (map inc [0 1]) :a (range 2) :b)]
    (is (= "((1 2) (0 1))" (pr-str (keys m))))
    (is (= "{(1 2) :a, (0 1) :b}" (pr-str m)))
    (is (every? seq? (keys m)))
    (is (= "{(1 2) 2, (2 1) 1}" (pr-str (frequencies (partition 2 1 [1 2 1 2])))))))

(deftest the-first-key-stays
  (is (vector? (key (first (assoc {[7 8] :a} (list 7 8) :b)))))
  (is (seq? (key (first (assoc {(list 5 6) :a} [5 6] :b))))))

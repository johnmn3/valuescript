(ns sorted-test
  (:require [clojure.test :refer [deftest is testing]]))

;; sorted-map / sorted-set and the comparator they order by: Clojure's compare, a total order within a type class (-1 / 0 / 1; strings and idents answer Java's
;; String.compareTo magnitude — the difference at the first differing char, else of the lengths); two classes
;; refuse. Regressions covered: `(sorted-map :b 2 :a 1)` once tripped `apply` and `(compare 2 1)` tripped `compare`.

(deftest compare-total-order
  (is (= -1 (compare 1 2)))
  (is (= 1 (compare 2 1)))
  (is (= 0 (compare 1 1)))
  (is (= 0 (compare 1 1.0)))
  (is (= -1 (compare 1.5 2)))
  (is (= -1 (compare -5 3)))
  (is (= -1 (compare 4294967295 4294967296)))
  (is (= -1 (compare "a" "b")))
  (is (= 1 (compare "ab" "a")))
  (is (= 0 (compare "é" "é")))
  (is (= -111 (compare "z" "é")))
  (is (= 1 (compare "aé" "a")))
  (is (= -1 (compare :a :b)))
  (is (= -1 (compare :b :a/a)))
  (is (= -1 (compare :a/b :b/a)))
  (is (= -1 (compare 'a 'b)))
  (is (= -1 (compare 'z 'a/a)))
  (is (= -1 (compare nil 1)))
  (is (= 1 (compare 1 nil)))
  (is (= 0 (compare nil nil)))
  (is (= -1 (compare false true)))
  (is (= -1 (compare [1 2] [1 3])))
  (is (= -1 (compare [9] [0 0])))
  (is (= 0 (compare [1 "a"] [1 "a"])))
  (is (thrown? Exception (compare 1 :a)))
  (is (thrown? Exception (compare "a" 1)))
  (is (thrown? Exception (compare {:a 1} {:a 2}))))

(deftest sorted-map-order
  (let [m (sorted-map :b 2 :a 1 :c 3)]
    (is (= [:a :b :c] (vec (keys m))))
    (is (= [1 2 3] (vec (vals m))))
    (is (= [[:a 1] [:b 2] [:c 3]] (vec (seq m))))
    (is (= [:a 1] (first m)))
    (is (= [[:b 2] [:c 3]] (vec (rest m))))
    (is (= "{:a 1, :b 2, :c 3}" (str m)))
    (is (= {:a 1 :b 2 :c 3} m))
    (is (= 2 (get m :b)))
    (is (= 2 (m :b)))
    (is (true? (contains? m :c)))
    (is (= 3 (count m)))
    (is (= [:a 1] (find m :a))))
  (is (= [1 2 3] (vec (keys (sorted-map 3 :c 1 :a 2 :b)))))
  (is (= ["a" "b" "c"] (vec (keys (sorted-map "c" 3 "a" 1 "b" 2)))))
  (is (= [:a :a/z :b/a] (vec (keys (sorted-map :b/a 1 :a 2 :a/z 3)))))
  (is (= [[1] [0 5] [1 2]] (vec (keys (sorted-map [1 2] :x [1] :y [0 5] :z)))))
  (is (= [nil :a] (vec (keys (sorted-map :a 1 nil 0)))))
  (is (= {} (sorted-map)))
  (is (= "{}" (str (sorted-map))))
  (is (= "{:m {:a 2, :b 1}}" (str {:m (sorted-map :b 1 :a 2)}))))

(deftest sorted-map-writes-keep-the-order
  (is (= [:a :b] (vec (keys (assoc (sorted-map :b 2) :a 1)))))
  (is (= [:a :c] (vec (keys (dissoc (sorted-map :b 2 :a 1 :c 3) :b)))))
  (is (= [:a :b] (vec (keys (conj (sorted-map :b 2) [:a 1])))))
  (is (= [:a :b :c] (vec (keys (into (sorted-map) {:c 3 :a 1 :b 2})))))
  (is (= [:a :c] (vec (keys (merge (sorted-map :c 3) {:a 1})))))
  (is (= [[:a 2] [:b 2]] (vec (seq (update (sorted-map :b 2 :a 1) :a inc)))))
  (is (true? (sorted? (sorted-map))))
  (is (true? (sorted? (assoc (sorted-map :a 1) :b 2))))
  (is (true? (sorted? (dissoc (sorted-map :a 1) :a))))
  (is (false? (sorted? {})))
  (is (false? (sorted? (hash-map :a 1)))))

(deftest sorted-set-order
  (is (= [1 2 3] (vec (sorted-set 3 1 2))))
  (is (= [1 2 3] (vec (seq (sorted-set 2 3 1 2)))))
  (is (= "#{1 2 3}" (str (sorted-set 3 2 1))))
  (is (= [false true] (vec (sorted-set true false))))
  (is (= [1 2 3] (vec (conj (sorted-set 3 1) 2))))
  (is (= [1 3] (vec (disj (sorted-set 1 2 3) 2))))
  (is (= [1 2 3 4] (vec (into (sorted-set) [4 2 3 1]))))
  (is (true? (contains? (sorted-set 1 2) 2)))
  (is (= 1 (first (sorted-set 3 1 2))))
  (is (true? (sorted? (sorted-set))))
  (is (= #{1 2} (sorted-set 2 1))))

(deftest apply-sorted-constructors
  (is (= [1 2 3] (vec (apply sorted-set [3 1 2]))))
  (is (= [1 2 3 4 5] (vec (apply sorted-set [5 4 3 2 1]))))
  (is (= [] (vec (apply sorted-set []))))
  (is (= [:a :b] (vec (keys (apply sorted-map [:b 2 :a 1])))))
  (is (= [:a :b :c] (vec (keys (apply sorted-map [:c 3 :b 2 :a 1]))))))

(deftest rseq-of-sorted
  (is (= [[:b 2] [:a 1]] (vec (rseq (sorted-map :a 1 :b 2)))))
  (is (= [3 2 1] (vec (rseq (sorted-set 2 1 3)))))
  (is (nil? (rseq (sorted-map)))))

(deftest mixed-key-classes-refuse
  (is (thrown? Exception (sorted-map :a 1 1 2)))
  (is (thrown? Exception (assoc (sorted-map :a 1) 1 2)))
  (is (thrown? Exception (sorted-set 1 "a")))
  (is (thrown? Exception (conj (sorted-set 1) :a)))
  (is (thrown? Exception (sorted-map :a)))
  (is (= [nil 1] (vec (sorted-set 1 nil)))))

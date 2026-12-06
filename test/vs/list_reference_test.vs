;; vs-test-timeout: 300
(ns vs.list-reference-test
  "A kernel list holds a value with an identity of its own BY REFERENCE (list.vs list_conj_ref: a node whose value
   region is an ExtCID naming the block), so cons / conj of a collection onto a list are O(1) and read back the value
   itself. Builder ed732af7, where the node could only copy and program_runtime.vs $lconj refused such a value, rebuilt
   the whole list around it at every step: `(loop [i 0 o ()] (if (< i 1000) (recur (inc i) (cons [i i] o)) o))` ran
   out of memory building a vector, and `(conj lst [i i])` was O(n) a step."
  {:vs/lang true}
  (:require [clojure.test :refer [deftest is testing]]))

(defn- cons-loop [n] (loop [i 0 o ()] (if (< i n) (recur (inc i) (cons [i i] o)) o)))
(defn- conj-loop [n] (loop [i 0 o ()] (if (< i n) (recur (inc i) (conj o [i i])) o)))

(deftest cons-of-a-vector-onto-a-list-at-100k
  (let [r (cons-loop 100000)]
    (is (= 100000 (count r)))
    (is (= [99999 99999] (first r)))
    (is (= [0 0] (nth r 99999)))))

(deftest conj-of-a-vector-onto-a-list-at-100k
  (let [l (conj-loop 100000)]
    (is (= 100000 (count l)))
    (is (list? l))
    (is (= [99999 99999] (first l)))
    (is (= [0 0] (nth l 99999)))))

(deftest a-consed-list-reads-as-clojure
  (let [r (cons-loop 3)]
    (is (seq? r))
    (is (not (list? r)))   ;; (cons x ()) is a Cons
    (is (= 3 (count r)))
    (is (= '([2 2] [1 1] [0 0]) r))
    (is (= [[2 2] [1 1] [0 0]] r))
    (is (= "([2 2] [1 1] [0 0])" (pr-str r)))
    (is (= [2 2] (first r)))
    (is (= '([1 1] [0 0]) (rest r)))
    (is (= [1 1] (nth r 1)))
    (is (= '(2 1 0) (map first r)))))

(deftest a-conjed-list-reads-as-clojure
  (let [l (conj-loop 3)]
    (is (seq? l))
    (is (list? l))
    (is (= 3 (count l)))
    (is (= '([2 2] [1 1] [0 0]) l))
    (is (= "([2 2] [1 1] [0 0])" (pr-str l)))
    (is (= [2 2] (first l)))
    (is (= '([1 1] [0 0]) (rest l)))
    (is (list? (rest l)))
    (is (= [0 0] (nth l 2)))
    (is (list? (conj (list 1 2) {:a 1})))
    (is (= '({:a 1} 1 2) (conj (list 1 2) {:a 1})))))

(deftest a-list-holds-the-value-itself
  (let [v [1 2] m {:k v} a (atom 0)]
    (is (identical? v (first (list v))))
    (is (identical? m (first (conj () m))))
    (is (identical? v (second (cons 0 (list v)))))
    (swap! (first (list a)) inc)
    (doseq [x (list a)] (swap! x inc))
    (is (= 2 @a))))

(deftest equal-lists-of-equal-collections-hash-and-key-alike
  (is (= (list [1 2]) (list [1 2])))
  (is (= (hash (list [1 2] {:a 1})) (hash (list [1 2] {:a 1}))))
  (is (= :found (get {(list [1 2]) :found} (list [1 2]))))
  (is (contains? #{(list [1 2])} (list [1 2]))))

(deftest strings-past-a-node-and-at-the-reference-length
  (let [big (apply str (repeat 9000 "a")) s232 (apply str (repeat 232 "x"))]
    (is (list? (conj (list 1) big)))
    (is (= 9000 (count (first (conj (list 1) big)))))
    (is (= s232 (first (list s232))))
    (is (= s232 (first (conj (list 1) s232))))
    (is (= (list s232 s232) (conj (list s232) s232)))))

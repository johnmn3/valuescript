(ns get-site-door-test
  "THE GET DOOR AT THE CALL (analyzer.vs gd-*): a program's (get c k), (get c k d), (:k c), (:k c d) and (nth v i) are
   written at the site as one kernel row (rt-get-door / rt-nth-door) and, where it answers the collection itself, core's
   long path (prog-h-get-miss2 / -miss3, prog--nth--2). These rows pin what the rewrite itself could break: every
   operand is evaluated once and in order, a local of any name keeps its meaning, a miss reaches the same answer as the
   call, and nth's doors and errors are the call's. Every expected value is Clojure's. The doors' own edges are
   get_door_test.vs, nth's errors nth_errors_test.vs."
  (:require [clojure.test :refer [deftest testing is]]))

(defrecord P [a b])

(defn- trail [] (atom []))
(defn- note [t x v] (swap! t conj x) v)

(deftest operands-once-and-in-order
  (testing "get of two and of three"
    (let [t (trail)]
      (is (= 7 (get (note t :c {:k 7}) (note t :k :k))))
      (is (= [:c :k] @t)))
    (let [t (trail)]
      (is (= 9 (get (note t :c {:k 7}) (note t :k :z) (note t :d 9))))
      (is (= [:c :k :d] @t)))
    (let [t (trail)]
      (is (= 7 (get (note t :c {:k 7}) :k (note t :d 9))) "a default is evaluated though the key is present")
      (is (= [:c :d] @t))))
  (testing "a keyword head"
    (let [t (trail)]
      (is (= 2 (:b (note t :c {:b 2}))))
      (is (= [:c] @t)))
    (let [t (trail)]
      (is (= 5 (:z (note t :c {:b 2}) (note t :d 5))))
      (is (= [:c :d] @t))))
  (testing "nth"
    (let [t (trail)]
      (is (= 20 (nth (note t :v [10 20 30]) (note t :i 1))))
      (is (= [:v :i] @t)))
    (let [t (trail)]
      (is (= \b (nth (note t :v "abc") (note t :i 1))) "a miss evaluates nothing twice")
      (is (= [:v :i] @t)))))

(deftest locals-of-any-name
  (let [r__gd {:a 1} c__gd [:x] k__gd :a v__gd [5 6] i__gd 1]
    (is (= 1 (get r__gd k__gd)))
    (is (= 1 (:a r__gd)))
    (is (= :x (nth c__gd 0)))
    (is (= 6 (nth v__gd i__gd)))
    (is (= 6 (get v__gd i__gd)))))

(deftest nested-sites
  (let [m {:a {:b [1 {:c 3}]}}]
    (is (= 3 (:c (nth (:b (get m :a)) 1))))
    (is (= 3 (get (nth (get (get m :a) :b) 1) :c)))
    (is (= :nf (get (get m :q) :b :nf)))
    (is (= [1 {:c 3}] (get-in m [:a :b])))))

(deftest a-miss-answers-as-the-call
  (is (= \b (get "abc" 1)))
  (is (nil? (get "abc" 7)))
  (is (= :nf (get "abc" 7 :nf)))
  (is (nil? (:b "abc")))
  (is (= 1 (get (sorted-map :a 1) :a)))
  (is (= :s (get #{:s} :s)))
  (is (= 20 (get [10 20] 1)))
  (is (nil? (get nil :a)))
  (is (= :nf (get nil :a :nf)))
  (is (= :one (get {1 :one} 1)))
  (is (= :none (get {1 :one} 2 :none)))
  (is (nil? (get {:a nil} :a 4)) "a key holding nil is present")
  (is (false? (get {:a false} :a)))
  (let [p (->P 3 4)]
    (is (= 3 (:a p)))
    (is (= 4 (get p :b)))
    (is (= 8 (get p :c 8)))))

(deftest nth-doors-and-errors
  (let [v [10 20 30]]
    (is (= 10 (nth v 0)))
    (is (= 30 (nth v 2)))
    (is (= 20 (nth v 1.5)) "a FLOAT64 index is truncated")
    (is (thrown? IndexOutOfBoundsException (nth v 3)))
    (is (thrown? IndexOutOfBoundsException (nth v -1)))
    (is (thrown? Exception (nth v nil)))
    (is (thrown? Exception (nth v :a))))
  (is (= 6 (nth (list 5 6) 1)))
  (is (= \c (nth "abc" 2)))
  (is (= 2 (nth (vec (range 100)) 2)))
  (is (= 99 (nth (vec (range 100)) 99)))
  (is (= 7 (nth (subvec [5 6 7 8] 1 3) 1)))
  (is (= :b (nth [:a :b] (long 1))))
  (is (= :b (nth (map identity [:a :b]) 1))))

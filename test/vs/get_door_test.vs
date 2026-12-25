(ns get-door-test
  "THE GET DOOR, ONE CROSSING (core.vs prog--get--2 / prog--get--3 over the kernel row rt-get-door, program_runtime.vs
   $pm_get_door): get's three doors — a keyword over a plain map or a record, a record struct's field, an integer over a
   map that is no set — are one kernel row that answers the first open door's answer, else the collection itself (\"no
   door\": the long path). Every expected value is Clojure's. The rows here are the doors' edges: a value the door
   answers, a not-found it answers, a not-found that IS the collection, and every collection no door admits (a set, a
   sorted map, a vector, a string, nil, a number, NaN). A deftype's own valAt is p1_generic_paths_interop_test.vs."
  (:require [clojure.test :refer [deftest testing is]]))

(defrecord R [a b])
(defrecord Q [x])

(deftest a-keyword-over-a-plain-map
  (let [m (zipmap [:a :b :c] [1 2 nil])]
    (is (= 1 (get m :a)))
    (is (= 2 (:b m)))
    (is (nil? (get m :c)))
    (is (nil? (get m :c :nf)) "a key holding nil is present")
    (is (nil? (get m :z)))
    (is (= :nf (get m :z :nf)))
    (is (= :nf (:z m :nf)))
    (is (= 1 (m :a)))
    (is (= :nf (m :z :nf)))))

(deftest a-not-found-that-is-the-collection
  (let [m (zipmap [:a] [1])
        v [1 2 3]
        s (set [1 2])]
    (is (identical? m (get m :z m)))
    (is (identical? m (get m 7 m)))
    (is (= 1 (get m :a m)))
    (is (identical? v (get v 9 v)))
    (is (identical? s (get s 9 s)))
    (is (identical? m (:z m m)))))

(deftest a-qualified-keyword
  (let [m (zipmap [:n/a :a] [1 2])]
    (is (= 1 (get m :n/a)))
    (is (= 2 (get m :a)))
    (is (nil? (get m :n/b)))))

(deftest a-record
  (let [r (R. 1 nil)]
    (is (= 1 (:a r)))
    (is (= 1 (get r :a)))
    (is (nil? (:b r)))
    (is (nil? (get r :b :nf)) "a field holding nil is present")
    (is (nil? (:z r)))
    (is (= :nf (get r :z :nf)))
    (is (= :nf (:z r :nf)))
    (is (nil? (get r :n/a)) "a qualified keyword names no field")
    (is (nil? (get r 0)))
    (is (= :nf (get r 0 :nf)))
    (is (nil? (get r "a")))))

(deftest a-record-with-an-added-key
  (let [r (assoc (R. 1 2) :c 3)]
    (is (= 1 (:a r)))
    (is (= 3 (:c r)))
    (is (= 3 (get r :c :nf)))
    (is (= :nf (get r :d :nf)))))

(deftest a-record-in-a-record
  (let [r (R. (Q. 5) 2)]
    (is (= 5 (:x (:a r))))
    (is (= 5 (get (get r :a) :x)))
    (is (nil? (:x r)))))

(deftest an-integer-over-a-map
  (let [m (zipmap [0 1 -1 70000] [:zero :one :neg :far])]
    (is (= :zero (get m 0)))
    (is (= :one (get m 1)))
    (is (= :neg (get m -1)))
    (is (= :far (get m 70000)))
    (is (nil? (get m 2)))
    (is (= :nf (get m 2 :nf)))
    (is (= :one (m 1)))))

(deftest keys-no-door-admits
  (let [m (zipmap ["a" 1.5 [1 2] nil true \c] [:str :dbl :vec :nil :bool :chr])]
    (is (= :str (get m "a")))
    (is (= :dbl (get m 1.5)))
    (is (= :vec (get m [1 2])))
    (is (= :nil (get m nil)))
    (is (= :bool (get m true)))
    (is (= :chr (get m \c)))
    (is (nil? (get m "z")))
    (is (= :nf (get m [9] :nf)))))

(deftest a-set
  (let [s (set [1 2 :a])]
    (is (= 1 (get s 1)))
    (is (= :a (get s :a)))
    (is (nil? (get s 3)))
    (is (= :nf (get s 3 :nf)))
    (is (= :nf (get s :z :nf)))
    (is (= 2 (s 2)))))

(deftest sorted-collections
  (let [m (sorted-map 1 :one 2 :two)
        k (sorted-map :a 1 :b 2)
        s (sorted-set 3 1 2)]
    (is (= :one (get m 1)))
    (is (nil? (get m 3)))
    (is (= :nf (get m 3 :nf)))
    (is (= 2 (get k :b)))
    (is (= 2 (:b k)))
    (is (nil? (:z k)))
    (is (= 3 (get s 3)))
    (is (nil? (get s 9)))))

(deftest a-vector-and-a-string
  (let [v [:x :y :z]]
    (is (= :x (get v 0)))
    (is (= :z (get v 2)))
    (is (nil? (get v 3)))
    (is (= :nf (get v -1 :nf)))
    (is (nil? (get v :a)))
    (is (= \b (get "abc" 1)))
    (is (nil? (get "abc" 3)))
    (is (= :nf (get "abc" 9 :nf)))
    (is (nil? (get "abc" :a)))))

(deftest values-that-are-no-collection
  (is (nil? (get nil :a)))
  (is (= :nf (get nil :a :nf)))
  (is (nil? (get nil 0)))
  (is (nil? (get 5 :a)))
  (is (= :nf (get 5 0 :nf)))
  (is (nil? (get :k :a)))
  (is (nil? (get true :a)))
  (is (nil? (get ##NaN :a)))
  (is (= :nf (get ##NaN 0 :nf)))
  (is (nil? (get (fn [x] x) :a)))
  (is (nil? (get (atom (zipmap [:a] [1])) :a))))

;; A NUMBER HAS NOTHING TO LOOK UP, held boxed or not: a site that keeps a number unboxed (a literal, a sum, a ^double or
;; ^long parameter, a loop's local) boxes it anew for each call, and the door's answer was compared with another box of it.
;; MEASURED before (2026-12-25, pair 7e9b17a4afec7c58): (get 1.5 0 :nf) answered 1.5. Expected values: Clojure 1.12.0's
(defn kw-of-sum [n] (let [m (+ n 1)] (:a m :nf)))
(defn get-of-double [^double n] (get n 0 :nf))
(defn get-of-long [^long n] (get n 0 :nf))
(defn get-of-loop [n] (loop [i n k 0] (if (< k 2) (recur (* i 2) (inc k)) (get i :a :nf))))
(defn keys-of [n] (let [m (* n 2) {:keys [a] :or {a :d}} m] a))

(deftest a-number-has-nothing-to-look-up
  (testing "a literal: doubles, integers past the raw scalars, negative ones, longs past 2^31 and 2^53"
    (is (= [:nf :nf :nf] [(get 1.5 0 :nf) (get 1.5 :a :nf) (:a 1.5 :nf)]))
    (is (= [:nf :nf :nf] [(get -1.5 0 :nf) (get ##Inf 0 :nf) (get ##NaN :a :nf)]))
    (is (= [:nf :nf :nf] [(get 100000 0 :nf) (get 100000 :a :nf) (:a 100000 :nf)]))
    (is (= [:nf :nf :nf] [(get -7 0 :nf) (:a 3000000000 :nf) (:a 9223372036854775807 :nf)]))
    (is (= [nil nil nil nil] [(:a 1.5) (:a 100000) (get -1.5 0) (get 3000000000 :a)])))
  (testing "a BigInt"
    (is (= :nf (:a 10N :nf))))
  (testing "a number a local holds unboxed"
    (is (= [:nf :nf :nf] [(kw-of-sum 100000) (kw-of-sum 1.5) (kw-of-sum 3000000000)]))
    (is (= [:nf :nf :nf] [(get-of-double 1.5) (get-of-long 100000) (get-of-long -5)]))
    (is (= [:nf :nf :nf] [(get-of-loop 100000) (get-of-loop 1.5) (get-of-loop -3)])))
  (testing "a path and a destructuring that end in a number"
    (is (= [:nf :nf nil] [(get-in {:a 1.5} [:a :b] :nf) (get-in {:a 100000} [:a :b] :nf) (get-in 1.5 [:a])]))
    (is (= [:d :d] [(keys-of 100000) (keys-of 1.5)]))))

;; str's and nth's doors ask the same row of the same word (rt-str2-door, rt-nth-door: core.vs prog--str--2, prog--nth--2
;; take what they do not serve). MEASURED before, the same pair: (str 100000 " rows") answered the number 100000
(defn rows-of [n] (let [m (* n 1000)] (str m " rows")))
(defn percent-of [^double d] (str (* d 0.5) "%"))

(deftest a-number-first-in-str-and-nth
  (is (= ["100000 rows" "1.5x" "70000:a" "70000" "1000001"] [(str 100000 " rows") (str 1.5 "x") (str 70000 :a) (str 70000 nil) (str 100000 1)]))
  (is (= ["3000000000s" "-5s" "NaN1" "100001th"] [(str 3000000000 "s") (str -5 "s") (str ##NaN 1) (str (inc 100000) "th")]))
  (is (= ["100000 rows" "10000 rows" "1.5%"] [(rows-of 100) (rows-of 10) (percent-of 3.0)]))
  (is (= [true true] [(string? (rows-of 100)) (string? (percent-of 3.0))]))
  (is (= [:refused :refused] (mapv (fn [f] (try (f) (catch Exception e :refused))) [(fn [] (nth 100000 0)) (fn [] (nth 1.5 0))]))))

(deftest a-map-in-an-atom-and-a-nested-get
  (let [a (atom (zipmap [:m] [(zipmap [:k 7] [1 2])]))]
    (is (= 1 (:k (:m @a))))
    (is (= 2 (get (get @a :m) 7)))
    (is (= 1 (get-in @a [:m :k])))
    (is (= :nf (get-in @a [:m :z] :nf)))
    (swap! a assoc-in [:m :k] 9)
    (is (= 9 (:k (:m @a))))))

(defn sum-kw [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:b m))) acc)))
(defn sum-int [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (get m (rem i 100)))) acc)))
(defn sum-rec [n r] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:a r))) acc)))

(deftest a-thousand-gets-of-each-door
  (is (= 2000 (sum-kw 1000 (zipmap [:a :b :c] [1 2 3]))))
  (is (= 49500 (sum-int 1000 (zipmap (range 100) (range 100)))))
  (is (= 7000 (sum-rec 1000 (R. 7 2)))))

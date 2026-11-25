;; linear_accumulator_test.vs — THE LINEAR ACCUMULATOR (analyzer.vs F6 LIN; core.vs prog-h-lin-*; 2026-11-24): a reduce /
;; reduce-kv whose fn literal threads its accumulator linearly — read only through (get ACC …), each tail ACC or
;; (assoc ACC K V) — writes a plain map in place (a transient taken at the first write, sealed at the end), and core's
;; merge-with writes its result map the same way. Nothing a program can observe changes: every row below is the
;; answer of the form as written, and every expected value is JVM Clojure 1.12.0's (run there first:
;; clojure.main -e "(load-file \"test/vs/linear_accumulator_test.vs\") (clojure.test/run-tests 'linear-accumulator-test)").
;; The rows that matter most are the ones the arm must REFUSE (the accumulator named under a fn, held by a lazy seq,
;; passed to another fn): written in place they would answer differently.
(ns linear-accumulator-test
  (:require [clojure.test :refer [deftest is testing]]))

(defrecord Box [a b])

(defn merge-stats [m1 m2]
  (reduce-kv (fn [m name s2]
               (if-let [s1 (get m name)]
                 (assoc m name [(min (nth s1 0) (nth s2 0)) (+ (nth s1 1) (nth s2 1)) (max (nth s1 2) (nth s2 2)) (+ (nth s1 3) (nth s2 3))])
                 (assoc m name s2)))
             m1 m2))

(defn combine [m1 m2]
  (reduce-kv (fn [m station [lo2 sum2 hi2 n2]]
               (let [s1 (get m station)]
                 (if s1
                   (let [[lo1 sum1 hi1 n1] s1]
                     (assoc m station [(min lo1 lo2) (+ sum1 sum2) (max hi1 hi2) (+ n1 n2)]))
                   (assoc m station [lo2 sum2 hi2 n2]))))
             m1 m2))

(deftest the-merge-of-two-stat-maps
  (let [a {"x" [1 5 9 2] "y" [0 0 0 1]}
        b {"x" [-3 4 7 1] "z" [2 2 2 1]}
        want {"x" [-3 9 9 3] "y" [0 0 0 1] "z" [2 2 2 1]}]
    (testing "if-let + nth"
      (is (= want (merge-stats a b)))
      (is (= a (merge-stats a {})))
      (is (= b (merge-stats {} b))))
    (testing "let + if + destructuring"
      (is (= want (combine a b))))
    (testing "the operands are not changed"
      (is (= {"x" [1 5 9 2] "y" [0 0 0 1]} a))
      (is (= {"x" [-3 4 7 1] "z" [2 2 2 1]} b)))
    (testing "folded over many maps"
      (is (= {"x" [1 50 9 20] "y" [0 0 0 10]}
             (reduce merge-stats {} (repeat 10 a)))))))

(deftest counting-and-grouping-reduces
  (is (= {:a 3 :b 2 :c 1}
         (reduce (fn [m x] (assoc m x (inc (get m x 0)))) {} [:a :b :a :c :b :a])))
  (is (= {0 [0 3 6 9] 1 [1 4 7] 2 [2 5 8]}
         (reduce (fn [m x] (assoc m (mod x 3) (conj (get m (mod x 3) []) x))) {} (range 10))))
  (is (= {:n 5 :sum 10}
         (reduce (fn [m x] (let [m2n (inc (get m :n 0))] (if (odd? x) (assoc m :n m2n) (assoc m :n m2n))))
                 {:sum 10} [1 2 3 4 5])))
  (testing "a 1,000-key map"
    (let [m (reduce (fn [m i] (assoc m i (* i i))) {} (range 1000))]
      (is (= 1000 (count m)))
      (is (= 998001 (get m 999)))
      (is (= (* 500 500) (get m 500))))))

(deftest what-a-program-can-observe-is-unchanged
  (testing "metadata of the init rides the answer"
    (is (= {:tag 1} (meta (reduce-kv (fn [m k v] (assoc m k v)) (with-meta {} {:tag 1}) {:x 1 :y 2}))))
    (is (= {:tag 1} (meta (reduce (fn [m x] (assoc m x x)) (with-meta {:a 0} {:tag 1}) [1 2 3])))))
  (testing "a reduce that writes nothing answers its init, the very object"
    (let [m {:a 1}]
      (is (identical? m (reduce (fn [a x] (if (neg? x) (assoc a x x) a)) m [1 2 3])))
      (is (identical? m (reduce-kv (fn [a k v] (if (nil? v) (assoc a k 0) a)) m {:p 1 :q 2})))))
  (testing "an init that is no plain map is written as it always was"
    (is (= [0 2 4] (reduce (fn [v x] (assoc v x (* 2 x))) [0 0 0] [0 1 2])))
    (is (= {:a 1 :b 1} (reduce (fn [m x] (assoc m x 1)) nil [:a :b])))
    (let [s (reduce (fn [m x] (assoc m x x)) (sorted-map) [3 1 2])]
      (is (sorted? s))
      (is (= [[1 1] [2 2] [3 3]] (vec (seq s)))))
    (let [r (reduce (fn [r x] (assoc r :a x)) (->Box 0 :keep) [1 2])]
      (is (instance? Box r))
      (is (= 2 (:a r)))
      (is (= :keep (:b r)))))
  (testing "the init map is never changed"
    (let [m {:a 1}
          r (reduce (fn [a x] (assoc a x x)) m [:b :c])]
      (is (= {:a 1} m))
      (is (= {:a 1 :b :b :c :c} r)))))

(deftest sites-the-arm-must-leave-as-written
  (testing "the accumulator read by a lazy seq made in the step: each seq sees the map of ITS step"
    (let [r (reduce (fn [m x] (assoc m x (map (fn [k] (get m k :none)) [1 2 3]))) {} [1 2 3])]
      (is (= {1 [:none :none :none]
              2 [[:none :none :none] :none :none]
              3 [[:none :none :none] [[:none :none :none] :none :none] :none]}
             r))))
  (testing "the accumulator held as a value by the step's own answer"
    (is (= {:a {} :b {:a {}}}
           (reduce (fn [m x] (assoc m x m)) {} [:a :b]))))
  (testing "the accumulator handed to another fn"
    (is (= {:a 0 :b 1 :c 2}
           (reduce (fn [m x] (assoc m x (count m))) {} [:a :b :c]))))
  (testing "a version kept beside the next one"
    (is (= [{} {:a 1} {:a 1 :b 1}]
           (:seen (reduce (fn [st x] (let [m (get st :m)] (assoc (assoc st :seen (conj (get st :seen) m)) :m (assoc m x 1))))
                          {:m {} :seen []} [:a :b :c])))))
  (testing "reduced ends the walk with its value"
    (is (= {:a 1 :b 1}
           (reduce (fn [m x] (if (= x :stop) (reduced m) (assoc m x 1))) {} [:a :b :stop :c])))))

(deftest merge-with-answers-what-it-answered
  (is (= {:a 11 :b 2 :c 3} (merge-with + {:a 1 :b 2} {:a 10 :c 3})))
  (is (= {:a 111 :b 2 :c 33 :d 4} (merge-with + {:a 1 :b 2} {:a 10 :c 3} {:a 100 :c 30 :d 4})))
  (is (= {:a [nil 1]} (merge-with (fn [a b] [a b]) {:a nil} {:a 1})))
  (is (= {:a 1} (merge-with + nil {:a 1})))
  (is (= {:a 1} (merge-with + {:a 1} nil)))
  (is (nil? (merge-with + nil nil)))
  (is (= {:m 1} (meta (merge-with + (with-meta {:a 1} {:m 1}) {:a 2 :b 3}))))
  (let [s (merge-with + (sorted-map :b 1 :a 2) {:c 3 :a 1})]
    (is (sorted? s))
    (is (= [[:a 3] [:b 1] [:c 3]] (vec (seq s)))))
  (testing "the operands are not changed, and f is called left to right over the later map's entries"
    (let [a {:x 1}
          b {:x 2}
          calls (atom [])]
      (is (= {:x 3} (merge-with (fn [p q] (swap! calls conj [p q]) (+ p q)) a b)))
      (is (= [[1 2]] @calls))
      (is (= {:x 1} a))
      (is (= {:x 2} b))))
  (testing "the map-valued stats merge"
    (let [one (fn [a b] {:lo (min (:lo a) (:lo b)) :sum (+ (:sum a) (:sum b)) :hi (max (:hi a) (:hi b)) :n (+ (:n a) (:n b))})]
      (is (= {"x" {:lo -3 :sum 9 :hi 9 :n 3} "y" {:lo 0 :sum 0 :hi 0 :n 1}}
             (merge-with one {"x" {:lo 1 :sum 5 :hi 9 :n 2} "y" {:lo 0 :sum 0 :hi 0 :n 1}}
                         {"x" {:lo -3 :sum 4 :hi 7 :n 1}}))))))

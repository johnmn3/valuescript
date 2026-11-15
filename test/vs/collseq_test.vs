(ns collseq-test
  (:require [clojure.test :refer [deftest is testing]]))

;; The collection and sequence surface: on the
;; base every name here tripped — find, merge-with, reverse, rseq, interleave, partition-by, frequencies, group-by,
;; not-any? / not-every?, and the unbounded range / repeat / cycle / iterate.

(deftest find-entries
  (is (= [:a 1] (find {:a 1} :a)))
  (is (nil? (find {:a 1} :b)))
  (is (= [:a nil] (find {:a nil} :a)))
  (is (= [1 :y] (find [:x :y] 1)))
  (is (nil? (find [:x] 5)))
  (is (nil? (find [:x] -1)))
  (is (nil? (find nil :a))))

(deftest merge-with-maps
  (is (= {:a 3} (merge-with + {:a 1} {:a 2})))
  (is (= {:a 6 :b 2} (merge-with + {:a 1} {:a 2 :b 2} {:a 3})))
  (is (= {:a 1 :b 2} (merge-with + {:a 1} {:b 2})))
  (is (= {:a [1 2]} (merge-with (fn [x y] [x y]) {:a 1} {:a 2})))
  (is (= {:a 1} (merge-with + nil {:a 1})))
  (is (= {:a 1} (merge-with + {:a 1} nil)))
  (is (nil? (merge-with + nil nil)))
  (is (= {:a 1} (merge-with + {:a 1}))))

(deftest reverse-and-rseq
  (is (= [3 2 1] (vec (reverse [1 2 3]))))
  (is (= [3 2 1] (vec (reverse (list 1 2 3)))))
  (is (= [] (vec (reverse nil))))
  (is (= [] (vec (reverse []))))
  (is (= [1] (vec (reverse [1]))))
  (is (= [\c \b \a] (vec (reverse "abc"))))           ;; a string's elements are chars (UP1 A1)
  (is (= [3 2 1] (vec (rseq [1 2 3]))))
  (is (nil? (rseq [])))
  (is (thrown? Exception (rseq (list 1 2)))))

(deftest interleave-colls
  (is (= [1 :a 2 :b] (vec (interleave [1 2] [:a :b]))))
  (is (= [1 :a 2 :b] (vec (interleave [1 2 3] [:a :b]))))
  (is (= [1 :a "x" 2 :b "y"] (vec (interleave [1 2] [:a :b] ["x" "y" "z"]))))
  (is (= [] (vec (interleave [] [1]))))
  (is (= [] (vec (interleave))))
  (is (= [1 2] (vec (interleave [1 2]))))
  (is (= [0 :a 1 :b] (vec (interleave (range) [:a :b])))))

(deftest partition-by-runs
  (is (= [[1 1] [2] [3]] (vec (map vec (partition-by odd? [1 1 2 3])))))
  (is (= [] (vec (partition-by odd? []))))
  (is (= [[5]] (vec (map vec (partition-by odd? [5])))))
  (is (= [[\a \a] [\b]] (vec (map vec (partition-by identity "aab")))))
  (is (= [[0 1 2] [3 4 5]] (vec (map vec (take 2 (partition-by (fn [x] (quot x 3)) (range))))))))

(deftest frequencies-and-group-by
  (is (= {:a 2 :b 1} (frequencies [:a :b :a])))
  (is (= {} (frequencies [])))
  (is (= {\a 2 \b 1} (frequencies "aba")))
  (is (= {true [1 3] false [2 4]} (group-by odd? [1 2 3 4])))
  (is (= {} (group-by odd? [])))
  (is (= {1 ["a" "b"] 2 ["cc"]} (group-by count ["a" "cc" "b"]))))

(deftest not-any-and-not-every
  (is (true? (not-any? odd? [2 4])))
  (is (false? (not-any? odd? [2 3])))
  (is (true? (not-any? odd? [])))
  (is (true? (not-every? odd? [1 2])))
  (is (false? (not-every? odd? [1 3])))
  (is (false? (not-every? odd? [])))
  (is (false? (not-any? (fn [x] (> x 5)) (range)))))

(deftest unbounded-generators
  (is (= [0 1 2] (vec (take 3 (range)))))
  (is (= 1000 (nth (range) 1000)))
  (is (= 5 (first (drop 5 (range)))))
  (is (= [7 7 7] (vec (take 3 (repeat 7)))))
  (is (= :x (nth (repeat :x) 100000)))
  (is (= [1 2 1 2 1] (vec (take 5 (cycle [1 2])))))
  (is (= [] (vec (cycle []))))
  (is (= [\a \b \a] (vec (take 3 (cycle "ab")))))
  (is (= :b (nth (cycle [:a :b]) 100001)))
  (is (= [0 1 2 3] (vec (take 4 (iterate inc 0)))))
  (is (= [1 2 4 8] (vec (take 4 (iterate (fn [x] (* 2 x)) 1)))))
  (is (= 6 (some (fn [x] (when (> x 5) x)) (range))))
  (is (= [0 1 2] (vec (take-while (fn [x] (< x 3)) (range))))))

(deftest iterate-calls-f-when-read
  (let [n (atom 0)
        s (iterate (fn [x] (swap! n inc) (inc x)) 0)]
    (is (= 0 (first s)))
    (is (= 0 @n))
    (is (= [0 1 2] (vec (take 3 s))))
    (is (= 2 @n))))

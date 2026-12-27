;; vs-test-tier: interp
;; compiler_list_test.vs — the emitter's own list (jit_wasm.vs `-vempty` / `-vconj` / `-vnth` / `-vcount` over the ACCB
;; handle), whose elements are VALUES since 2026-12-25: a slot is written by the offset setter (the frame-store rule holds
;; the new value) and read back as the value it holds. Before, an element went in as its raw word and came back as a number,
;; so reading a node or a sub-list made a fresh box around its address (a number past the 65,535 box table), and every
;; reader had to turn that number back into the block.
(ns compiler-list-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]
            [vs.jit-wasm :as jw]))

(defn- live-blocks [] (reduce + (:live (:classes (m/snapshot)))))
(defn- fill [xs] (reduce jw/-vconj (jw/-vempty) xs))
(defn- back [v] (loop [i 0 out []] (if (< i (jw/-vcount v)) (recur (inc i) (conj out (jw/-vnth v i))) out)))

(deftest an-element-reads-back-as-stored
  (let [xs [0 1 -1 -999 -7049 127 4095 4096 65535 65536 70000 -2147483648 2147483647 "s" :k true [1 2] 0]]
    (testing "past the first capacity (10), so the copy is read too"
      (is (= xs (back (fill xs)))))
    (testing "an index that is a boxed value"
      (is (= 70000 (jw/-vnth (fill xs) (get {:i 10} :i)))))
    (testing "0 is the number 0, not nothing"
      (is (= 0 (jw/-vnth (fill xs) 0)))
      (is (not (nil? (jw/-vnth (fill xs) 0))))))
  (testing "nil reads back as nil"
    (is (= [nil 1 nil] (back (fill [nil 1 nil])))))
  (testing "a list inside a list is the list"
    (let [in (fill [7 8]) v (jw/-vnth (fill [in 3]) 0)]
      (is (= 2 (jw/-vcount v)))
      (is (= [7 8] (back v)))))
  (testing "a conj never changes the list it was given"
    (let [a (fill [1 2]) b (jw/-vconj a 3) c (jw/-vconj a 4)]
      (is (= [[1 2] [1 2 3] [1 2 4]] [(back a) (back b) (back c)])))))

;; the list is this fn's alone, so nothing names it once the element is answered
(defn- first-of-a-dropped-list [i]
  (jw/-vnth (fill [(str "element " i " of a list that is dropped") (vector i (+ i 1) (+ i 2)) i]) (if (even? i) 0 1)))

(defn- pressure [n]            ;; fresh blocks of the sizes the list and its elements had, each let go at once
  (loop [i 0 k 0]
    (if (< i n)
      (recur (inc i) (+ k (count (str "pressure " i " over the freed block")) (count (vector i i i)) (jw/-vcount (fill [i i i]))))
      k)))

(deftest an-element-outlives-its-list
  (testing "kept in a local across freed and reused blocks"
    (let [a (first-of-a-dropped-list 70000) b (first-of-a-dropped-list 70001)]
      (pressure 100000)
      (is (= "element 70000 of a list that is dropped" a))
      (is (= [70001 70002 70003] b))))
  (testing "kept in a vector, an atom and another list"
    (let [v (mapv first-of-a-dropped-list (range 70000 70100))
          at (atom (first-of-a-dropped-list 80000))
          l (fill [(first-of-a-dropped-list 80001)])]
      (dotimes [i 50] (swap! at identity) (pressure 2000))
      (is (= (mapv (fn [i] (if (even? i) (str "element " i " of a list that is dropped") [i (+ i 1) (+ i 2)])) (range 70000 70100)) v))
      (is (= "element 80000 of a list that is dropped" (deref at)))
      (is (= [80001 80002 80003] (jw/-vnth l 0))))))

(deftest a-list-and-its-elements-are-let-go
  (pressure 1000)
  (let [b (live-blocks)]
    (pressure 100000)
    (is (< (- (live-blocks) b) 1000) "100,000 dropped lists leave under 1,000 live blocks")))

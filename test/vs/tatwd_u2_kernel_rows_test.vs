;; tatwd_u2_kernel_rows_test.vs — TATWD U2, wave 2 lane L1: the three kernel rows a source reduces itself through
;; (docs/transducers-from-the-ground-up.md §5.2, decision (n)), program_runtime.vs rt_reduce_str / rt_reduce_list /
;; rt_re_seq_from, wired by core.vs prog--reduce--3 / --2 and prog--re-seq--2. THE UNIT GATE OF THE KERNEL LANDING: the
;; rows do not exist in a pair before it, so this file runs on the landed pair (or its probe pair), not in a lane.
;; Every expectation is JVM Clojure's. The allocation bars are wave 1's (bench/runs-2026-11-06/u2/tatwd-l2/
;; kernel-rows.txt): a native walk allocates nothing an element but what the reducing fn makes.
(ns tatwd-u2-kernel-rows-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]))

(defn- alloc-of [thunk]
  (m/lap!)
  (let [r (thunk)
        [a _] (m/lap-bytes (m/lap!))]
    [r a]))

(deftest rt-reduce-str-a-string-by-its-characters
  (testing "as (seq s) yields them, every width"
    (is (= "aé漢😀b" (reduce str "" "aé漢😀b")))
    (is (= (reduce conj [] (seq "aé漢😀b")) (reduce conj [] "aé漢😀b")))
    (is (= [\a ́ \é] (reduce conj [] "áé"))))
  (testing "reduce/2 and the empty string"
    (is (= 0 (reduce + "")))
    (is (= 7 (reduce + 7 "")))
    (is (= \z (reduce str "z")))
    (is (= "ab" (reduce str "ab"))))
  (testing "a reduced value ends the walk, unwrapped"
    (is (= "ab" (reduce (fn [a c] (if (= c \c) (reduced a) (str a c))) "" "abcd"))))
  (testing "a rope reduces as its flat text"
    (let [r (apply str (repeat 300 "xy"))]
      (is (= 600 (reduce (fn [n _] (inc n)) 0 r)))))
  (testing "no builder and no block a character: 100,000 ASCII characters under 1 KB"
    (let [s (apply str (repeat 100000 "a"))
          cnta (fn [n c] (if (= c \a) (inc n) n))
          _ (reduce cnta 0 "warm")
          [r a] (alloc-of (fn [] (reduce cnta 0 s)))]
      (is (= 100000 r))
      (is (< a 1024)))))

(deftest rt-reduce-list-a-list-by-its-nodes
  (testing "seeded and reduce/2"
    (is (= 6 (reduce + '(1 2 3))))
    (is (= 0 (reduce + '())))
    (is (= 9 (reduce + 9 '())))
    (is (= 5 (reduce + '(5))))
    (is (= [:a "b" [1] nil] (reduce conj [] '(:a "b" [1] nil)))))
  (testing "a list that shares a tail"
    (is (= [1 2 3] (reduce conj [] (cons 1 '(2 3)))))
    (is (= [2 3] (reduce conj [] (rest '(1 2 3))))))
  (testing "a reduced value ends the walk, unwrapped"
    (is (= 3 (reduce (fn [a x] (if (= x 3) (reduced a) (+ a x))) 0 '(1 2 3 4))))
    (is (= 3 (reduce (fn [a x] (if (= x 3) (reduced a) (+ a x))) '(1 2 3 4)))))
  (testing "no copy: 100,000 longs under 1 KB"
    (let [l (apply list (range 100000))
          _ (reduce + 0 '(1 2))
          [r a] (alloc-of (fn [] (reduce + 0 l)))]
      (is (= 4999950000 r))
      (is (< a 1024)))))

(deftest rt-re-seq-from-a-lazy-cursor-over-the-matcher
  (testing "the eager row's answers"
    (is (= ["1" "22" "333"] (re-seq #"\d+" "a1b22c333")))
    (is (nil? (re-seq #"\d+" "abc")))
    (is (= [["a1" "1"] ["b2" "2"]] (re-seq #"[a-z](\d)" "a1b2")))
    (is (= ["" "" "" ""] (re-seq #"x*" "abc")))
    (is (= ["é" "😀"] (re-seq #"[^a-z]" "aébc😀"))))
  (testing "lazy: an unread match is never searched for, and a seq is walked to its end across the chunks"
    (let [s (apply str (repeat 10000 "ab12 "))]
      (is (= "12" (first (re-seq #"\d+" s))))
      (is (= 10000 (count (re-seq #"\d+" s))))
      (is (= (vec (re-seq #"\d+" s)) (vec (repeat 10000 "12"))))))
  (testing "the first match costs one chunk, not the walk: under 10 KB"
    (let [s (apply str (repeat 10000 "ab12 "))
          _ (first (re-seq #"\d+" "a1"))
          [r a] (alloc-of (fn [] (first (re-seq #"\d+" s))))]
      (is (= "12" r))
      (is (< a 10240)))))
